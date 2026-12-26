// Compile separately from CoreTests.swift with Sources/Core/*.swift and Sources/UI/StatisticsModel.swift.
import Foundation
import Combine

private struct Failure: Error, CustomStringConvertible {
    let description: String
}

private func check(_ passed: @autoclosure () throws -> Bool, _ name: String, line: Int = #line) throws {
    if try !passed() { throw Failure(description: "第 \(line) 行，\(name)") }
}

private let utc = TimeZone(secondsFromGMT: 0)!
private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

private func calendarBoundaries() throws {
    let empty = StudyStatistics(days: [:], now: instant("2024-03-01T00:00:00Z"), zone: utc)
    try check(empty.days.isEmpty && empty.total == 0 && empty.average == 0 && empty.streak == 0 &&
              empty.longest == 0 && empty.todaySeconds == 0 && empty.goal == 1, "新用户空统计")
    try check(empty.cumulative.map(\.seconds) == [0, 0], "空曲线")
    try check(StudyDay.number("2023-02-29") == nil, "不存在的日期不能顺延到下个月")
    try check(StudyDay.number("2024-02-bad-29") == nil, "无效字段不能被忽略后并入已有日期")
    try check(StudyDay.weekday(StudyDay.number(2000, 12, 31)) == 6, "基准日前的周日")
    try check(StudyDay.number(2025) - StudyDay.number(2024) == 366 &&
              StudyDay.number(2024) - StudyDay.number(2023) == 365, "闰年与平年热力图天数")
    let records: [String: PomoSummary] = [
        "2023-12-31": .init(completed: 1, baseSeconds: 80),
        "2024-02-25": .init(completed: 1, baseSeconds: 100),
        "2024-02-26": .init(completed: 1, baseSeconds: 120),
        "2024-02-27": .init(baseSeconds: 15),
        "2024-02-28": .init(completed: 1, baseSeconds: 100),
        "2024-02-29": .init(completed: 1, baseSeconds: 150, extraSeconds: 30),
        "2024-03-01": .init(completed: 1, baseSeconds: 60, extraSeconds: 30),
        "2024-03-02": .init()
    ]
    func snapshot(_ iso: String) -> StudyStatistics {
        StudyStatistics(days: records, now: instant(iso), zone: utc)
    }
    let friday = snapshot("2024-03-01T17:00:00Z")
    try check(friday.week == 505 && friday.month == 90 && friday.todaySeconds == 90,
              "本周从跨月的星期一开始，本月不含闰日")
    try check(friday.total == 685 && friday.completed == 6 && friday.days.count == 7 && friday.average == 97,
              "排除零时长，保留中断时长，延长不另加次数")
    try check(friday.firstYear == 2023 && friday.lastYear == 2024 && friday.streak == 6 && friday.longest == 6,
              "跨年范围与经过闰日的连续学习")
    let saturday = snapshot("2024-03-02T17:00:00Z")
    try check(saturday.todaySeconds == 0 && saturday.streak == 6, "今天尚未学习时保留到昨日的连续天数")
    let monday = snapshot("2024-03-04T00:00:00Z")
    try check(monday.week == 0 && monday.month == 90 && monday.streak == 0 && monday.longest == 6,
              "星期一重新计算周合计，断签后保留最长连续")
}

private func daylightSaving() throws {
    let zone = TimeZone(identifier: "America/New_York")!
    // 12:00 local on the three days surrounding each clock change.
    for (dates, hours) in [
        (["2024-03-09T17:00:00Z", "2024-03-10T16:00:00Z", "2024-03-11T16:00:00Z"], 23),
        (["2024-11-02T16:00:00Z", "2024-11-03T17:00:00Z", "2024-11-04T17:00:00Z"], 25)
    ] {
        let times = dates.map(instant)
        try check(times[1].timeIntervalSince(times[0]) == Double(hours * 3600), "夏令时测试数据")
        let records = Dictionary(uniqueKeysWithValues: times.map {
            (pomoDay($0, zone: zone), PomoSummary(completed: 1, baseSeconds: 60))
        })
        let stats = StudyStatistics(days: records, now: times[2], zone: zone)
        try check(stats.days == [stats.today - 2, stats.today - 1, stats.today] && stats.streak == 3,
                  "夏令时不跳日、不重复")
        try check(stats.week == 60 && stats.month == 180, "夏令时转换后周一仅计一天")
    }
    let late = StudyStatistics(days: [:], now: instant("2025-01-01T03:15:00Z"), zone: zone)
    try check(late.today == StudyDay.number(2024, 12, 31) && late.year == 2024,
              "以选定时区的本地年月日为准")
}

private func curveAndGoals() throws {
    let now = instant("2026-04-07T12:00:00Z")
    let stats = StudyStatistics(days: [
        "2026-04-01": .init(baseSeconds: 60),
        "2026-04-02": .init(baseSeconds: 120, extraSeconds: 30),
        "2026-04-05": .init(baseSeconds: 80)
    ], now: now, zone: utc)
    let points = stats.cumulative
    try check(points.map(\.day) == [0, 1, 2, 4, 5, 7].map { stats.today - 7 + $0 } &&
              points.map(\.seconds) == [0, 60, 210, 210, 290, 290], "累计曲线起点、空档水平段和截至今日的尾点")
    try check(points.last?.seconds == stats.total, "累计曲线与总学习时间一致")
    let goals = [1, 10, 25, 50, 100, 150, 200, 300, 500, 1000, 1500, 2000]
    for (goal, next) in zip(goals, goals.dropFirst()) {
        let before = StudyStatistics(days: ["2026-04-06": .init(baseSeconds: goal * 3600 - 1)],
                                     now: now, zone: utc)
        try check(before.goal == goal && before.reachedToday == nil, "差一秒仍未达成里程碑")
        let reached = StudyStatistics(days: [
            "2026-04-06": .init(baseSeconds: goal * 3600 - 1), "2026-04-07": .init(baseSeconds: 1)
        ], now: now, zone: utc)
        try check(reached.goal == next && reached.reachedToday == goal, "达到阈值即转向下一个目标")
        let yesterday = StudyStatistics(days: ["2026-04-06": .init(baseSeconds: goal * 3600)], now: now, zone: utc)
        try check(yesterday.goal == next && yesterday.reachedToday == nil, "昨日达到的里程碑今日不重复提示")
    }
    let multiple = StudyStatistics(days: ["2026-04-07": .init(baseSeconds: 11 * 3600)], now: now, zone: utc)
    try check(multiple.reachedToday == 10 && multiple.goal == 25, "单日跨过多个阈值时只显示最新里程碑")
}

private final class StatisticsClock: PomoClock {
    var wall = instant("2024-03-01T12:00:00Z")
    var monotonic = 0.0
    let timeZone = utc
    func advance(_ seconds: TimeInterval) {
        wall.addTimeInterval(seconds)
        monotonic += seconds
    }
}

private func inMemoryRefresh() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("statistics-test-" + UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let clock = StatisticsClock()
    let engine = try PomoEngine(databaseURL: dir.appendingPathComponent("test.sqlite"), clock: clock)
    let model = StatisticsModel()
    var redraws = 0
    let subscription = model.$summary.sink { _ in redraws += 1 }
    defer { subscription.cancel() }
    func act(_ action: PomoAction) throws {
        try check(engine.perform(action, token: engine.state.token), "执行 \(action)")
        model.refresh(engine)
        try check(model.problem == nil, "统计刷新不报错")
    }
    func tick(_ seconds: TimeInterval) {
        clock.advance(seconds)
        model.advance(engine)
    }
    try act(.startFocus(minutes: 2))
    tick(1)
    try check(model.summary?.days.count == 1 && model.summary?.total == 1, "首次满一秒显示学习日")
    let count = redraws
    for _ in 0..<58 { tick(1) }
    try check(redraws == count, "分钟不变时不逐秒重绘")
    tick(1)
    try check(model.summary?.total == 60 && redraws == count + 1, "满一分钟按增量刷新")
    tick(8)
    try act(.pause)
    tick(900)
    try check(model.summary?.total == 68 && model.summary?.completed == 0, "暂停冻结且不重复计入")
    try act(.resume)
    tick(3)
    model.refresh(engine)
    try check(model.summary?.total == 71, "继续后仅增加实际学习时长")
    try act(.skip(nextMinutes: 1))
    try check(model.summary?.total == 0 && model.summary?.days.isEmpty == true, "跳过撤回进行中时长和零日")
    try act(.skip(nextMinutes: 1))
    tick(60)
    try act(.expire)
    try act(.extend(minutes: 2))
    tick(62)
    try check(model.summary?.total == 122 && model.summary?.completed == 1, "延长增量与基础学习正确相加")
    try act(.pause)
    try act(.skip(nextMinutes: 2))
    try act(.resetGroup)
    try check(model.summary?.total == 60 && model.summary?.completed == 1, "跳过延长与重置保留已完成基础学习")
    let reopened = StatisticsModel()
    reopened.refresh(engine)
    try check(reopened.summary?.total == model.summary?.total && reopened.summary?.days == model.summary?.days,
              "重新打开统计与内存汇总一致")
}

@main struct StatisticsTests {
    static func main() throws {
        let groups: [(String, () throws -> Void)] = [
            ("S01 日历、闰年、跨月周一、零时长和连续天数", calendarBoundaries),
            ("S02 两种夏令时切换和跨年时区", daylightSaving),
            ("S03 累计曲线和里程碑阈值", curveAndGoals),
            ("S04 计时引擎、内存增量、暂停、跳过和重置", inMemoryRefresh)
        ]
        for (name, test) in groups {
            try test()
            print("通过 " + name)
        }
    }
}
