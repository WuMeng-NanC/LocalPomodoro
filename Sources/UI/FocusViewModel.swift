import SwiftUI

// Use the back-deployed property wrapper with Command Line Tools and macOS 13.
typealias ViewState<Value> = SwiftUI.State<Value>

enum FocusDisplayMode: String, CaseIterable, Identifiable {
    case countdown, icon, floating
    var id: Self { self }

    var title: String {
        switch self {
        case .countdown: return "菜单栏倒计时"
        case .icon: return "仅菜单栏图标"
        case .floating: return "桌面悬浮窗"
        }
    }
}

enum FocusProgressStyle: String, CaseIterable, Identifiable {
    case native, tomatoGuard
    var id: Self { self }

    var title: String {
        switch self {
        case .native: return "macOS 原生"
        case .tomatoGuard: return "番茄小卫士大战小僵尸"
        }
    }
}

enum FocusSound { case studyEnded, restEnded }

enum FocusAppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var appearanceName: NSAppearance.Name? {
        switch self {
        case .system: return nil
        case .light: return .aqua
        case .dark: return .darkAqua
        }
    }
}

final class FocusPreferences: ObservableObject {
    private let defaults: UserDefaults
    var onChange: () -> Void = {}
    @Published var studyMinutes: Int { didSet { save(studyMinutes, "studyMinutes") } }
    @Published var shortMinutes: Int { didSet { save(shortMinutes, "shortMinutes") } }
    @Published var longMinutes: Int { didSet { save(longMinutes, "longMinutes") } }
    @Published var displayMode: FocusDisplayMode { didSet { save(displayMode.rawValue, "displayMode") } }
    @Published var progressStyle: FocusProgressStyle { didSet { save(progressStyle.rawValue, "progressStyle") } }
    @Published var appearanceMode: FocusAppearanceMode { didSet { save(appearanceMode.rawValue, "appearanceMode") } }
    @Published var soundEnabled: Bool { didSet { save(soundEnabled, "soundEnabled") } }
    @Published var volume: Double { didSet { save(volume, "volume") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func minutes(_ key: String, _ fallback: Int) -> Int {
            let value = defaults.integer(forKey: key)
            return (1...180).contains(value) ? value : fallback
        }
        studyMinutes = minutes("studyMinutes", 25)
        shortMinutes = minutes("shortMinutes", 5)
        longMinutes = minutes("longMinutes", 15)
        displayMode = FocusDisplayMode(rawValue: defaults.string(forKey: "displayMode") ?? "") ?? .countdown
        progressStyle = FocusProgressStyle(rawValue: defaults.string(forKey: "progressStyle") ?? "") ?? .native
        appearanceMode = FocusAppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .system
        soundEnabled = (defaults.object(forKey: "soundEnabled") as? Bool) ?? true
        let level = (defaults.object(forKey: "volume") as? NSNumber)?.doubleValue ?? 0.5
        volume = level.isFinite ? min(1, max(0, level)) : 0.5
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange()
    }
}

enum FocusUIAction {
    case transition(PomoAction, UUID)
    case statistics, settings, openControl, quit, retry
    case preview(FocusSound)
    case cardInput(Bool, UUID)
}

final class FocusViewModel: ObservableObject {
    let preferences: FocusPreferences
    var onAction: (FocusUIAction) -> Void = { _ in }
    @Published var phase: PomoPhase = .idle
    @Published var isPaused = false
    @Published var token = UUID()
    @Published var groupCount = 0
    // A transient cue shared by the panel and reminder. Never replay saved progress.
    private(set) var guardShotStart: ContinuousClock.Instant?
    @Published var remainingSeconds = 0
    @Published var owesLongRest = false
    @Published var cardDismissed = false
    @Published var clockChanged = false
    @Published var today: PomoSummary?
    var skipAction: PomoAction {
        let minutes: Int
        switch phase {
        case .shortRest, .longRest: minutes = preferences.studyMinutes
        case .extending where owesLongRest: minutes = preferences.longMinutes
        default: minutes = preferences.shortMinutes
        }
        return .skip(nextMinutes: minutes)
    }
    @Published var problem: String?
    @Published var canRetry = false

    init(preferences: FocusPreferences = FocusPreferences()) { self.preferences = preferences }

    func apply(_ state: PomoState) {
        if preferences.progressStyle != .tomatoGuard || state.phase != .awaitRest {
            guardShotStart = nil
        } else if state.token != token {
            guardShotStart = phase == .focus && state.groupCount == groupCount + 1 ? .now : nil
        }
        if phase != state.phase { phase = state.phase }
        if isPaused != state.isPaused { isPaused = state.isPaused }
        if token != state.token { token = state.token }
        if groupCount != state.groupCount { groupCount = state.groupCount }
        if owesLongRest != state.owesLongRest { owesLongRest = state.owesLongRest }
        if cardDismissed != state.cardDismissed { cardDismissed = state.cardDismissed }
        if clockChanged != state.clockChanged { clockChanged = state.clockChanged }
    }
}

func validFocusMinutes(_ text: String) -> Int? {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
          let number = Int(value), (1...180).contains(number) else { return nil }
    return number
}

func countdownText(_ seconds: Int) -> String {
    let clamped = max(0, seconds)
    return String(format: "%02d:%02d", clamped / 60, clamped % 60)
}
