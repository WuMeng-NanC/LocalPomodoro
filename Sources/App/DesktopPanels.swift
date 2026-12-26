import AppKit
import SwiftUI

/// Ordinary reminder buttons work on the first click without taking key status.
private final class PassivePanel: NSPanel {
    var acceptsTyping = false
    override var canBecomeKey: Bool { acceptsTyping }
    override var canBecomeMain: Bool { false }
}

private final class FirstClickHost<Content: View>: NSHostingView<Content> {
    var intrinsicSizeChanged: (() -> Void)?
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        intrinsicSizeChanged?()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class DesktopPanels: NSObject, NSWindowDelegate {
    private let ui: FocusViewModel
    private var floating: PassivePanel?
    private var reminder: PassivePanel?
    private var reminderToken: UUID?
    private var reminderScreen: NSScreen?
    private var fitQueued = false
    private let positionKey = "floatingOrigin"
    private let inset: CGFloat = 16

    init(ui: FocusViewModel) { self.ui = ui }

    private var pointerScreen: NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func makePanel<Content: View>(_ content: Content, title: String, radius: CGFloat) -> PassivePanel {
        let host = FirstClickHost(rootView: content)
        if content is ReminderView {
            host.intrinsicSizeChanged = { [weak self] in self?.queueFit() }
        }
        let panel = PassivePanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.title = title
        panel.setAccessibilityLabel(title)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        surface.blendingMode = .behindWindow
        surface.wantsLayer = true
        surface.layer?.cornerRadius = radius
        surface.layer?.masksToBounds = true
        panel.contentView = surface
        // Use the content's intrinsic size. Its controls may expand after input or validation.
        host.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(host)
        NSLayoutConstraint.activate([host.topAnchor.constraint(equalTo: surface.topAnchor),
                                     host.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
                                     host.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
                                     host.bottomAnchor.constraint(equalTo: surface.bottomAnchor)])
        return panel
    }

    private func constrained(_ frame: NSRect, to rect: NSRect) -> NSPoint {
        NSPoint(x: min(max(frame.minX, rect.minX), max(rect.minX, rect.maxX - frame.width)),
                y: min(max(frame.minY, rect.minY), max(rect.minY, rect.maxY - frame.height)))
    }

    func syncFloating(visible: Bool) {
        guard visible, let fallback = pointerScreen else {
            floating?.orderOut(nil)
            floating = nil
            return
        }
        if floating == nil {
            let panel = makePanel(FloatingView(model: ui), title: "番茄钟悬浮窗", radius: 12)
            panel.level = .floating
            let saved = UserDefaults.standard.string(forKey: positionKey)
            let point = saved.map(NSPointFromString) ?? NSPoint(x: fallback.visibleFrame.maxX - panel.frame.width - inset,
                                                               y: fallback.visibleFrame.minY + 70)
            panel.setFrameOrigin(point)
            floating = panel
            panel.delegate = self
        }
        guard let panel = floating else { return }
        let screen = NSScreen.screens.max { a, b in
            func area(_ s: NSScreen) -> CGFloat {
                let r = s.visibleFrame.intersection(panel.frame)
                return r.isNull ? 0 : r.width * r.height
            }
            return area(a) < area(b)
        }
        let target = screen.flatMap { $0.visibleFrame.intersects(panel.frame) ? $0 : nil } ?? fallback
        let newOrigin = constrained(panel.frame, to: target.visibleFrame)
        if panel.frame.origin != newOrigin { panel.setFrameOrigin(newOrigin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === floating else { return }
        UserDefaults.standard.set(NSStringFromPoint(window.frame.origin), forKey: positionKey)
    }

    func showReminder(token: UUID) {
        guard let screen = pointerScreen else { return }
        if reminderToken != token || reminder == nil {
            hideReminder()
            let panel = makePanel(ReminderView(model: ui, token: token), title: "本地番茄钟到时提醒", radius: 16)
            panel.level = .statusBar
            reminder = panel
            reminderToken = token
            reminderScreen = screen
            fitReminder()
        }
        if let panel = reminder, !panel.isVisible { panel.orderFrontRegardless() }
    }

    func screensChanged() {
        if let original = reminderScreen, !NSScreen.screens.contains(original) { reminderScreen = pointerScreen }
        fitReminder()
    }

    private func queueFit() {
        guard !fitQueued else { return }
        fitQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.fitQueued = false
            self?.fitReminder()
        }
    }

    func fitReminder() {
        guard let panel = reminder, let content = panel.contentView?.subviews.first,
              let screen = reminderScreen ?? pointerScreen else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let area = screen.visibleFrame
        let frame = NSRect(x: area.maxX - inset - ceil(size.width), y: area.maxY - inset - ceil(size.height),
                           width: ceil(size.width), height: ceil(size.height))
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    func input(_ enabled: Bool, token: UUID) {
        guard token == reminderToken, let panel = reminder else { return }
        panel.acceptsTyping = enabled
        if enabled {
            panel.makeKey()
        } else if panel.isKeyWindow {
            // Ordering the nonactivating panel out releases its temporary key focus.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        DispatchQueue.main.async { [weak self] in self?.fitReminder() }
    }

    func hideReminder() {
        reminder?.orderOut(nil)
        reminder = nil
        reminderToken = nil
        reminderScreen = nil
    }
}
