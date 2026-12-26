import Foundation

protocol PomoClock {
    var wall: Date { get }
    var monotonic: TimeInterval { get }
    var timeZone: TimeZone { get }
}

struct SystemPomoClock: PomoClock {
    private let origin = ContinuousClock.now
    var wall: Date { Date() }
    var monotonic: TimeInterval {
        let d = origin.duration(to: .now).components
        return Double(d.seconds) + Double(d.attoseconds) * 1e-18
    }
    var timeZone: TimeZone { .current }
}

enum PomoPhase: String, Codable {
    case idle, focus, awaitRest, extending, shortRest, longRest, awaitFocus

    var isRunning: Bool {
        self == .focus || self == .extending || self == .shortRest || self == .longRest
    }
    var isWaiting: Bool { self == .awaitRest || self == .awaitFocus }
}

struct PomoRun: Codable, Equatable {
    // Only paused or resumed runs need a checkpoint. The original segment ID
    // stays stable while each button press invalidates earlier timer callbacks.
    struct Checkpoint: Codable, Equatable {
        let token: UUID
        let remaining: TimeInterval
        let paused: Bool
    }

    let id: UUID
    let started: Date
    let plannedSeconds: Int
    var deadline: Date
    var checkpoint: Checkpoint?

    var token: UUID { checkpoint?.token ?? id }
    var maximumRemaining: TimeInterval { checkpoint?.remaining ?? Double(plannedSeconds) }
}

struct PomoState: Codable, Equatable {
    var phase: PomoPhase = .idle
    var token = UUID()
    var groupCount = 0
    var cardDismissed = false
    var soundAttempted = false
    var clockChanged = false
    var active: PomoRun?
    var recordID: UUID?
    var reminderSegmentID: UUID?
    var owesLongRest: Bool { groupCount == 4 }
    var isPaused: Bool { active?.checkpoint?.paused == true }
    var isTicking: Bool { phase.isRunning && !isPaused }
}

enum PomoRecordStatus: String, Codable {
    case studying, waiting, extending, closed, interrupted
}

struct PomoStudySegment: Codable, Equatable, Identifiable {
    let id: UUID
    let started: Date
    var ended: Date?
    var seconds: Int
    let plannedSeconds: Int
    let isExtension: Bool
}

struct PomoRecord: Codable, Equatable, Identifiable {
    let id: UUID
    let started: Date
    let localDay: String
    var baseCompleted: Bool
    var status: PomoRecordStatus
    var segments: [PomoStudySegment]

    var baseSeconds: Int { segments.first?.seconds ?? 0 }
    var extraSeconds: Int { segments.dropFirst().reduce(0) { $0 + $1.seconds } }
    var totalSeconds: Int { baseSeconds + extraSeconds }
}

struct PomoSummary: Equatable {
    var completed = 0
    var baseSeconds = 0
    var extraSeconds = 0
    var totalSeconds: Int { baseSeconds + extraSeconds }
}

enum PomoAction: Equatable {
    case startFocus(minutes: Int)
    case cancelFocus
    case pause
    case resume
    case skip(nextMinutes: Int)
    case resetGroup
    case extend(minutes: Int)
    case startRest(minutes: Int)
    case expire
    case dismissCard
    case markSoundAttempted
}

struct PomoFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func pomoDay(_ date: Date, zone: TimeZone) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
}
