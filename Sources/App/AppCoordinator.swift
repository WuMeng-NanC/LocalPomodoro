import AppKit
import SwiftUI

/// The settings window can accept keys before the user chooses a control.
/// Keep its background out of the Tab sequence and VoiceOver traversal.
private final class SettingsBackgroundView: NSView {
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }
}

final class AppCoordinator: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let ui = FocusViewModel()
    private lazy var panels = DesktopPanels(ui: ui)
    private let makeAudio: () -> ReminderSoundOutput
    private lazy var audio = makeAudio()

    init(makeAudio: @escaping () -> ReminderSoundOutput = { ReminderSoundPlayer() }) {
        self.makeAudio = makeAudio
        super.init()
    }
    private var engine: PomoEngine?
    private var item: NSStatusItem!
    private var popover: NSPopover?
    private var statisticsWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var expiry: DispatchSourceTimer?
    private var ticks: Timer?
    private var sleeping = false
    private var inactiveSession = false
    private var locked = false
    private var savingSoundToken: UUID?
    private var statistics: StatisticsModel?
    private var awakeCheck: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var displayedSeconds = 0
    private var lastSymbol = ""
    private var lastStatusHint = ""
    private var dbURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "cn.local.pomodoro.timer", isDirectory: true)
            .appendingPathComponent("Pomodoro.sqlite3", isDirectory: false)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ui.onAction = { [weak self] in self?.receive($0) }
        ui.preferences.onChange = { [weak self] in self?.preferencesChanged() }
        applyAppearance()
        installCommands()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggleControl)
        item.button?.imagePosition = .imageLeading
        item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        observeEnvironment()
        openEngine()
        let defaults = UserDefaults.standard
        let firstRunKey = "hasPresentedInitialSettings"
        if !defaults.bool(forKey: firstRunKey) {
            DispatchQueue.main.async {
                self.showSettings()
                if self.settingsWindow?.isVisible == true {
                    defaults.set(true, forKey: firstRunKey)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    private func installCommands() {
        let bar = NSMenu()
        let app = NSMenuItem()
        bar.addItem(app)
        let appMenu = NSMenu()
        app.submenu = appMenu
        let quit = appMenu.addItem(withTitle: "退出（保留当前计时）", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        let edit = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        bar.addItem(edit)
        let edits = NSMenu(title: "编辑")
        edit.submenu = edits
        for (name, action, key) in [("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edits.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }

    private func openEngine() {
        do {
            try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            engine = try PomoEngine(databaseURL: dbURL)
            ui.problem = nil
            ui.canRetry = false
        } catch {
            ui.problem = "无法读取本机计时与学习数据。原文件保留在 \(dbURL.path)。\n\(error.localizedDescription)"
            ui.canRetry = true
        }
        sync()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping () -> Void) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in action() })
    }

    private func observeEnvironment() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            observe(workspace, name) { [weak self] in self?.sleeping = true; self?.desktopChanged() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observe(workspace, name) { [weak self] in self?.sleeping = false; self?.desktopChanged() }
        }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in self?.inactiveSession = true; self?.desktopChanged() }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in self?.inactiveSession = false; self?.desktopChanged() }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, .init("com.apple.screenIsLocked")) { [weak self] in self?.locked = true; self?.desktopChanged() }
        observe(distributed, .init("com.apple.screenIsUnlocked")) { [weak self] in self?.locked = false; self?.desktopChanged() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in self?.desktopChanged() }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in
            self?.panels.screensChanged()
            self?.desktopChanged()
        }
        observe(.default, .NSSystemClockDidChange) { [weak self] in
            self?.engine?.updateWallClock()
            self?.sync()
        }
        for name in [Notification.Name.NSCalendarDayChanged, NSNotification.Name.NSSystemTimeZoneDidChange] {
            observe(.default, name) { [weak self] in self?.refreshOpenData() }
        }
    }

    private var desktopVisible: Bool {
        guard !sleeping, !inactiveSession, !locked, !NSScreen.screens.isEmpty,
              let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return info["CGSSessionScreenIsLocked"] as? Bool != true &&
            info[kCGSessionOnConsoleKey as String] as? Bool != false
    }

    private func desktopChanged() {
        checkExpiry()
        sync()
        awakeCheck?.cancel()
        // The WindowServer can post wake/space notifications just before it exposes the desktop.
        let followup = DispatchWorkItem { [weak self] in self?.sync() }
        awakeCheck = followup
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: followup)
    }

    private func checkExpiry() {
        guard let engine, engine.state.isTicking, engine.remaining <= 0, engine.errorMessage == nil else { return }
        _ = engine.perform(.expire, token: engine.state.token)
    }

    private func sync() {
        if let engine {
            ui.apply(engine.state)
            ui.problem = engine.errorMessage
            ui.canRetry = engine.errorMessage != nil
        }
        refreshOpenData()
        schedule()
        let visible = desktopVisible
        panels.syncFloating(visible: visible && ui.preferences.displayMode == .floating)
        if let engine, engine.state.phase.isWaiting, !engine.state.cardDismissed, visible {
            let token = engine.state.token
            panels.showReminder(token: token)
            if !engine.state.soundAttempted && engine.errorMessage == nil {
                savingSoundToken = token
                if engine.perform(.markSoundAttempted, token: token) {
                    soundAfterCommit(token)
                } else if let error = engine.errorMessage {
                    ui.problem = error
                    ui.canRetry = true
                }
            }
        } else {
            panels.hideReminder()
        }
        renderStatus()
    }

    private func soundAfterCommit(_ token: UUID) {
        savingSoundToken = nil
        guard let engine, engine.state.token == token, engine.state.soundAttempted,
              !engine.state.cardDismissed, desktopVisible, ui.preferences.soundEnabled else { return }
        audio.play(engine.state.phase == .awaitRest ? .studyEnded : .restEnded, volume: ui.preferences.volume)
    }

    private func applyAppearance() {
        let name = ui.preferences.appearanceMode.appearanceName
        guard NSApp.appearance?.name != name else { return }
        NSApp.appearance = name.flatMap(NSAppearance.init(named:))
        popover?.appearance = NSApp.appearance
    }

    private func preferencesChanged() {
        applyAppearance()
        if !ui.preferences.soundEnabled { audio.stop() }
        sync()
    }

    private func schedule() {
        ticks?.invalidate()
        ticks = nil
        expiry?.cancel()
        expiry = nil
        updateTime()
        guard let engine, engine.state.isTicking, engine.errorMessage == nil else { return }
        let token = engine.state.token
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + max(0.001, engine.remaining), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            guard let self, self.engine?.state.token == token else { return }
            self.checkExpiry()
            self.sync()
        }
        expiry = timer
        timer.resume()
        guard !sleeping && !inactiveSession && !locked,
              ui.preferences.displayMode != .icon || popover?.isShown == true ||
              (statisticsWindow?.isMiniaturized == false && engine.liveStudy != nil) else { return }
        let displayTick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateTime()
            self?.renderStatus()
            if let self, self.statisticsWindow?.isMiniaturized == false, let engine = self.engine {
                self.statistics?.advance(engine)
            }
        }
        displayTick.tolerance = 0.06
        // First visible second changes exactly when ceil(remaining) crosses its next integer.
        let remainder = engine.remaining.truncatingRemainder(dividingBy: 1)
        displayTick.fireDate = Date().addingTimeInterval(remainder > 0.01 ? remainder : 1)
        RunLoop.main.add(displayTick, forMode: .common)
        ticks = displayTick
    }

    private func updateTime() {
        let seconds = Int(ceil(max(0, engine?.remaining ?? 0)))
        displayedSeconds = seconds
        if popover?.isShown == true || ui.preferences.displayMode == .floating {
            if ui.remainingSeconds != seconds { ui.remainingSeconds = seconds }
        }
    }

    private func renderStatus() {
        guard let button = item?.button else { return }
        var phaseText: String
        switch ui.phase {
        case .idle: phaseText = "空闲"
        case .focus: phaseText = "学习中"
        case .extending: phaseText = "延长学习中"
        case .shortRest: phaseText = "短休息中"
        case .longRest: phaseText = "长休息中"
        case .awaitFocus: phaseText = "待学习"
        case .awaitRest: phaseText = "待休息"
        }
        if ui.isPaused {
            switch ui.phase {
            case .focus: phaseText = "学习已暂停"
            case .extending: phaseText = "延长学习已暂停"
            default: phaseText = "休息已暂停"
            }
        }
        let symbol = ui.problem != nil ? "exclamationmark.circle" :
            (ui.isPaused ? "pause.circle.fill" : (ui.phase.isWaiting ? "bell.badge" : "timer"))
        if symbol != lastSymbol {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            image?.isTemplate = true
            button.image = image
            lastSymbol = symbol
        }
        let time = countdownText(displayedSeconds)
        var title = ""
        if ui.preferences.displayMode == .countdown {
            if ui.phase.isRunning { title = " " + time }
            if ui.phase.isWaiting { title = " " + phaseText }
        }
        // The monospaced countdown needs two stable widths (25:00 or 180:00).
        // Avoid asking the menu bar to recalculate its layout every second.
        let showsSeconds = ui.preferences.displayMode == .countdown && ui.phase.isRunning
        let length: CGFloat = showsSeconds ? (displayedSeconds >= 6000 ? 89 : 80) : NSStatusItem.variableLength
        if item.length != length { item.length = length }
        if button.title != title { button.title = title }
        let hint = ui.problem == nil ? "本地番茄钟，" + phaseText : "本地番茄钟，存储需要处理"
        if hint != lastStatusHint {
            button.setAccessibilityLabel(hint)
            button.toolTip = hint
            lastStatusHint = hint
        }
    }

    @objc private func toggleControl() {
        if let popover, popover.isShown { popover.performClose(nil); return }
        guard let button = item.button else { return }
        checkExpiry()
        sync()
        readToday()
        if ui.remainingSeconds != displayedSeconds { ui.remainingSeconds = displayedSeconds }
        let pop = NSPopover()
        pop.appearance = NSApp.appearance
        pop.behavior = .transient
        pop.animates = false
        pop.delegate = self
        let host = NSHostingController(rootView: ControlView(model: ui))
        host.sizingOptions = [.preferredContentSize]
        pop.contentViewController = host
        popover = pop
        NSApp.activate(ignoringOtherApps: true)
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        pop.contentViewController?.view.window?.makeKey()
        schedule()
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        schedule()
    }

    private func receive(_ action: FocusUIAction) {
        switch action {
        case let .transition(command, token):
            // The first click can replace the button directly under the pointer.
            // Treat later clicks in the same physical double-click as one decision.
            if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type),
               event.clickCount > 1 { return }
            guard let engine else { return }
            if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat,
               command == .pause || command == .resume { return }
            checkExpiry()
            if engine.perform(command, token: token), command == .resetGroup || command == .pause {
                audio.stop()
            }
            sync()
        case .retry:
            guard let engine else { openEngine(); return }
            if engine.retry(), let token = savingSoundToken { soundAfterCommit(token) }
            checkExpiry()
            sync()
        case .statistics: showStatistics()
        case .settings: showSettings()
        case .openControl:
            if popover?.isShown != true { toggleControl() }
        case .quit: NSApp.terminate(nil)
        case let .preview(cue):
            if ui.preferences.soundEnabled {
                audio.play(cue == .studyEnded ? .studyEnded : .restEnded, volume: ui.preferences.volume)
            }
        case let .cardInput(enabled, token): panels.input(enabled, token: token)
        }
    }

    private func refreshOpenData() {
        if popover?.isShown == true { readToday() }
        if let statistics, let engine { statistics.refresh(engine) }
    }

    private func readToday() {
        do { ui.today = try engine?.summary() }
        catch { ui.today = nil; ui.problem = "暂时无法读取今日汇总。\(error.localizedDescription)"; ui.canRetry = true }
    }

    private func window<Content: View>(for content: Content, title: String, size: NSSize, min: NSSize,
                                       startsWithoutSelection: Bool = false) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: content)
        host.sizingOptions = []
        if startsWithoutSelection {
            let background = SettingsBackgroundView(frame: NSRect(origin: .zero, size: size))
            background.focusRingType = .none
            background.setAccessibilityElement(false)
            let container = NSViewController()
            container.view = background
            container.addChild(host)
            host.view.frame = background.bounds
            host.view.autoresizingMask = [.width, .height]
            background.addSubview(host.view)
            w.contentViewController = container
            w.initialFirstResponder = background
        } else {
            w.contentViewController = host
        }
        w.setContentSize(size)
        w.contentMinSize = min
        w.center()
        w.delegate = self
        return w
    }

    private func showStatistics() {
        popover?.performClose(nil)
        guard let engine else { return }
        checkExpiry()
        sync()
        if statisticsWindow == nil {
            let model = StatisticsModel()
            model.refresh(engine)
            statistics = model
            statisticsWindow = window(for: StatisticsView(model: model, retry: { [weak self] in
                self?.refreshOpenData()
            }), title: "学习统计", size: NSSize(width: 710, height: 716), min: NSSize(width: 568, height: 400))
        }
        NSApp.activate(ignoringOtherApps: true)
        if statisticsWindow?.isMiniaturized == true { statisticsWindow?.deminiaturize(nil) }
        statisticsWindow?.makeKeyAndOrderFront(nil)
        schedule()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        if notification.object as? NSWindow === statisticsWindow { schedule() }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        if notification.object as? NSWindow === statisticsWindow { sync() }
    }

    private func showSettings() {
        popover?.performClose(nil)
        if settingsWindow == nil {
            settingsWindow = window(for: SettingsView(model: ui), title: "番茄钟设置",
                                    size: NSSize(width: 660, height: 660), min: NSSize(width: 460, height: 350),
                                    startsWithoutSelection: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        if settingsWindow?.isMiniaturized == true { settingsWindow?.deminiaturize(nil) }
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.makeFirstResponder(settingsWindow?.initialFirstResponder)
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        if w === statisticsWindow {
            statisticsWindow = nil
            statistics = nil
            schedule()
        }
        if w === settingsWindow { settingsWindow = nil }
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine?.updateWallClock()
        expiry?.cancel()
        ticks?.invalidate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
