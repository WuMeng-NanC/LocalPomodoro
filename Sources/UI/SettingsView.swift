import SwiftUI

private enum TimerField: Hashable {
    case study, shortBreak, longBreak

    var title: String {
        switch self {
        case .study: return "专注学习"
        case .shortBreak: return "短休息"
        case .longBreak: return "长休息"
        }
    }

    var symbol: String {
        switch self {
        case .study: return "timer"
        case .shortBreak: return "cup.and.saucer"
        case .longBreak: return "leaf"
        }
    }

    func ink(in scheme: ColorScheme) -> Color {
        switch self {
        case .study:
            return scheme == .dark ? Color(red: 1, green: 0.66, blue: 0.54) : Color(red: 0.66, green: 0.25, blue: 0.17)
        case .shortBreak:
            return scheme == .dark ? Color(red: 0.60, green: 0.82, blue: 0.70) : Color(red: 0.18, green: 0.42, blue: 0.34)
        case .longBreak:
            return scheme == .dark ? Color(red: 0.66, green: 0.75, blue: 0.94) : Color(red: 0.31, green: 0.39, blue: 0.59)
        }
    }
}

private struct DurationField: View {
    let field: TimerField
    @Binding var text: String
    let focus: FocusState<TimerField?>.Binding
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = field.ink(in: scheme)
        let focused = focus.wrappedValue == field
        let valid = validFocusMinutes(text) != nil
        VStack(alignment: .leading, spacing: 9) {
            Label(field.title, systemImage: field.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ink)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("–", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 29, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: CGFloat(max(1, min(text.count, 3))) * 19 + 3, alignment: .leading)
                    .focused(focus, equals: field)
                    .accessibilityLabel("\(field.title)时长，1 至 180 分钟")
                Text("分钟").font(.callout).foregroundStyle(.secondary)
            }
            if !valid {
                Text("请输入 1–180 的整数")
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ink.opacity(scheme == .dark ? 0.10 : 0.065))
                .onTapGesture { focus.wrappedValue = field }
                .accessibilityHidden(true)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(valid ? ink.opacity(focused ? 0.95 : 0.32) : Color.red,
                              lineWidth: focused || !valid ? 2 : 1)
                .allowsHitTesting(false)
        )
        .help("点击编辑\(field.title)时长，范围为 1 至 180 分钟")
    }
}

struct SettingsView: View {
    @ObservedObject var model: FocusViewModel
    @ObservedObject private var preferences: FocusPreferences
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focusedTime: TimerField?
    @ViewState private var study: String
    @ViewState private var short: String
    @ViewState private var long: String

    init(model: FocusViewModel) {
        self.model = model
        let preferences = model.preferences
        self.preferences = preferences
        _study = State(initialValue: String(preferences.studyMinutes))
        _short = State(initialValue: String(preferences.shortMinutes))
        _long = State(initialValue: String(preferences.longMinutes))
    }

    private var changed: Bool {
        study != String(preferences.studyMinutes) || short != String(preferences.shortMinutes)
            || long != String(preferences.longMinutes)
    }

    private var canSave: Bool {
        changed && [study, short, long].allSatisfy { validFocusMinutes($0) != nil }
    }

    private func saveDurations() {
        guard let a = validFocusMinutes(study), let b = validFocusMinutes(short), let c = validFocusMinutes(long) else { return }
        if preferences.studyMinutes != a { preferences.studyMinutes = a }
        if preferences.shortMinutes != b { preferences.shortMinutes = b }
        if preferences.longMinutes != c { preferences.longMinutes = c }
        study = String(a)
        short = String(b)
        long = String(c)
        focusedTime = nil
    }

    private var nextAppearance: FocusAppearanceMode {
        switch preferences.appearanceMode {
        case .system: return scheme == .dark ? .light : .dark
        case .light: return .dark
        case .dark: return .light
        }
    }

    private var appearanceButton: some View {
        let destination = nextAppearance
        let description = "切换到\(destination.title)外观"
        return Button {
            preferences.appearanceMode = nextAppearance
        } label: {
            Label("切换到\(destination.title)", systemImage: destination == .light ? "sun.max" : "moon.stars")
                .frame(minHeight: 24)
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .accessibilityLabel(description)
        .keyboardShortcut("a", modifiers: [.command, .option])
        .help("\(description)（⌥⌘A）")
    }

    private var header: some View {
        HStack(spacing: 13) {
            Image(systemName: "timer")
                .font(.system(size: 27, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(
                    LinearGradient(colors: [Color(red: 0.96, green: 0.46, blue: 0.34),
                                            Color(red: 0.76, green: 0.25, blue: 0.19)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
                .accessibilityHidden(true)
            Text("本地番茄钟").font(.system(size: 22, weight: .semibold))
            Spacer(minLength: 4)
            Button {
                model.onAction(.openControl)
            } label: {
                Label("打开计时面板", systemImage: "menubar.rectangle")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Color(red: 0.68, green: 0.27, blue: 0.20))
            .fixedSize()
        }
        .padding(.horizontal, 24).padding(.vertical, 17)
        .background(LinearGradient(colors: [TimerField.study.ink(in: scheme).opacity(0.10), .clear],
                                   startPoint: .leading, endPoint: .trailing))
    }

    private var timing: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                Text("计时时长").font(.system(size: 16, weight: .semibold))
                Spacer()
                if changed {
                    Text("修改尚未保存")
                        .font(.callout)
                        .foregroundStyle(TimerField.study.ink(in: scheme))
                }
                Button("保存时长", action: saveDurations)
                    .disabled(!canSave)
            }
            HStack(alignment: .top, spacing: 10) {
                DurationField(field: .study, text: $study, focus: $focusedTime)
                DurationField(field: .shortBreak, text: $short, focus: $focusedTime)
                DurationField(field: .longBreak, text: $long, focus: $focusedTime)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onSubmit(saveDurations)
        }
    }

    private func rowLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).frame(width: 17).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).fontWeight(.medium)
        }
    }

    private func displayRow(compact: Bool) -> some View {
        HStack {
            rowLabel("显示方式", symbol: "menubar.rectangle")
            Spacer(minLength: 8)
            let picker = Picker("显示方式", selection: $preferences.displayMode) {
                ForEach(FocusDisplayMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .labelsHidden()
            .accessibilityLabel("显示方式")
            if compact {
                picker.pickerStyle(.menu).fixedSize()
            } else {
                picker.pickerStyle(.segmented).frame(width: 344)
            }
        }
    }

    private func progressRow(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                rowLabel("本组进度", symbol: "circle.grid.2x2")
                Spacer(minLength: 8)
                let picker = Picker("本组进度", selection: $preferences.progressStyle) {
                    ForEach(FocusProgressStyle.allCases) { style in Text(style.title).tag(style) }
                }
                .labelsHidden()
                .accessibilityLabel("本组进度")
                if compact {
                    picker.pickerStyle(.menu).fixedSize()
                } else {
                    picker.pickerStyle(.segmented).frame(width: 344)
                }
            }
            GroupProgressPreview(style: preferences.progressStyle)
                .id(preferences.progressStyle)
        }
    }

    private var volume: some View {
        HStack(spacing: 8) {
            Text("音量").font(.callout).foregroundStyle(.secondary)
            Slider(value: $preferences.volume, in: 0...1, step: 0.01)
                .accessibilityLabel("应用音量")
                .accessibilityValue("\(Int((preferences.volume * 100).rounded()))%")
            Text("\(Int((preferences.volume * 100).rounded()))%")
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 35, alignment: .trailing)
        }
    }

    private var previews: some View {
        HStack(spacing: 6) {
            Text("试听").font(.callout).foregroundStyle(.secondary)
            Button { model.onAction(.preview(.studyEnded)) } label: { Label("学习结束", systemImage: "play.fill") }
                .accessibilityLabel("试听学习结束提示音")
            Button { model.onAction(.preview(.restEnded)) } label: { Label("休息结束", systemImage: "play.fill") }
                .accessibilityLabel("试听休息结束提示音")
        }
        .disabled(!preferences.soundEnabled)
    }

    private func options(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("日常偏好").font(.system(size: 16, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) {
                displayRow(compact: compact).padding(.vertical, 12)
                Divider()
                progressRow(compact: compact).padding(.vertical, 12)
                Divider()
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        rowLabel("到时提示音", symbol: "bell")
                        Spacer()
                        Toggle("播放到时提示音", isOn: $preferences.soundEnabled)
                            .labelsHidden().toggleStyle(.switch).accessibilityLabel("播放到时提示音")
                    }
                    if compact {
                        VStack(alignment: .leading, spacing: 10) { volume; previews }
                            .padding(.leading, 26)
                    } else {
                        HStack(spacing: 16) {
                            volume
                            Divider().frame(height: 18)
                            previews.fixedSize()
                        }
                        .padding(.leading, 26)
                    }
                }
                .padding(.vertical, 12)
                Divider()
                HStack {
                    rowLabel("外观", symbol: "circle.lefthalf.filled")
                    Spacer(minLength: 8)
                    appearanceButton
                }
                .padding(.vertical, 12)
            }
            .padding(.horizontal, 15)
            .background(Color(nsColor: .controlBackgroundColor).opacity(scheme == .dark ? 0.64 : 0.85),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.13 : 0.10)).allowsHitTesting(false))
        }
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 21) {
                        timing
                        options(compact: geometry.size.width < 575)
                    }
                    .padding(.horizontal, 24).padding(.top, 19).padding(.bottom, 22)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 440, minHeight: 340)
    }
}
