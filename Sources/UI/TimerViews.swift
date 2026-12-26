import SwiftUI

private extension PomoPhase {
    var isRest: Bool { self == .shortRest || self == .longRest || self == .awaitFocus }
    var title: String {
        switch self {
        case .idle: return "准备学习"
        case .focus: return "专注学习"
        case .awaitRest: return "学习结束"
        case .extending: return "延长学习"
        case .shortRest: return "短休息"
        case .longRest: return "长休息"
        case .awaitFocus: return "休息结束"
        }
    }

    var icon: String {
        switch self {
        case .idle, .focus: return "timer"
        case .extending: return "timer"
        case .awaitRest: return "checkmark"
        case .shortRest, .longRest: return "cup.and.saucer"
        case .awaitFocus: return "sunrise"
        }
    }

    var pauseTitle: String {
        switch self {
        case .focus: return "学习已暂停"
        case .extending: return "延长已暂停"
        case .shortRest: return "短休已暂停"
        case .longRest: return "长休已暂停"
        default: return title
        }
    }

    var skipHint: String {
        switch self {
        case .focus: return "放弃这段学习，直接开始短休息。本组完成数不变。"
        case .extending: return "仅放弃这段延长，保留此前的学习时间并开始休息。"
        case .longRest: return "结束长休息，开始新一组学习。"
        default: return "结束短休息，开始下一次学习。"
        }
    }
}

private let studyInk = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.97, green: 0.65, blue: 0.50, alpha: 1)
        : NSColor(srgbRed: 0.62, green: 0.25, blue: 0.15, alpha: 1)
})
private let restInk = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.58, green: 0.82, blue: 0.67, alpha: 1)
        : NSColor(srgbRed: 0.19, green: 0.43, blue: 0.31, alpha: 1)
})
private let pauseInk = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 1, green: 0.77, blue: 0.36, alpha: 1)
        : NSColor(srgbRed: 0.55, green: 0.32, blue: 0.02, alpha: 1)
})

private struct PhaseMark: View {
    let phase: PomoPhase
    let size: CGFloat
    var paused = false
    var body: some View {
        let ink = paused ? pauseInk : (phase.isRest ? restInk : studyInk)
        Image(systemName: paused ? "pause.fill" : phase.icon)
            .font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(ink.opacity(0.11), in: Circle())
            .accessibilityHidden(true)
    }
}

private struct StageActions: View {
    @ObservedObject var model: FocusViewModel
    @ObservedObject var preferences: FocusPreferences
    let token: UUID
    let card: Bool
    @ViewState private var editing = false
    @ViewState private var value = ""
    @ViewState private var invalid = false
    @FocusState private var textFocused: Bool
    @FocusState private var customButtonFocused: Bool

    init(model: FocusViewModel, token: UUID, card: Bool) {
        self.model = model
        self.preferences = model.preferences
        self.token = token
        self.card = card
    }

    private func transition(_ command: PomoAction) {
        model.onAction(.transition(command, token))
    }

    private var primaryTitle: String {
        switch model.phase {
        case .idle: return "开始学习 \(preferences.studyMinutes) 分钟"
        case .awaitFocus: return "开始下一次学习 · \(preferences.studyMinutes) 分钟"
        case .awaitRest:
            return model.owesLongRest
                ? "开始长休息 · \(preferences.longMinutes) 分钟"
                : "开始短休息 · \(preferences.shortMinutes) 分钟"
        default: return ""
        }
    }

    private func panelShortcut(_ key: KeyEquivalent) -> KeyboardShortcut? {
        card || editing ? nil : KeyboardShortcut(key)
    }

    private func begin() {
        if model.phase == .awaitRest {
            transition(.startRest(minutes: model.owesLongRest ? preferences.longMinutes : preferences.shortMinutes))
        } else {
            transition(.startFocus(minutes: preferences.studyMinutes))
        }
    }

    private func edit() {
        editing = true
        invalid = false
        value = ""
        if card { model.onAction(.cardInput(true, token)) }
        DispatchQueue.main.async { textFocused = true }
    }

    private func cancel() {
        editing = false
        textFocused = false
        invalid = false
        if card {
            model.onAction(.cardInput(false, token))
        } else {
            DispatchQueue.main.async { customButtonFocused = true }
        }
    }

    private func submit() {
        guard let minutes = validFocusMinutes(value) else {
            invalid = true
            textFocused = true
            return
        }
        transition(.extend(minutes: minutes))
    }

    @ViewBuilder private var primaryButton: some View {
        let button = Button(action: begin) {
            Label(primaryTitle, systemImage: model.phase == .awaitRest ? "cup.and.saucer.fill" : "play.fill")
                .font(.system(.body, weight: .semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        if card || editing { button } else { button.keyboardShortcut(.defaultAction) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !primaryTitle.isEmpty { primaryButton }
            if model.phase.isRunning, !card {
                let paused = model.isPaused
                HStack(spacing: 10) {
                    Button { transition(paused ? .resume : .pause) } label: {
                        Label(paused ? "继续" : "暂停", systemImage: paused ? "play.fill" : "pause.fill")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.space, modifiers: [])
                    .help(paused ? "继续计时（空格）" : "暂停计时（空格）")
                    Button { transition(model.skipAction) } label: {
                        Label("跳过", systemImage: "forward.end.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .help(model.phase.skipHint)
                    .accessibilityHint(model.phase.skipHint)
                }
                .controlSize(.large)
            }
            if model.phase == .awaitRest {
                HStack(spacing: 6) {
                    Text("再学").font(.callout).foregroundStyle(.secondary)
                    ForEach([5, 10, 15], id: \.self) { minutes in
                        Button("\(minutes) 分钟") { transition(.extend(minutes: minutes)) }
                            .accessibilityLabel("再学 \(minutes) 分钟")
                            .keyboardShortcut(panelShortcut(KeyEquivalent(Character(String(minutes / 5)))))
                            .help(card ? "再学 \(minutes) 分钟" : "再学 \(minutes) 分钟（⌘\(minutes / 5)）")
                    }
                    Button("自定义", action: edit)
                        .accessibilityLabel("自定义延长学习时间")
                        .focused($customButtonFocused)
                        .keyboardShortcut(panelShortcut("e"))
                        .help(card ? "输入 1 至 180 分钟" : "输入 1 至 180 分钟（⌘E）")
                }
                .fixedSize(horizontal: true, vertical: false)
                .controlSize(.regular)
                if editing {
                    HStack(spacing: 6) {
                        TextField("分钟", text: $value)
                            .frame(width: 60)
                            .textFieldStyle(.roundedBorder)
                            .focused($textFocused)
                            .accessibilityLabel("自定义延长时长，1 至 180 分钟")
                            .onChange(of: value) { _ in invalid = false }
                            .onSubmit(submit)
                            .onExitCommand(perform: cancel)
                        Text("分钟").foregroundStyle(.secondary)
                        Spacer(minLength: 3)
                        Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                        Button("开始延长", action: submit)
                            .accessibilityLabel("开始自定义延长学习")
                    }
                    if invalid {
                        Text("请输入 1 至 180 之间的整数分钟。")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            if !card, (model.phase == .awaitRest || model.phase == .awaitFocus), !model.cardDismissed {
                Button("收起提醒卡") { transition(.dismissCard) }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(panelShortcut("d"))
                    .help("收起提醒卡（⌘D）")
            }
        }
        .disabled(model.problem != nil)
    }
}

private struct GroupProgress: View {
    @ObservedObject var model: FocusViewModel
    let style: FocusProgressStyle
    var reminder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text(style == .tomatoGuard && model.groupCount == 4 ? "本组完成" : "本组")
                    .foregroundStyle(.secondary)
                if style == .native {
                    ForEach(1...4, id: \.self) { index in
                        Image(systemName: index <= model.groupCount ? "circle.fill" : "circle")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(index <= model.groupCount ? studyInk : Color.secondary)
                            .accessibilityHidden(true)
                    }
                }
                Text("\(model.groupCount)/4").monospacedDigit()
                Spacer()
                if !reminder {
                    Text("今日完成").foregroundStyle(.secondary)
                    Text(model.today.map { "\($0.completed) 次" } ?? "—").monospacedDigit()
                }
            }
            .font(.callout)
            if style == .tomatoGuard {
                TomatoGuardScene(count: model.groupCount, shotStart: model.guardShotStart)
                    .frame(height: 72)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ControlView: View {
    @ObservedObject var model: FocusViewModel
    @ObservedObject private var preferences: FocusPreferences

    init(model: FocusViewModel) {
        self.model = model
        self.preferences = model.preferences
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.problem != nil && model.today == nil && model.phase == .idle {
                Text("计时数据暂不可读").font(.headline)
            } else {
                HStack(spacing: 12) {
                    PhaseMark(phase: model.phase, size: 46, paused: model.isPaused)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.isPaused ? "\(model.phase.title) · 已暂停" : model.phase.title)
                            .font(.system(model.phase.isRunning || model.phase == .idle ? .callout : .title2,
                                          weight: .semibold))
                            .foregroundStyle(model.isPaused ? pauseInk : (model.phase.isRunning || model.phase == .idle ? Color.secondary : .primary))
                        if model.phase.isRunning || model.phase == .idle {
                            Text(countdownText(model.phase == .idle ? preferences.studyMinutes * 60 : model.remainingSeconds))
                                .font(.system(size: 34, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .accessibilityLabel("计时 \(countdownText(model.phase == .idle ? preferences.studyMinutes * 60 : model.remainingSeconds))")
                        } else {
                            Text(model.phase == .awaitRest ? "待休息" : "待学习")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .accessibilityElement(children: .combine)
                StageActions(model: model, token: model.token, card: false).id(model.token)
                GroupProgress(model: model, style: preferences.progressStyle)
            }

            if model.clockChanged {
                Text("系统时间已变动，已按原计划时长恢复计时。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let problem = model.problem {
                VStack(alignment: .leading, spacing: 4) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    if model.canRetry { Button("重试", action: { model.onAction(.retry) }) }
                }
            }
            Divider()
            HStack(spacing: 13) {
                Button { model.onAction(.statistics) } label: { Label("统计", systemImage: "chart.bar") }
                    .keyboardShortcut("y")
                    .help("查看学习统计（⌘Y）")
                Button { model.onAction(.settings) } label: { Label("设置", systemImage: "gearshape") }
                    .keyboardShortcut(",")
                    .help("打开设置（⌘,）")
                Spacer(minLength: 4)
                let token = model.token
                Menu {
                    Button { model.onAction(.transition(.resetGroup, token)) } label: {
                        Label("重置本组", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(model.problem != nil || (model.phase == .idle && model.groupCount == 0))
                    .help("放弃未完成的计时并将本组归零，保留已完成的学习。")
                    Divider()
                    Button { model.onAction(.quit) } label: {
                        Label("退出（保留当前计时）", systemImage: "power")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 28, height: 20)
                        .contentShape(Rectangle())
                        .accessibilityLabel("更多操作")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("更多操作")
                .help("重置本组或退出番茄钟")
            }
            .buttonStyle(.borderless)
        }
        .padding(18)
        .frame(width: 346)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ReminderView: View {
    @ObservedObject var model: FocusViewModel
    @ObservedObject private var preferences: FocusPreferences
    let token: UUID

    init(model: FocusViewModel, token: UUID) {
        self.model = model
        self.preferences = model.preferences
        self.token = token
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                PhaseMark(phase: model.phase, size: 34)
                Text(model.phase == .awaitFocus ? "休息结束" : "学习结束")
                    .font(.system(.title3, weight: .semibold))
                Spacer()
                Button("收起") { model.onAction(.transition(.dismissCard, token)) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("收起提醒卡")
            }
            if model.phase == .awaitRest && preferences.progressStyle == .tomatoGuard {
                GroupProgress(model: model, style: .tomatoGuard, reminder: true)
            }
            StageActions(model: model, token: token, card: true)
            if let problem = model.problem {
                Text(problem).font(.caption).fixedSize(horizontal: false, vertical: true)
                if model.canRetry { Button("重试") { model.onAction(.retry) } }
            }
        }
        .padding(16)
        .frame(width: 346)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial)
        .environment(\.controlActiveState, .active)
    }
}

/// Only the readout drags the panel. The adjacent button receives the first click
/// without making the nonactivating panel key.
private struct FloatingDragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

struct FloatingView: View {
    @ObservedObject var model: FocusViewModel
    @ObservedObject private var preferences: FocusPreferences
    init(model: FocusViewModel) {
        self.model = model
        preferences = model.preferences
    }

    var body: some View {
        let paused = model.isPaused
        let ink = paused ? pauseInk : (model.phase.isRest ? restInk : studyInk)
        let token = model.token
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if !model.phase.isRunning {
                    Image(systemName: model.phase.icon)
                        .foregroundStyle(ink)
                        .accessibilityHidden(true)
                }
                Text(paused ? model.phase.pauseTitle : model.phase.title)
                    .font(.callout)
                    .foregroundStyle(paused ? pauseInk : Color.primary)
                if model.phase.isRunning || model.phase == .idle {
                    Text(countdownText(model.phase == .idle ? preferences.studyMinutes * 60 : model.remainingSeconds))
                        .font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(FloatingDragHandle().accessibilityHidden(true))
            .accessibilityElement(children: .combine)
            if model.phase.isRunning {
                Button { model.onAction(.transition(paused ? .resume : .pause, token)) } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ink)
                        .frame(width: 26, height: 26)
                        .background(ink.opacity(0.13), in: Circle())
                        .frame(width: 35, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.problem != nil)
                .accessibilityLabel(paused ? "继续" : "暂停")
                .help(paused ? "继续计时" : "暂停计时")
            }
        }
        .frame(width: 162, height: 36)
        .background(.regularMaterial)
        .environment(\.controlActiveState, .active)
    }
}
