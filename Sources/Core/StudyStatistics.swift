import Foundation

// Local dates are already fixed when a session starts. Map their Gregorian
// components to UTC midnights for arithmetic, so a DST change cannot skip a day.
// Ordinal zero is Monday, 2001-01-01.
enum StudyDay {
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }()

    static func number(_ key: String) -> Int? {
        let components = key.split(separator: "-", omittingEmptySubsequences: false)
        guard components.count == 3 else { return nil }
        let fields = components.compactMap { Int($0) }
        guard fields.count == 3, (1...9999).contains(fields[0]), (1...12).contains(fields[1]),
              (1...31).contains(fields[2]) else { return nil }
        let n = number(fields[0], fields[1], fields[2])
        guard parts(n) == (fields[0], fields[1], fields[2]) else { return nil }
        return n
    }

    static func number(_ year: Int, _ month: Int = 1, _ day: Int = 1) -> Int {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day))!
        return Int(date.timeIntervalSinceReferenceDate / 86400)
    }

    static func parts(_ n: Int) -> (year: Int, month: Int, day: Int) {
        let c = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSinceReferenceDate: Double(n) * 86400))
        return (c.year!, c.month!, c.day!)
    }

    static func weekday(_ n: Int) -> Int { (n % 7 + 7) % 7 }
}

struct StudyStatistics {
    let today: Int
    let year: Int
    let seconds: [Int: Int]
    let days: [Int]
    let completed: Int
    let total: Int
    let week: Int
    let month: Int
    let streak: Int
    let longest: Int

    var todaySeconds: Int { seconds[today, default: 0] }
    var average: Int { days.isEmpty ? 0 : total / days.count }
    var firstYear: Int { min(year, StudyDay.parts(days.first ?? today).year) }
    var lastYear: Int { max(year, StudyDay.parts(days.last ?? today).year) }

    init(days summaries: [String: PomoSummary], now: Date = Date(), zone: TimeZone = .current) {
        let today = StudyDay.number(pomoDay(now, zone: zone))!
        self.today = today
        let date = StudyDay.parts(today)
        year = date.year
        let monday = today - StudyDay.weekday(today)
        let firstOfMonth = today - date.day + 1
        var seconds = [Int: Int]()
        var total = 0, week = 0, month = 0, completed = 0
        for (key, summary) in summaries where summary.totalSeconds > 0 {
            guard let day = StudyDay.number(key) else { continue }
            let duration = summary.totalSeconds
            seconds[day] = duration
            total += duration
            completed += summary.completed
            if (monday...today).contains(day) { week += duration }
            if (firstOfMonth...today).contains(day) { month += duration }
        }
        self.seconds = seconds
        self.total = total
        self.week = week
        self.month = month
        self.completed = completed
        let days = seconds.keys.sorted()
        self.days = days
        var previous: Int?, run = 0, best = 0, active = 0
        for day in days {
            run = previous == day - 1 ? run + 1 : 1
            best = max(best, run)
            if day == today || day == today - 1 { active = run }
            previous = day
        }
        streak = active
        longest = best
    }

    // Use only the days with changes and the ends of flat stretches.
    var cumulative: [(day: Int, seconds: Int)] {
        guard let first = days.first else { return [(today - 1, 0), (today, 0)] }
        var points = [(first - 1, 0)]
        var running = 0
        for day in days {
            if day - 1 > points.last!.0 { points.append((day - 1, running)) }
            running += seconds[day]!
            points.append((day, running))
        }
        if today > points.last!.0 { points.append((today, running)) }
        return points
    }

    static func nextGoal(hours: Int) -> Int {
        for goal in [1, 10, 25, 50, 100, 150, 200, 300, 500, 1000] where hours < goal { return goal }
        return (hours / 500 + 1) * 500
    }

    var goal: Int { Self.nextGoal(hours: total / 3600) }
    var reachedToday: Int? {
        let first = Self.nextGoal(hours: (total - todaySeconds) / 3600)
        guard first < goal else { return nil }
        var latest = first
        while Self.nextGoal(hours: latest) < goal { latest = Self.nextGoal(hours: latest) }
        return latest
    }
}
