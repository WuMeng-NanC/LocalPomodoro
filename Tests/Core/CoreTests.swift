import Foundation
import Darwin
import SQLite3

private final class TestClock: PomoClock {
    var wall = ISO8601DateFormatter().date(from: "2026-11-30T06:00:00Z")!
    var monotonic: TimeInterval = 7000
    var timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
    func advance(_ seconds: Double) {
        wall.addTimeInterval(seconds)
        monotonic += seconds
    }
}

private struct Failure: Error, CustomStringConvertible {
    let description: String
}
private func check(_ test: @autoclosure () throws -> Bool, _ message: String, line: Int = #line) throws {
    if try !test() { throw Failure(description: "第 \(line) 行，\(message)") }
}

private final class Fixture {
    let dir: URL
    let database: URL
    let clock = TestClock()
    var engine: PomoEngine

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("pomodoro-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        database = dir.appendingPathComponent("pomodoro.sqlite")
        engine = try PomoEngine(databaseURL: database, clock: clock)
    }
    deinit { try? FileManager.default.removeItem(at: dir) }
    func reopen() throws { engine = try PomoEngine(databaseURL: database, clock: clock) }
    func act(_ action: PomoAction, line: Int = #line) throws {
        try check(engine.perform(action, token: engine.state.token), "动作未生效 \(action) \(engine.errorMessage ?? "")", line: line)
    }
    func finish(_ seconds: Double) throws {
        clock.advance(seconds)
        try act(.expire)
    }
    func sql(_ statement: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(database.path, &db) == SQLITE_OK else { throw Failure(description: "无法打开测试库") }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK else {
            throw Failure(description: String(cString: sqlite3_errmsg(db)))
        }
    }
}

private func cycle() throws {
    let f = try Fixture()
    try check(f.engine.state.phase == .idle && f.engine.state.groupCount == 0, "新库空闲")
    try check(try f.engine.history().isEmpty, "新库无历史")
    for group in 1...2 {
        var restSeconds = 0
        for n in 1...4 {
            try f.act(.startFocus(minutes: 25))
            let id = f.engine.state.token
            try check(f.engine.remaining == 1500, "基础时长")
            try f.finish(1500)
            try check(!f.engine.perform(.expire, token: id), "忽略重复到时")
            try check(f.engine.state.groupCount == n && f.engine.state.owesLongRest == (n == 4), "组内序号")
            f.clock.advance(11)
            let minutes = f.engine.state.owesLongRest ? 15 : 5
            let waitToken = f.engine.state.token
            try f.act(.startRest(minutes: minutes))
            try check(!f.engine.perform(.extend(minutes: 10), token: waitToken), "忽略旧卡片")
            try check(f.engine.state.phase == (n == 4 ? .longRest : .shortRest), "休息类型")
            restSeconds += minutes * 60
            try f.finish(Double(minutes * 60))
            try check(f.engine.state.phase == .awaitFocus && f.engine.state.groupCount == (n == 4 ? 0 : n), "休息结束")
        }
        try check(restSeconds == 30 * 60, "每组休息30分钟")
        let s = try f.engine.summary(for: f.clock.wall)
        try check(s.completed == 4 * group && s.totalSeconds == 100 * 60 * group, "每组学习100分钟")
        try f.reopen()
    }
    try check(try f.engine.history(limit: 3, offset: 6).count == 2, "分页末页")
    let p1 = try f.engine.history(limit: 4)
    let p2 = try f.engine.history(limit: 4, offset: 4)
    try check(p1.last!.started > p2.first!.started, "历史降序")
}

private func extensionsAndInput() throws {
    let f = try Fixture()
    for n in 1...4 {
        try f.act(.startFocus(minutes: 25))
        try f.finish(1500)
        if n < 4 {
            try f.act(.startRest(minutes: 5))
            try f.finish(300)
        }
    }
    let fourth = try f.engine.history()[0].id
    f.clock.advance(8 * 60)
    let waits = f.engine.state.token
    try check(!f.engine.perform(.extend(minutes: 0), token: waits), "拒绝0")
    try check(!f.engine.perform(.extend(minutes: 181), token: waits), "拒绝181")
    for mins in [10, 5] {
        try f.act(.extend(minutes: mins))
        try f.finish(Double(mins * 60))
        try check(f.engine.state.owesLongRest, "延长后仍应长休息")
        try f.reopen()
    }
    let recs = try f.engine.history()
    let last = recs[0]
    try check(recs.count == 4 && last.id == fourth, "延长沿用同一记录")
    try check(last.totalSeconds == 40 * 60 && last.extraSeconds == 15 * 60 && last.baseCompleted, "延长统计")
    try check(last.segments.map(\.seconds) == [1500,600,300], "保存每段实际秒数")
    try check(try f.engine.summary(for: f.clock.wall).completed == 4, "延长不增完成次数")
    try f.act(.startRest(minutes: 20))
    try f.finish(1200)
    try f.act(.startFocus(minutes: 1))
    try f.finish(60)
    for mins in [15,7,1,180] {
        try f.act(.extend(minutes: mins))
        try check(f.engine.remaining == Double(mins * 60), "延长从点击时计时")
        try f.finish(Double(mins * 60))
    }
}

private func waitsAndSound() throws {
    let f = try Fixture()
    try f.act(.startFocus(minutes: 1))
    try f.finish(60)
    for phase in [PomoPhase.awaitRest, .awaitFocus] {
        let token = f.engine.state.token
        try check(f.engine.state.phase == phase && f.engine.state.active == nil, "等待无截止时间")
        try f.act(.markSoundAttempted)
        try check(!f.engine.perform(.markSoundAttempted, token: token), "登记响铃至多一次")
        let before = try f.engine.summary(for: f.clock.wall)
        try f.act(.dismissCard)
        f.clock.advance(2000)
        try f.reopen()
        try check(f.engine.state.token == token && f.engine.state.cardDismissed && f.engine.state.soundAttempted, "等待及收起跨启动")
        try check(try f.engine.summary(for: f.clock.wall) == before, "等待不累计学习时长")
        if phase == .awaitRest {
            try f.act(.startRest(minutes: 5))
            try f.finish(300)
        }
    }
}

private func historyAndMidnight() throws {
    let f = try Fixture()
    f.clock.wall = ISO8601DateFormatter().date(from: "2026-11-30T15:56:00Z")!
    let originalDay = f.clock.wall
    try f.act(.startFocus(minutes: 25))
    let first = f.engine.state.token
    try check(!f.engine.perform(.startFocus(minutes: 25), token: first), "同阶段重复点击")
    f.clock.advance(120)
    try check(try f.engine.summary(for: originalDay).baseSeconds == 120, "进行中汇总")
    try f.act(.cancelFocus)
    try check(f.engine.state.phase == .idle && f.engine.state.groupCount == 0, "中断回到空闲")
    try check(!f.engine.perform(.cancelFocus, token: first), "中断去重")
    try f.act(.startFocus(minutes: 5))
    try f.finish(300)
    try f.act(.extend(minutes: 5))
    f.clock.advance(42)
    try check(try f.engine.history()[0].extraSeconds == 42, "进行中明细")
    try f.reopen()
    try f.finish(258)
    let rows = try f.engine.history()
    try check(rows[0].localDay == "2026-11-30" && rows[1].status == .interrupted, "归开始日")
    let a = try f.engine.summary(for: originalDay)
    try check(a.completed == 1 && a.baseSeconds == 420 && a.extraSeconds == 300, "中断秒数与跨日延长")
    try check(try f.engine.summary(for: f.clock.wall) == PomoSummary(), "次日不重复计入")
}

private func pausesAndSnapshots() throws {
    let f = try Fixture()
    let day = "2026-11-30"
    try check(!f.engine.perform(.pause, token: f.engine.state.token), "空闲不能暂停")
    try f.act(.startFocus(minutes: 1))
    // Before its first pause the run has the same JSON shape as earlier releases.
    let legacy = try Data(contentsOf: f.database)
    try f.reopen()
    try check(try Data(contentsOf: f.database) == legacy, "旧计时快照无须改写")
    try check(try f.engine.dailyTotals().isEmpty && f.engine.liveStudy?.seconds == 0, "尚未学习不计天数")
    func pauseAndResume(after elapsed: Double, waiting: Double) throws {
        let running = f.engine.state
        try check(running.isTicking && !running.isPaused, "可暂停计时中")
        f.clock.advance(elapsed)
        let remaining = f.engine.remaining
        try f.act(.pause)
        let frozen = f.engine.state
        let before = try f.engine.dailyTotals()
        try check(frozen.isPaused && !frozen.isTicking && frozen.token != running.token, "暂停使在途操作失效")
        try check(!f.engine.perform(.skip(nextMinutes: 1), token: running.token), "旧跳过动作失效")
        f.clock.advance(waiting)
        try check(!f.engine.updateWallClock(), "暂停状态下不重新计算截止")
        try check(!f.engine.perform(.expire, token: frozen.token), "暂停期间不可到时")
        try f.reopen()
        try check(f.engine.state == frozen && f.engine.remaining == remaining, "退出并重开保留精确剩余时间")
        try check(try f.engine.dailyTotals() == before, "暂停不累计学习")
        try f.act(.resume)
        try check(!f.engine.perform(.skip(nextMinutes: 1), token: frozen.token), "旧恢复动作失效")
        try check(!f.engine.perform(.pause, token: running.token), "上个计时周期的操作失效")
        try f.reopen()
        try check(f.engine.state.isTicking && f.engine.remaining == remaining, "继续后重开仍保留进度")
    }
    try pauseAndResume(after: 10.25, waiting: 86400)
    try pauseAndResume(after: 0.75, waiting: 3600)
    let live = try f.engine.dailySnapshot()
    try check(live.liveSeconds == 11 && live.days[day]?.baseSeconds == 11 && live.days.count == 1,
              "跨日多次暂停保留原日期与小数秒")
    try f.finish(49)
    try check(f.engine.state.groupCount == 1 && f.engine.liveStudy == nil, "到时完成一次")
    try f.act(.extend(minutes: 1))
    try pauseAndResume(after: 13, waiting: 100)
    let extra = try f.engine.dailySnapshot()
    try check(extra.liveSeconds == 13 && extra.days[day]?.extraSeconds == 13 && extra.days[day]?.totalSeconds == 73,
              "延长增量不重复计算基础时长")
    try f.finish(47)
    try f.act(.startRest(minutes: 1))
    try pauseAndResume(after: 51, waiting: 200)
    try check(f.engine.liveStudy == nil, "休息没有学习增量")
    try f.finish(9)
    let days = try f.engine.dailyTotals()
    try check(days.count == 1 && days[day] == PomoSummary(completed: 1, baseSeconds: 60, extraSeconds: 60),
              "学习与休息均不计暂停秒数")
    try check(f.engine.state.groupCount == 1, "跨日不自动清组")
    try f.act(.startFocus(minutes: 1))
    f.clock.advance(60)
    try check(!f.engine.perform(.pause, token: f.engine.state.token) && f.engine.state.phase == .awaitRest,
              "边界处自然到时优先")
    try check(try f.engine.dailyTotals().count == 2, "按学习开始日分组")
}

private func skipsAndResets() throws {
    let f = try Fixture()
    let day = "2026-11-30"
    try f.act(.startFocus(minutes: 1))
    f.clock.advance(20)
    try f.act(.pause)
    let paused = f.engine.state
    try check(!f.engine.perform(.skip(nextMinutes: 0), token: paused.token) && f.engine.state == paused,
              "跳过时无效时长不得破坏原段")
    try f.act(.skip(nextMinutes: 3))
    try f.reopen()
    try check(f.engine.state.phase == .shortRest && f.engine.remaining == 180 && f.engine.state.groupCount == 0,
              "跳过暂停中的学习立刻短休")
    try check(try f.engine.dailyTotals().isEmpty, "跳过整段不计时长和学习天数")
    try f.act(.pause)
    try f.act(.skip(nextMinutes: 1))
    for count in 1...4 {
        try check(f.engine.state.phase == .focus && f.engine.remaining == 60 &&
                  f.engine.state.groupCount == count - 1, "跳过休息后开始学习且不增加组数")
        try f.finish(60)
        if count < 4 {
            try f.act(.startRest(minutes: 4))
            try f.act(.skip(nextMinutes: 1))
        }
    }
    try f.act(.extend(minutes: 1))
    try f.finish(60)
    try f.act(.extend(minutes: 1))
    f.clock.advance(45)
    try f.act(.skip(nextMinutes: 15))
    try check(f.engine.state.phase == .longRest && f.engine.remaining == 900, "第四次延长被跳过仍为长休")
    let kept = PomoSummary(completed: 4, baseSeconds: 240, extraSeconds: 60)
    try check(try f.engine.dailyTotals()[day] == kept, "仅跳过当前延长，已完成段全部保留")
    f.clock.advance(121)
    try f.act(.pause)
    f.clock.advance(1000)
    try f.reopen()
    try check(f.engine.remaining == 779 && f.engine.state.groupCount == 4, "长休可暂停")
    try f.act(.resume)
    try f.act(.skip(nextMinutes: 2))
    try check(f.engine.state.phase == .focus && f.engine.remaining == 120 && f.engine.state.groupCount == 0,
              "跳过长休立刻开始新一组")
    f.clock.advance(30)
    try f.act(.pause)
    try f.act(.resetGroup)
    try f.reopen()
    try check(f.engine.state.phase == .idle && f.engine.state.active == nil && !f.engine.state.isPaused,
              "重置清除暂停与倒计时")
    try check(try f.engine.dailyTotals()[day] == kept, "重置保留学习成果，丢弃未完成学习")
    for phase in [PomoPhase.awaitRest, .extending, .shortRest, .awaitFocus] {
        let previous = try f.engine.dailyTotals()[day]!
        try f.act(.startFocus(minutes: 1))
        try f.finish(60)
        if phase == .extending {
            try f.act(.extend(minutes: 1))
            f.clock.advance(18)
        } else if phase == .shortRest || phase == .awaitFocus {
            try f.act(.startRest(minutes: 1))
            if phase == .awaitFocus { try f.finish(60) }
        }
        try f.act(.resetGroup)
        try f.reopen()
        try check(f.engine.state.phase == .idle && f.engine.state.groupCount == 0 &&
                  f.engine.state.reminderSegmentID == nil && f.engine.state.recordID == nil,
                  "手动重置清除组内进度、提醒、待操作状态")
        let now = try f.engine.dailyTotals()[day]!
        try check(now.completed == previous.completed + 1 && now.totalSeconds == previous.totalSeconds + 60,
                  "重置不会回退此前完成的时长")
    }
}

private func dailyTotalsAndRollback() throws {
    let f = try Fixture()
    for _ in 1...35 {
        try f.act(.startFocus(minutes: 1))
        try f.finish(60)
        try f.act(.resetGroup)
        f.clock.advance(86400 - 60)
    }
    let old = try f.engine.dailyTotals()
    try check(old.count == 35 && old.values.allSatisfy({ $0.completed == 1 && $0.totalSeconds == 60 }),
              "统计读取全部日期，不受历史分页限制")
    try f.act(.startFocus(minutes: 1))
    f.clock.advance(29)
    try f.act(.pause)
    let frozen = f.engine.state
    try f.sql("CREATE TRIGGER fail_skip BEFORE UPDATE ON records BEGIN SELECT RAISE(ABORT, 'fail-skip'); END")
    try check(!f.engine.perform(.skip(nextMinutes: 2), token: frozen.token), "模拟跳过时写入失败")
    let disk = try PomoStore(url: f.database)
    try check(try disk.load().0 == frozen && f.engine.remaining == 31, "跳过的快照和记录共同回滚")
    try f.sql("DROP TRIGGER fail_skip")
    try check(f.engine.retry() && !f.engine.retry(), "跳过仅重试一次")
    try f.reopen()
    try check(try f.engine.dailyTotals() == old && f.engine.state.phase == .shortRest, "失败恢复仍保留全部旧数据")
}

private func recoveryAndClocks() throws {
    let f = try Fixture()
    try f.act(.startFocus(minutes: 25))
    let running = f.engine.state.token
    f.clock.advance(500)
    try f.reopen()
    try check(f.engine.remaining == 1000 && running == f.engine.state.token, "退出后按绝对截止恢复")
    f.clock.wall.addTimeInterval(7200)
    try check(f.engine.remaining == 1000, "前拨不影响单调时钟")
    try check(f.engine.updateWallClock(), "校时保存截止")
    try f.reopen()
    try check(f.engine.remaining == 1000, "重开沿用新截止")
    f.clock.timeZone = TimeZone(secondsFromGMT: -7 * 3600)!
    try check(f.engine.remaining == 1000, "变更时区不影响剩余量")
    f.clock.wall.addTimeInterval(-3600)
    try check(f.engine.updateWallClock(), "后拨保存截止")
    try check(f.engine.remaining == 1000, "后拨不改本段")
    f.clock.wall.addTimeInterval(-24 * 3600)
    try f.reopen()
    try check(f.engine.remaining == 1500 && f.engine.state.clockChanged, "终止期间时钟早于起点，剩余封顶")
    f.clock.advance(7 * 86400)
    try f.reopen()
    let expired = f.engine.state
    try check(expired.phase == .awaitRest && expired.groupCount == 1, "睡过一周仅结算一段")
    try check(try f.engine.history()[0].totalSeconds == 1500, "到时按原时长封顶")
    try check(!f.engine.perform(.expire, token: running), "恢复后过期回调无效")
    try f.reopen()
    try check(f.engine.state == expired && !f.engine.state.soundAttempted, "展示前退出仍保留待提醒")
    try f.act(.markSoundAttempted)
    try f.reopen()
    try check(!f.engine.perform(.markSoundAttempted, token: expired.token), "播放前登记跨崩溃去重")
    try f.act(.startRest(minutes: 5))
    f.clock.advance(139)
    try check(f.engine.remaining == 161, "唤醒时未到点")
    try f.finish(9 * 3600)
    try check(f.engine.state.phase == .awaitFocus && f.engine.state.groupCount == 1, "休息到时即等待")
}

private func transactionsAndDamage() throws {
    let f = try Fixture()
    try f.act(.startFocus(minutes: 1))
    let initial = f.engine.state
    f.clock.advance(60)
    try f.sql("CREATE TRIGGER fail_change BEFORE UPDATE ON records BEGIN SELECT RAISE(ABORT, 'test-write-fault'); END")
    try check(!f.engine.perform(.expire, token: initial.token), "模拟记录写失败")
    try check(f.engine.state == initial && f.engine.errorMessage != nil, "保留已提交状态与失败提示")
    // Read independently to check that the snapshot half of the transaction rolled back.
    let disk = try PomoStore(url: f.database)
    let onDisk = try disk.load().0
    try check(onDisk == initial, "快照与记录共同回滚")
    try check(try disk.record(initial.recordID!).baseCompleted == false, "失败无半条历史")
    try f.sql("DROP TRIGGER fail_change")
    try check(f.engine.retry() && f.engine.errorMessage == nil, "保留动作可重试")
    try check(f.engine.state.reminderSegmentID == initial.token && f.engine.state.groupCount == 1, "重试沿用段标识")
    try check(!f.engine.retry(), "重试不会重复应用")
    try f.reopen()
    try check(try f.engine.history().count == 1, "重开后唯一记录")

    let corrupt = f.dir.appendingPathComponent("damaged.sqlite")
    let original = Data("corrupt SQLite fixture".utf8)
    try original.write(to: corrupt)
    do {
        _ = try PomoEngine(databaseURL: corrupt, clock: f.clock)
        throw Failure(description: "错误接受损坏库")
    } catch is Failure {
        throw Failure(description: "错误接受损坏库")
    } catch {
        try check(!error.localizedDescription.isEmpty, "提示损坏原因")
    }
    try check(try Data(contentsOf: corrupt) == original, "损坏库逐字节留存")
    try f.sql("UPDATE snapshot SET payload=x'30'")
    do {
        _ = try PomoEngine(databaseURL: f.database, clock: f.clock)
        throw Failure(description: "错误接受损坏快照")
    } catch let e as PomoFailure {
        try check(e.message.contains("快照"), "说明受影响部分")
    }
    try check(try disk.history(limit: 1, offset: 0).first?.baseCompleted == true, "坏快照仍保留历史")
}

private func unsupportedAndDamagedHistory() throws {
    let f = try Fixture()
    let empty = f.dir.appendingPathComponent("empty.sqlite")
    try Data().write(to: empty)
    do {
        _ = try PomoEngine(databaseURL: empty, clock: f.clock)
        throw Failure(description: "零字节文件被视为新库")
    } catch let e as PomoFailure {
        try check(e.message.contains("原文件"), "零字节库给出保留提示")
    }
    try check(try Data(contentsOf: empty).isEmpty, "未覆盖零字节文件")

    try f.act(.startFocus(minutes: 1))
    try f.finish(60)
    try f.act(.startRest(minutes: 5))
    try f.finish(300)
    try f.sql("PRAGMA user_version=0")
    let legacyBytes = try Data(contentsOf: f.database)
    do {
        try f.reopen()
        throw Failure(description: "兼容性未知的旧数据库遭覆盖")
    } catch let e as PomoFailure {
        try check(e.message.contains("版本"), "旧库给出版本提示")
    }
    try check(try Data(contentsOf: f.database) == legacyBytes, "旧库全部字节不变")
    try f.sql("PRAGMA user_version=1")
    try f.sql("UPDATE records SET payload=x'30'")
    let damagedBytes = try Data(contentsOf: f.database)
    try f.reopen()
    try check(f.engine.state.phase == .awaitFocus, "旧明细损坏不篡改有效状态")
    do {
        _ = try f.engine.history()
        throw Failure(description: "损坏的历史被误报为空或可读")
    } catch let e as PomoFailure {
        try check(e.message.contains("学习记录损坏"), "提示损坏部分")
    }
    try check(try Data(contentsOf: f.database) == damagedBytes, "读取异常明细后原库字节不变")
}

private func firstCreationFailure(database: URL) throws {
    // A zero file-size limit forces the real SQLite schema transaction to fail.
    // Only this disposable child process inherits the temporary limit and signal handler.
    var previous = rlimit()
    try check(getrlimit(RLIMIT_FSIZE, &previous) == 0, "读取进程文件大小限制")
    var limited = previous
    limited.rlim_cur = 0
    _ = signal(SIGXFSZ, SIG_IGN)
    try check(setrlimit(RLIMIT_FSIZE, &limited) == 0, "限制测试子进程建库写入")
    var failed = false
    do { _ = try PomoEngine(databaseURL: database) } catch { failed = true }
    try check(setrlimit(RLIMIT_FSIZE, &previous) == 0, "恢复子进程写入")
    try check(failed, "真实初次建库事务已失败")
    let tree = try FileManager.default.contentsOfDirectory(atPath: database.deletingLastPathComponent().path)
    try check(tree.isEmpty, "失败后不留下空正式库、临时库或 journal")
    let engine = try PomoEngine(databaseURL: database)
    try check(engine.perform(.startFocus(minutes: 1), token: engine.state.token), "解除故障后重试并开始学习")
    let reopened = try PomoEngine(databaseURL: database)
    try check(reopened.state.phase == .focus && (try reopened.history().count) == 1, "首次重试所得数据库可持久化")
}

private func newDatabasePublication() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pomo-create-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let db = directory.appendingPathComponent("timer.sqlite")
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    child.arguments = ["--new-database-fault", db.path]
    try child.run()
    child.waitUntilExit()
    try check(child.terminationStatus == 0, "临时写失败后首次建库可重试")

    let concurrent = directory.appendingPathComponent("concurrent.sqlite")
    // A killed initializer may leave its private schema file and a partial rollback journal.
    let temporary = directory.appendingPathComponent(".concurrent.sqlite.initializing")
    try Data("incomplete".utf8).write(to: temporary)
    try Data([0,1]).write(to: URL(fileURLWithPath: temporary.path + "-journal"))
    let resultsLock = NSLock()
    var tokens: [UUID] = []
    var failures: [String] = []
    DispatchQueue.concurrentPerform(iterations: 8) { _ in
        do {
            let engine = try PomoEngine(databaseURL: concurrent)
            resultsLock.lock()
            tokens.append(engine.state.token)
            resultsLock.unlock()
        } catch {
            resultsLock.lock()
            failures.append(error.localizedDescription)
            resultsLock.unlock()
        }
    }
    try check(failures.isEmpty && tokens.count == 8 && Set(tokens).count == 1, "并发初始化均读取同一份已发布快照")
    let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    try check(Set(contents) == Set(["timer.sqlite", "concurrent.sqlite"]), "残余临时文件已清理")
}

// Each child edits only its own temporary fixture. The parent kills it at an
// explicit checkpoint and opens the database in a fresh engine.
private func runCrashWorker(database: URL, mode: String) throws {
    let clock = TestClock()
    let engine = try PomoEngine(databaseURL: database, clock: clock)
    let token = engine.state.token
    try check(engine.perform(.startFocus(minutes: 1), token: token), "子进程开始计时")
    if mode == "paused" {
        clock.advance(7.5)
        try check(engine.perform(.pause, token: engine.state.token), "子进程暂停")
    }
    if mode == "waiting" || mode == "dismissed" {
        clock.advance(60)
        try check(engine.perform(.expire, token: engine.state.token), "子进程结算")
        if mode == "dismissed" {
            try check(engine.perform(.markSoundAttempted, token: engine.state.token), "登记提醒")
            try check(engine.perform(.dismissCard, token: engine.state.token), "收起提醒")
        }
    }
    var transaction: OpaquePointer?
    if mode == "uncommitted" {
        guard sqlite3_open(database.path, &transaction) == SQLITE_OK,
              sqlite3_exec(transaction, "BEGIN IMMEDIATE; UPDATE snapshot SET payload=x'30'; DELETE FROM records", nil, nil, nil) == SQLITE_OK
        else { throw Failure(description: "子进程模拟未提交事务") }
    }
    try FileHandle.standardOutput.write(contentsOf: Data([1]))
    while true { pause() }
}

private func processDeath() throws {
    for mode in ["running", "paused", "waiting", "dismissed", "uncommitted"] {
        let f = try Fixture()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        child.arguments = ["--crash-worker", f.database.path, mode]
        let ready = Pipe()
        child.standardOutput = ready
        try child.run()
        let data = try ready.fileHandleForReading.read(upToCount: 1)
        guard data == Data([1]) else {
            throw Failure(description: "子进程未到达测试检查点")
        }
        try check(kill(child.processIdentifier, SIGKILL) == 0, "终止测试子进程")
        child.waitUntilExit()
        try check(child.terminationReason == .uncaughtSignal, "测试进程已强制结束")
        f.clock.advance(13)
        try f.reopen()
        let state = f.engine.state
        switch mode {
        case "running", "uncommitted":
            try check(f.engine.remaining == 47 && state.phase == .focus, "真实进程中断后恢复未到时段")
            try f.finish(47)
            try check(try f.engine.history()[0].totalSeconds == 60, "回滚残留事务")
        case "paused":
            try check(f.engine.remaining == 52.5 && state.isPaused, "进程强制终止后保留暂停状态与余量")
            try f.act(.resume)
            try f.finish(52.5)
            try check(try f.engine.history()[0].totalSeconds == 60, "中断后继续仅结算实际学习秒数")
        case "waiting":
            try check(state.phase == .awaitRest && !state.cardDismissed && !state.soundAttempted, "提示之前被强制结束")
        default:
            try check(state.phase == .awaitRest && state.cardDismissed && state.soundAttempted, "收起之后被强制结束")
        }
        try check(try f.engine.history().count == 1, "强制结束后记录唯一")
    }
}

@main struct CoreTests {
    static func main() throws {
        let arguments = CommandLine.arguments
        if arguments.count == 3 && arguments[1] == "--new-database-fault" {
            try firstCreationFailure(database: URL(fileURLWithPath: arguments[2]))
            return
        }
        if arguments.count == 4 && arguments[1] == "--crash-worker" {
            try runCrashWorker(database: URL(fileURLWithPath: arguments[2]), mode: arguments[3])
            return
        }
        let groups: [(String, () throws -> Void)] = [
            ("A01/A02 新库、两个默认周期、分页", cycle),
            ("A03/A04 延长、上下界、同一记录", extensionsAndInput),
            ("A05/A08 两类等待、收起和声音去重", waitsAndSound),
            ("A09 中断、实时查询与跨午夜历史", historyAndMidnight),
            ("B01 暂停、继续、重开、跨日与实时统计", pausesAndSnapshots),
            ("B02 跳过四阶段与手动重置", skipsAndResets),
            ("B03 全量历史统计、跳过事务回滚与重试", dailyTotalsAndRollback),
            ("A10/A11 睡眠、异常退出、时区与校时", recoveryAndClocks),
            ("A11 事务回滚、重试与损坏保护", transactionsAndDamage),
            ("A11 零字节、旧版本和单条损坏明细保留原件", unsupportedAndDamagedHistory),
            ("A11 五个真实子进程强制终止并重开数据库", processDeath),
            ("A11 首次建库失败重试、并发发布和临时文件清理", newDatabasePublication)
        ]
        for (name, test) in groups {
            try test()
            print("通过 " + name)
        }
    }
}
