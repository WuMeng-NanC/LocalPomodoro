import Foundation

private final class GuardTestClock: PomoClock {
    var wall = Date(timeIntervalSince1970: 1_704_067_200)
    var monotonic: TimeInterval = 0
    let timeZone = TimeZone(secondsFromGMT: 0)!

    func advance(_ seconds: TimeInterval) {
        wall.addTimeInterval(seconds)
        monotonic += seconds
    }
}

/// Drive the real timer and its view model without starting the desktop app.
@main
struct GuardProgressChecks {
    static func main() throws {
        let suite = "cn.local.pomodoro.guardchecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(FocusPreferences(defaults: defaults).progressStyle == .native)
        defaults.set("unknown", forKey: "progressStyle")
        let preferences = FocusPreferences(defaults: defaults)
        precondition(preferences.progressStyle == .native, "未知样式应回退到原生圆点")
        preferences.progressStyle = .tomatoGuard
        precondition(FocusPreferences(defaults: defaults).progressStyle == .tomatoGuard)
        print("通过 默认样式、非法值回退与样式持久化")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try exercise(database: directory.appendingPathComponent("timer.sqlite"), defaults: defaults)
    }

    private static func exercise(database: URL, defaults: UserDefaults) throws {
        let clock = GuardTestClock()
        var engine = try PomoEngine(databaseURL: database, clock: clock)
        var model = FocusViewModel(preferences: FocusPreferences(defaults: defaults))
        func sync() {
            let state = engine.state
            model.apply(state)
            precondition(model.phase == state.phase && model.token == state.token)
            precondition(model.isPaused == state.isPaused && model.groupCount == state.groupCount)
            precondition(model.owesLongRest == state.owesLongRest)
            if state.phase != .awaitRest {
                precondition(model.guardShotStart == nil, "离开待休息阶段应清除动画")
            }
        }
        func act(_ action: PomoAction, after seconds: TimeInterval = 0) {
            clock.advance(seconds)
            let accepted = engine.perform(action, token: model.token)
            precondition(accepted, "动作失败 \(action) \(engine.errorMessage ?? "")")
            sync()
        }
        sync()
        act(.startFocus(minutes: 25))
        act(.pause, after: 90)
        clock.advance(1800)
        sync()
        precondition(model.isPaused && engine.remaining == 1410 && model.groupCount == 0)
        act(.resume)
        act(model.skipAction)
        precondition(model.phase == .shortRest && model.groupCount == 0)
        act(model.skipAction)
        precondition(model.phase == .focus && model.groupCount == 0)
        clock.advance(120)
        let running = engine.state
        for style in [FocusProgressStyle.native, .tomatoGuard] {
            model.preferences.progressStyle = style
            sync()
            precondition(engine.state == running && engine.remaining == 1380)
        }
        print("通过 暂停、继续、跳过学习和短休、计时中切换样式")

        var previousShot: ContinuousClock.Instant?
        for count in 1...4 {
            if count > 1 { act(.startFocus(minutes: 25)) }
            let token = model.token
            act(.expire, after: count == 1 ? 1380 : 1500)
            precondition(model.phase == .awaitRest && model.groupCount == count)
            precondition(model.owesLongRest == (count == 4))
            guard let shot = model.guardShotStart else { preconditionFailure("完成后未触发动画") }
            precondition(shot != previousShot)
            previousShot = shot
            precondition(!engine.perform(.expire, token: token))
            sync()
            precondition(model.guardShotStart == shot, "重复同步不应重播")
            act(.markSoundAttempted)
            precondition(model.guardShotStart == shot, "登记提醒不应重播")

            if count == 1 {
                engine = try PomoEngine(databaseURL: database, clock: clock)
                model = FocusViewModel(preferences: FocusPreferences(defaults: defaults))
                sync()
                precondition(model.phase == .awaitRest && model.groupCount == 1)
                precondition(model.guardShotStart == nil, "重开应用只应恢复进度")
            }
            if count == 4 {
                act(.extend(minutes: 5))
                act(.expire, after: 300)
                precondition(model.phase == .awaitRest && model.guardShotStart == nil)
                precondition(model.groupCount == 4 && model.owesLongRest)
            }
            let minutes = count == 4 ? 15 : 5
            act(.startRest(minutes: minutes))
            precondition(model.phase == (count == 4 ? .longRest : .shortRest))
            precondition(model.groupCount == count)
            act(.expire, after: Double(minutes * 60))
            precondition(model.phase == .awaitFocus && model.groupCount == (count == 4 ? 0 : count))
        }
        let summary = try engine.summary(for: clock.wall)
        precondition(summary.completed == 4 && summary.baseSeconds == 6000 && summary.extraSeconds == 300)
        print("通过 四次专注各触发一次、重复同步与恢复不重播、延长不计次、长休结束归零")

        model.preferences.progressStyle = .native
        act(.startFocus(minutes: 1))
        act(.expire, after: 60)
        precondition(model.groupCount == 1 && model.guardShotStart == nil)
        model.preferences.progressStyle = .tomatoGuard
        sync()
        precondition(model.guardShotStart == nil, "切换样式不应补播原生模式下的完成事件")
        act(.startRest(minutes: 5))
        act(.expire, after: 300)
        act(.startFocus(minutes: 1))
        act(.expire, after: 60)
        precondition(model.groupCount == 2 && model.guardShotStart != nil)
        act(.resetGroup)
        precondition(model.phase == .idle && model.groupCount == 0)
        let afterReset = try engine.summary(for: clock.wall)
        precondition(afterReset.completed == 6, "重置本组必须保留已完成记录")
        print("通过 原生模式无动画、切换不补播、自定义时长与手动重置")
    }
}
