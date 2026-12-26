import SwiftUI

/// Standalone checks. Temporary windows stay off screen and use an isolated preference suite.
@main
struct ViewChecks {
    @MainActor static func main() {
        let suite = "cn.local.pomodoro.viewchecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = FocusPreferences(defaults: defaults)
        let model = FocusViewModel(preferences: preferences)
        precondition(preferences.studyMinutes == 25 && preferences.shortMinutes == 5 && preferences.longMinutes == 15)
        precondition(preferences.volume == 0.5 && preferences.soundEnabled && preferences.displayMode == .countdown)
        precondition(preferences.appearanceMode == .system)
        defaults.set(20, forKey: "longMinutes")
        precondition(FocusPreferences(defaults: defaults).longMinutes == 20)
        defaults.removeObject(forKey: "longMinutes")
        for invalid in ["", "0", "1.5", "181", "-1", "+1", "3e1"] { precondition(validFocusMinutes(invalid) == nil) }
        for valid in ["1", "25", "180"] { precondition(validFocusMinutes(valid) == Int(valid)) }
        preferences.displayMode = .floating
        preferences.volume = 0.37
        preferences.appearanceMode = .light
        let restored = FocusPreferences(defaults: defaults)
        precondition(restored.displayMode == .floating && restored.volume == 0.37)
        precondition(restored.appearanceMode == .light)
        preferences.appearanceMode = .dark
        precondition(FocusPreferences(defaults: defaults).appearanceMode == .dark)
        preferences.appearanceMode = .system
        precondition(FocusPreferences(defaults: defaults).appearanceMode == .system)
        print("25/5/15 默认时长、分钟边界、三种外观及偏好恢复通过")
        if CommandLine.arguments.contains("--preferences-only") { return }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        if CommandLine.arguments.contains("--settings-ax") {
            showSettingsForAX(model: model)
            return
        }

        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for style in FocusProgressStyle.allCases {
                checkProgressPreview(style)
            }
        }

        let footer = ["统计", "设置"]
        var statisticsOpens = 0
        model.onAction = { if case .statistics = $0 { statisticsOpens += 1 } }
        let idle = inspect(ControlView(model: model), title: "空闲控制面板",
                           required: ["开始学习 25 分钟"] + footer) { host, _ in
            let names = elements(host).map(name)
            precondition(names.contains("更多操作") && !names.contains("历史"), "底栏入口不完整 \(names)")
            press("统计", host: host)
            precondition(statisticsOpens == 1)
        }
        assertSize(idle, width: 346)
        model.remainingSeconds = 180 * 60
        var received: [PomoAction] = []
        model.onAction = { if case .transition(let action, _) = $0 { received.append(action) } }
        for phase in [PomoPhase.focus, .extending, .shortRest, .longRest] {
            model.phase = phase
            model.owesLongRest = phase == .extending || phase == .longRest
            let next = phase == .focus ? 5 : (phase == .extending ? 15 : 25)
            for paused in [false, true] {
                model.isPaused = paused
                let label = paused ? "继续" : "暂停"
                let command: PomoAction = paused ? .resume : .pause
                received = []
                let control = inspect(ControlView(model: model), title: "\(phase)-\(label)",
                                      required: [label, "跳过"] + footer) { host, window in
                    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 characters: " ", charactersIgnoringModifiers: " ",
                                                 isARepeat: false, keyCode: 49)!
                    if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
                    settle()
                    precondition(received == [command], "空格键未触发\(label)")
                    press(label, host: host)
                    press("跳过", host: host)
                    precondition(received == [command, command, .skip(nextMinutes: next)])
                    if phase == .focus && paused && CommandLine.arguments.contains("--menu") {
                        let center = NotificationCenter.default
                        let observer = center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
                            guard let menu = note.object as? NSMenu else { return }
                            DispatchQueue.main.async {
                                let row = menu.indexOfItem(withTitle: "重置本组")
                                let quit = menu.indexOfItem(withTitle: "退出（保留当前计时）")
                                print("菜单项目", menu.items.map(\.title))
                                menu.cancelTrackingWithoutAnimation()
                                if row >= 0 && quit >= 0 { menu.performActionForItem(at: row) }
                            }
                        }
                        defer { center.removeObserver(observer) }
                        @MainActor func menuButton(in view: NSView) -> NSPopUpButton? {
                            if let button = view as? NSPopUpButton { return button }
                            for child in view.subviews {
                                if let found = menuButton(in: child) { return found }
                            }
                            return nil
                        }
                        guard let more = menuButton(in: host), more.isEnabled else {
                            preconditionFailure("找不到更多操作")
                        }
                        more.performClick(nil)
                        settle()
                        precondition(received.last == .resetGroup, "无法通过菜单重置本组")
                    }
                }
                assertSize(control, width: 346)
                let floating = inspect(FloatingView(model: model), title: "悬浮窗-\(phase)-\(label)",
                                       required: [label]) { host, window in
                    press(label, host: host)
                    precondition(received.last == command)
                    if phase == .focus {
                        let handle = host.hitTest(NSPoint(x: 48, y: 18))
                        let button = host.hitTest(NSPoint(x: 144, y: 18))
                        precondition(handle != nil && button != nil && handle !== button, "拖动区和操作区未分离")
                        received = []
                        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                            let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: 144, y: 18),
                                                          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil,
                                                          eventNumber: 1, clickCount: 1, pressure: 1)!
                            window.sendEvent(event)
                        }
                        settle()
                        precondition(received == [command] && !window.isKeyWindow, "悬浮窗未正确处理鼠标点击")
                    }
                }
                assertSize(floating, width: 162)
                precondition(floating.height == 36)
            }
        }
        model.isPaused = false
        received = []
        model.onAction = { _ in }

        model.phase = .awaitRest
        model.groupCount = 4
        model.owesLongRest = true
        preferences.longMinutes = 180
        let actions = ["开始长休息 · 180 分钟", "再学 5 分钟", "再学 10 分钟", "再学 15 分钟", "自定义延长学习时间", "收起提醒卡"]
        let reminderSize = inspect(ReminderView(model: model, token: model.token), title: "学习结束提醒（长休息 180 分钟）",
                                   required: actions) { host, window in
            press("自定义延长学习时间", host: host)
            settle()
            let editingSize = host.fittingSize
            window.setContentSize(editingSize)
            precondition(editingSize.height > 140)
            press("开始自定义延长学习", host: host)
            settle()
            let invalidSize = host.fittingSize
            window.setContentSize(invalidSize)
            precondition(invalidSize.height > editingSize.height)
            let nodes = elements(host)
            let hint = "请输入 1 至 180 之间的整数分钟。"
            precondition(nodes.contains { name($0) == hint || attribute($0, #selector(NSAccessibilityProtocol.accessibilityValue)) as? String == hint })
            press("取消", host: host)
            settle()
            precondition(host.fittingSize.height == 140)
            print("卡片自定义展开 \(editingSize)，空值校验 \(invalidSize)，取消后折叠")
        }
        assertSize(reminderSize, width: 346)
        model.onAction = { if case .transition(let action, _) = $0 { received.append(action) } }
        let waiting = inspect(ControlView(model: model), title: "等待长休息控制面板", required: actions + footer) { host, window in
            @MainActor func key(_ char: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, characters: char, charactersIgnoringModifiers: char,
                                             isARepeat: false, keyCode: code)!
                let handled = window.performKeyEquivalent(with: event)
                if !handled { window.sendEvent(event) }
                settle()
            }
            key("\r", 36, [])
            key("1", 18)
            key("2", 19)
            key("3", 20)
            key("d", 2)
            key("e", 14)
            let standard = [PomoAction.startRest(minutes: 180), .extend(minutes: 5), .extend(minutes: 10), .extend(minutes: 15), .dismissCard]
            precondition(received == standard && host.fittingSize.height > 260)
            key("\u{1b}", 53, [])
            precondition(host.fittingSize.height < 260 && received == standard)
            key("e", 14)
            print("自定义输入焦点", window.firstResponder.map { String(describing: type(of: $0)) } ?? "无")
            key("7", 26, [])
            key("\r", 36, [])
            precondition(received == standard + [.extend(minutes: 7)])
            print("按键触发正确操作；Esc 取消后再次自定义并输入 7，再按 Return 仅提交一次")
        }
        model.onAction = { _ in }
        assertSize(waiting, width: 346)
        preferences.progressStyle = .tomatoGuard
        let guardPanel = inspect(ControlView(model: model), title: "小卫士完成一组", required: actions + footer)
        assertSize(guardPanel, width: 346)
        precondition(guardPanel.height > waiting.height + 70)
        let guardReminder = inspect(ReminderView(model: model, token: model.token),
                                    title: "小卫士到时提醒", required: actions) { host, window in
            let initial = host.fittingSize
            press("自定义延长学习时间", host: host)
            settle()
            let editing = host.fittingSize
            precondition(editing.height > initial.height)
            preferences.progressStyle = .native
            settle()
            precondition(host.fittingSize.height < editing.height && host.fittingSize.height > reminderSize.height)
            preferences.progressStyle = .tomatoGuard
            settle()
            precondition(host.fittingSize == editing)
            press("取消", host: host)
            settle()
            precondition(host.fittingSize == initial)
        }
        assertSize(guardReminder, width: 346)
        precondition(guardReminder.height > reminderSize.height + 80)
        preferences.progressStyle = .native
        model.phase = .awaitFocus
        assertSize(inspect(ReminderView(model: model, token: model.token), title: "休息结束提醒",
                           required: ["收起提醒卡", "开始下一次学习 · 25 分钟"]), width: 346)
        model.phase = .idle
        model.problem = "测试读取故障"
        model.canRetry = true
        _ = inspect(ControlView(model: model), title: "本机存储故障",
                    required: ["重试"] + footer) { host, _ in
            precondition(!elements(host).contains { name($0) == "开始学习 25 分钟" })
        }
        print("尺寸、读屏按钮与错误提示通过")
    }

    @MainActor static func checkProgressPreview(_ style: FocusProgressStyle) {
        let manual = style == .tomatoGuard
        let preview = GroupProgressPreview(style: style).frame(width: 480, height: 110)
        _ = inspect(preview, title: "\(style.title)本组进度预览",
                    required: [manual ? "演示整组" : "停止演示"]) { host, _ in
            @MainActor func expect(_ label: String) {
                let deadline = Date().addingTimeInterval(3.5)
                while !elements(host).contains(where: {
                    name($0) == label || attribute($0, #selector(NSAccessibilityProtocol.accessibilityValue)) as? String == label
                }) {
                    precondition(Date() < deadline, "\(style.title)预览未显示 \(label)")
                    settle()
                }
            }
            expect("预览 0/4")
            if manual { press("演示整组", host: host) }
            expect("预览 1/4")
            press("停止演示", host: host)
            expect("演示整组")
            expect("预览 1/4")
            press("演示整组", host: host)
            expect("停止演示")
            if !manual { expect("预览 0/4") }
            for count in 1...4 { expect("预览 \(count)/4") }
            expect("演示整组")
            expect("预览 4/4")
            print("\(style.title)预览的\(manual ? "手动" : "自动")播放、停止、重播和整组完成通过")
        }
    }

    @MainActor static func showSettingsForAX(model: FocusViewModel) {
        let size = NSSize(width: 500, height: 750)
        let window = NSPanel(contentRect: NSRect(origin: NSPoint(x: -12000, y: -12000), size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "番茄钟设置验收"
        let host = NSHostingController(rootView: SettingsView(model: model).environment(\.accessibilityEnabled, true))
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(8))
        window.orderOut(nil)
    }

    static func assertSize(_ size: NSSize, width: CGFloat) {
        precondition(abs(size.width - width) < 1 && size.height > 20 && size.height < 600)
    }

    static func attribute(_ object: NSObject, _ selector: Selector) -> AnyObject? {
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    static func name(_ object: NSObject) -> String {
        for selector in [#selector(NSAccessibilityProtocol.accessibilityLabel), #selector(NSAccessibilityProtocol.accessibilityTitle)] {
            if let value = attribute(object, selector) as? String, !value.isEmpty { return value }
        }
        return ""
    }

    @MainActor static func elements(_ view: NSView) -> [NSObject] {
        var result = [NSObject]()
        var seen = Set<ObjectIdentifier>()
        func visit(_ raw: Any) {
            guard let node = raw as? NSObject, seen.insert(ObjectIdentifier(node)).inserted else { return }
            result.append(node)
            for child in attribute(node, #selector(NSAccessibilityProtocol.accessibilityChildren)) as? [Any] ?? [] { visit(child) }
        }
        for child in view.accessibilityChildren() ?? [] { visit(child) }
        return result
    }

    @MainActor static func press(_ title: String, host: NSView) {
        let target = elements(host).first { name($0) == title }
        let selector = #selector(NSAccessibilityProtocol.accessibilityPerformPress)
        guard let target, target.responds(to: selector) else { preconditionFailure("找不到按钮 " + title) }
        typealias Press = @convention(c) (AnyObject, Selector) -> ObjCBool
        let send = unsafeBitCast(target.method(for: selector), to: Press.self)
        precondition(send(target, selector).boolValue, "无法按下 " + title)
    }

    private static func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }

    @MainActor static func inspect<Content: View>(_ content: Content, title: String,
                                                 required: [String] = [],
                                                 check: ((NSView, NSWindow) -> Void)? = nil) -> NSSize {
        let host = NSHostingView(rootView: content.environment(\.accessibilityEnabled, true))
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 346, height: 220),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        settle()
        host.layoutSubtreeIfNeeded()
        let buttons = elements(host).filter { attribute($0, #selector(NSAccessibilityProtocol.accessibilityRole)) as? String == NSAccessibility.Role.button.rawValue }
        let labels = buttons.map(name)
        precondition((required.isEmpty || labels.allSatisfy { !$0.isEmpty }) && Set(required).isSubset(of: Set(labels)), "读屏按钮不全：" + title)
        print("\(title) \(size)，按钮 \(labels.joined(separator: "、"))")
        if ProcessInfo.processInfo.environment["POMO_VIEW_SNAPSHOT"] == "1", let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: image)
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Pomo-\(title).png")
            try? image.representation(using: .png, properties: [:])?.write(to: url)
        }
        check?(host, window)
        return size
    }
}
