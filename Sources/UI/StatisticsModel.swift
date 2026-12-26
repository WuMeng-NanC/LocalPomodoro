import Foundation
import Combine

/// Exists only while the statistics window is open. Keep daily aggregates, not
/// individual records. A ticking timer changes the current day in memory only.
final class StatisticsModel: ObservableObject {
    @Published private(set) var summary: StudyStatistics?
    @Published private(set) var problem: String?
    private var daily: [String: PomoSummary] = [:]
    private var lastLive = 0
    private var token: UUID?

    init(summary: StudyStatistics? = nil) { self.summary = summary }

    func refresh(_ engine: PomoEngine) {
        do {
            if token != engine.state.token || problem != nil {
                (daily, lastLive) = try engine.dailySnapshot()
                token = engine.state.token
            } else {
                updateLive(engine)
            }
            if problem != nil { problem = nil }
            summary = StudyStatistics(days: daily)
        } catch {
            problem = "暂时无法读取统计数据。\(error.localizedDescription)"
            summary = nil
        }
    }

    private func updateLive(_ engine: PomoEngine) {
        guard let live = engine.liveStudy, live.seconds > lastLive else { return }
        let delta = live.seconds - lastLive
        if engine.state.phase == .extending {
            daily[live.day, default: PomoSummary()].extraSeconds += delta
        } else {
            daily[live.day, default: PomoSummary()].baseSeconds += delta
        }
        lastLive = live.seconds
    }

    func advance(_ engine: PomoEngine) {
        guard let live = engine.liveStudy, let summary, token == engine.state.token else { return }
        let delta = live.seconds - lastLive
        guard delta > 0 else { return }
        // The dashboard displays whole minutes. Redraw only on a visible change.
        let day = daily[live.day]?.totalSeconds ?? 0
        if day == 0 || [day, summary.total, summary.week, summary.month].contains(where: {
            $0 / 60 != ($0 + delta) / 60
        }) {
            refresh(engine)
        }
    }
}
