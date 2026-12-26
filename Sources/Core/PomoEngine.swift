import Foundation

/// The application serializes commands from its windows and timer on the main thread.
final class PomoEngine {
    private let store: PomoStore
    private let clock: PomoClock
    private(set) var state: PomoState
    private(set) var errorMessage: String?
    private var revision: Int
    private var currentRecord: PomoRecord?
    private var monotonicDeadline: TimeInterval?

    private struct Change {
        var state: PomoState
        var recordToSave: PomoRecord?
        var monotonicDeadline: TimeInterval?
    }
    private var pending: Change?

    init(databaseURL: URL, clock: PomoClock = SystemPomoClock()) throws {
        self.clock = clock
        store = try PomoStore(url: databaseURL)
        (state, revision) = try store.load()
        if let id = state.recordID {
            let record = try store.record(id)
            let last = record.segments.last
            let valid: Bool
            switch state.phase {
            case .focus: valid = record.status == .studying && !record.baseCompleted
            case .extending: valid = record.status == .extending && record.baseCompleted
            case .awaitRest: valid = record.status == .waiting && record.baseCompleted
            default: valid = false
            }
            guard valid, state.active == nil || (last?.id == state.active?.id && last?.ended == nil)
            else { throw PomoFailure("当前学习记录与计时快照不一致，原数据库已保留。") }
            currentRecord = record
        }
        guard state.isTicking, let run = state.active else { return }
        let now = clock.wall
        let raw = run.deadline.timeIntervalSince(now)
        let bounded = min(run.maximumRemaining, raw)
        monotonicDeadline = clock.monotonic + bounded
        if bounded <= 0 {
            perform(.expire, token: state.token)
        } else if now < run.started || raw > bounded {
            var change = unchanged()
            change.state.clockChanged = true
            change.state.active?.deadline = now.addingTimeInterval(bounded)
            commit(change)
        }
    }

    var remaining: TimeInterval {
        guard let run = state.active else { return 0 }
        if state.isPaused { return run.maximumRemaining }
        guard let deadline = monotonicDeadline else { return 0 }
        return min(run.maximumRemaining, max(0, deadline - clock.monotonic))
    }

    private var elapsed: Int {
        guard let run = state.active else { return 0 }
        return min(run.plannedSeconds, max(0, Int(floor(Double(run.plannedSeconds) - remaining))))
    }

    private func unchanged() -> Change {
        Change(state: state, recordToSave: nil, monotonicDeadline: monotonicDeadline)
    }

    @discardableResult private func commit(_ change: Change) -> Bool {
        do {
            try store.save(change.state, revision: revision, record: change.recordToSave)
            state = change.state
            revision += 1
            monotonicDeadline = change.monotonicDeadline
            if state.recordID == nil {
                currentRecord = nil
            } else if let record = change.recordToSave {
                currentRecord = record
            }
            pending = nil
            errorMessage = nil
            return true
        } catch {
            // Keep the exact segment IDs, timestamps and target state for retry.
            pending = change
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult func retry() -> Bool {
        guard let pending else { return false }
        return commit(pending)
    }

    /// Wall time only supplies the recovery deadline. It never drives a running timer.
    @discardableResult func updateWallClock() -> Bool {
        guard pending == nil, let run = state.active, let deadline = monotonicDeadline else { return false }
        let reconstructed = clock.wall.addingTimeInterval(deadline - clock.monotonic)
        guard abs(reconstructed.timeIntervalSince(run.deadline)) > 0.05 else { return false }
        var change = unchanged()
        change.state.active?.deadline = reconstructed
        change.state.clockChanged = true
        return commit(change)
    }

    @discardableResult func perform(_ action: PomoAction, token: UUID) -> Bool {
        guard pending == nil, token == state.token else { return false }
        let left = remaining
        if state.isTicking, left == 0, action != .expire {
            perform(.expire, token: token)
            return false
        }
        var change = unchanged()
        switch action {
        case .startFocus(let minutes):
            guard state.phase == .idle || state.phase == .awaitFocus,
                  startFocus(minutes, change: &change) else { return false }
        case .cancelFocus:
            guard state.phase == .focus, var record = currentRecord else { return false }
            finishLast(&record, seconds: elapsed, end: clock.wall)
            record.status = .interrupted
            change.recordToSave = record
            change.state = PomoState(groupCount: state.groupCount)
            change.monotonicDeadline = nil
        case .pause, .resume:
            let pausing = action == .pause
            guard var run = state.active, pausing != state.isPaused, left > 0 else { return false }
            run.checkpoint = .init(token: UUID(), remaining: left, paused: pausing)
            if pausing {
                change.monotonicDeadline = nil
            } else {
                run.deadline = clock.wall.addingTimeInterval(left)
                change.monotonicDeadline = clock.monotonic + left
            }
            change.state.active = run
            change.state.token = run.token
        case .skip(let minutes):
            guard state.phase.isRunning else { return false }
            if state.phase == .shortRest || state.phase == .longRest {
                if state.phase == .longRest { change.state.groupCount = 0 }
                guard startFocus(minutes, change: &change) else { return false }
            } else {
                let rest: PomoPhase = state.phase == .extending && state.owesLongRest ? .longRest : .shortRest
                guard start(rest, minutes: minutes, change: &change) != nil else { return false }
                closeRecord(change: &change)
            }
        case .resetGroup:
            closeRecord(change: &change)
            change.state = PomoState()
            change.monotonicDeadline = nil
        case .extend(let minutes):
            guard state.phase == .awaitRest, var record = currentRecord,
                  let run = start(.extending, minutes: minutes, change: &change) else { return false }
            record.status = .extending
            record.segments.append(segment(run, extra: true))
            change.recordToSave = record
        case .startRest(let minutes):
            guard state.phase == .awaitRest,
                  start(state.owesLongRest ? .longRest : .shortRest, minutes: minutes, change: &change) != nil
            else { return false }
            closeRecord(change: &change)
        case .expire:
            guard let run = state.active, let deadline = monotonicDeadline, left == 0 else { return false }
            change.monotonicDeadline = nil
            change.state.active = nil
            change.state.token = UUID()
            change.state.reminderSegmentID = run.id
            change.state.cardDismissed = false
            change.state.soundAttempted = false
            if state.phase == .focus || state.phase == .extending {
                guard var record = currentRecord else { return false }
                // A delayed timer callback (including a wake) must end at its logical deadline.
                let ended = clock.wall.addingTimeInterval(deadline - clock.monotonic)
                finishLast(&record, seconds: run.plannedSeconds, end: ended)
                record.status = .waiting
                record.baseCompleted = true
                change.recordToSave = record
                change.state.phase = .awaitRest
                if state.phase == .focus { change.state.groupCount += 1 }
            } else {
                change.state.phase = .awaitFocus
                if state.phase == .longRest { change.state.groupCount = 0 }
            }
        case .dismissCard:
            guard state.phase.isWaiting, !state.cardDismissed else { return false }
            change.state.cardDismissed = true
        case .markSoundAttempted:
            guard state.phase.isWaiting, !state.soundAttempted, !state.cardDismissed else { return false }
            change.state.soundAttempted = true
        }
        return commit(change)
    }

    private func startFocus(_ minutes: Int, change: inout Change) -> Bool {
        guard let run = start(.focus, minutes: minutes, change: &change) else { return false }
        let id = UUID()
        change.state.recordID = id
        change.recordToSave = PomoRecord(
            id: id, started: run.started, localDay: pomoDay(run.started, zone: clock.timeZone),
            baseCompleted: false, status: .studying, segments: [segment(run, extra: false)]
        )
        return true
    }

    private func closeRecord(change: inout Change) {
        guard var record = currentRecord else { return }
        // Skip/reset discards only the unfinished segment. Completed base and
        // extension times in the same record are never reduced.
        if record.segments.last?.ended == nil {
            finishLast(&record, seconds: 0, end: clock.wall)
        }
        record.status = record.baseCompleted ? .closed : .interrupted
        change.recordToSave = record
        change.state.recordID = nil
    }

    private func start(_ phase: PomoPhase, minutes: Int, change: inout Change) -> PomoRun? {
        guard (1...180).contains(minutes) else { return nil }
        let seconds = minutes * 60
        let start = clock.wall
        let run = PomoRun(id: UUID(), started: start, plannedSeconds: seconds,
                          deadline: start.addingTimeInterval(TimeInterval(seconds)))
        change.monotonicDeadline = clock.monotonic + TimeInterval(seconds)
        change.state.phase = phase
        change.state.token = run.id
        change.state.active = run
        change.state.reminderSegmentID = nil
        change.state.cardDismissed = false
        change.state.soundAttempted = false
        change.state.clockChanged = false
        return run
    }

    private func segment(_ run: PomoRun, extra: Bool) -> PomoStudySegment {
        PomoStudySegment(id: run.id, started: run.started, ended: nil, seconds: 0,
                         plannedSeconds: run.plannedSeconds, isExtension: extra)
    }

    private func finishLast(_ record: inout PomoRecord, seconds: Int, end: Date) {
        let i = record.segments.count - 1
        record.segments[i].seconds = seconds
        record.segments[i].ended = end
    }

    func summary(for date: Date = Date()) throws -> PomoSummary {
        let day = pomoDay(date, zone: clock.timeZone)
        var summary = try store.summary(day: day)
        if let study = liveStudy, study.day == day {
            addLiveSeconds(study.seconds, to: &summary)
        }
        return summary
    }

    var liveStudy: (day: String, seconds: Int)? {
        guard let record = currentRecord, state.phase == .focus || state.phase == .extending else { return nil }
        return (record.localDay, elapsed)
    }

    func dailyTotals() throws -> [String: PomoSummary] {
        try dailySnapshot().days
    }

    func dailySnapshot() throws -> (days: [String: PomoSummary], liveSeconds: Int) {
        var days = try store.dailyTotals()
        let live = liveStudy
        if let study = live, study.seconds > 0 {
            addLiveSeconds(study.seconds, to: &days[study.day, default: PomoSummary()])
        }
        return (days, live?.seconds ?? 0)
    }

    private func addLiveSeconds(_ value: Int, to summary: inout PomoSummary) {
        if state.phase == .focus { summary.baseSeconds += value }
        else { summary.extraSeconds += value }
    }

    func history(limit: Int = 30, offset: Int = 0) throws -> [PomoRecord] {
        var page = try store.history(limit: limit, offset: offset)
        if let id = state.recordID, state.phase == .focus || state.phase == .extending,
           let i = page.firstIndex(where: { $0.id == id }) {
            let last = page[i].segments.count - 1
            page[i].segments[last].seconds = elapsed
        }
        return page
    }
}
