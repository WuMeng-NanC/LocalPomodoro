import SwiftUI

func studyDuration(_ seconds: Int) -> String {
    if seconds == 0 { return "0 分钟" }
    if seconds < 60 { return "不足 1 分钟" }
    let m = seconds / 60
    if m < 60 { return "\(m) 分钟" }
    return m % 60 == 0 ? "\(m/60) 小时" : "\(m/60) 小时 \(m%60) 分"
}

private struct Landscape: View {
    let dark: Bool

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sun = CGPoint(x: w * 0.796, y: h * 0.44)
            let gold = Color(red: 1, green: 0.75, blue: 0.37)
            let light = Color(red: 1, green: 0.92, blue: 0.66)
            for r: CGFloat in [59, 43, 26] {
                let disk = Path(ellipseIn: CGRect(x: sun.x-r, y: sun.y-r, width: 2*r, height: 2*r))
                if r == 26 {
                    context.fill(disk, with: .linearGradient(Gradient(colors: [light, gold]),
                        startPoint: CGPoint(x: sun.x, y: sun.y-r), endPoint: CGPoint(x: sun.x, y: sun.y+r)))
                } else {
                    context.fill(disk, with: .color(gold.opacity(0.13)))
                }
            }
            // Three overlapping silhouettes. Only the right side carries ink.
            let hills: [[CGPoint]] = [
                [.init(x: 0.33, y: 1), .init(x: 0.55, y: 0.69), .init(x: 0.61, y: 0.63),
                 .init(x: 0.69, y: 0.39), .init(x: 0.81, y: 0.68), .init(x: 0.93, y: 0.33), .init(x: 1, y: 0.44)],
                [.init(x: 0.4, y: 1), .init(x: 0.61, y: 0.7), .init(x: 0.71, y: 0.8),
                 .init(x: 0.82, y: 0.53), .init(x: 0.89, y: 0.61), .init(x: 1, y: 0.35)],
                [.init(x: 0.47, y: 1), .init(x: 0.63, y: 0.89), .init(x: 0.72, y: 0.67),
                 .init(x: 0.82, y: 0.84), .init(x: 0.93, y: 0.66), .init(x: 1, y: 0.72)]
            ]
            let inks = dark
                ? [Color(red: 0.67, green: 0.36, blue: 0.26), Color(red: 0.49, green: 0.26, blue: 0.23), Color(red: 0.33, green: 0.2, blue: 0.19)]
                : [Color(red: 1, green: 0.76, blue: 0.54), Color(red: 0.96, green: 0.6, blue: 0.38), Color(red: 0.86, green: 0.41, blue: 0.24)]
            for (i, line) in hills.enumerated() {
                var path = Path()
                path.move(to: CGPoint(x: line[0].x*w, y: h))
                for (a, b) in zip(line, line.dropFirst()) {
                    let dx = (b.x-a.x)*w*0.39
                    path.addCurve(to: CGPoint(x: b.x*w, y: b.y*h),
                                  control1: CGPoint(x: a.x*w+dx, y: a.y*h),
                                  control2: CGPoint(x: b.x*w-dx, y: b.y*h))
                }
                path.addLine(to: CGPoint(x: w, y: h))
                path.closeSubpath()
                context.fill(path, with: .linearGradient(Gradient(colors: [inks[i].opacity(0), inks[i]]),
                    startPoint: CGPoint(x: w*0.42, y: 0), endPoint: CGPoint(x: w*0.83, y: 0)))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct StudyHeader: View {
    let data: StudyStatistics
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let colors = dark
            ? [Color(red: 0.23, green: 0.17, blue: 0.15), Color(red: 0.46, green: 0.26, blue: 0.18)]
            : [Color(red: 1, green: 0.95, blue: 0.9), Color(red: 1, green: 0.85, blue: 0.71)]
        VStack(alignment: .leading, spacing: 8) {
            Text("累计专注学习").font(.system(size: 13, weight: .semibold))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(data.total / 3600))
                Text("小时").font(.system(size: 15, weight: .medium)).padding(.trailing, 4)
                Text(String(format: "%02d", data.total / 60 % 60))
                Text("分钟").font(.system(size: 15, weight: .medium))
            }
            .font(.system(size: 36, weight: .bold, design: .rounded))
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(studyDuration(data.total))
            .accessibilityAddTraits(.isStaticText)
            HStack(spacing: 16) {
                Label("\(data.completed) 个番茄", systemImage: "timer")
                Label("\(data.days.count) 个学习日", systemImage: "calendar")
            }
            .font(.system(size: 12, weight: .medium))
        }
        .foregroundColor(dark ? Color(red: 1, green: 0.88, blue: 0.76) : Color(red: 0.49, green: 0.21, blue: 0.13))
        .padding(.horizontal, 20).padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Landscape(dark: dark).background(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct MetricColumn: View {
    let first: String
    let upper: String
    let second: String
    let lower: String

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
        .accessibilityElement(children: .combine)
    }
    var body: some View {
        VStack(spacing: 12) {
            metric(first, upper)
            metric(second, lower)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct Milestone: View {
    let data: StudyStatistics
    let tint: Color

    var body: some View {
        let fraction = Double(data.total) / Double(data.goal * 3600)
        let remainingMinutes = (data.goal * 3600 - data.total + 59) / 60
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "flag.fill").foregroundColor(tint).accessibilityHidden(true)
                Text("下一个里程碑").font(.headline)
                Text("\(data.goal) 小时").fontWeight(.semibold)
                Spacer()
                if let reached = data.reachedToday {
                    Label("今天达成 \(reached) 小时", systemImage: "checkmark.seal.fill")
                        .foregroundColor(.green).font(.callout)
                }
                Text(String(format: "%.1f%%", min(99.9, fraction * 100)))
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                Capsule().fill(Color.primary.opacity(0.08))
                    .overlay(alignment: .leading) {
                        Capsule().fill(tint).frame(width: geo.size.width * fraction)
                    }
            }
            .frame(height: 7)
            Text("还差 " + studyDuration(remainingMinutes * 60))
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct StudyDashboard: View {
    let data: StudyStatistics
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = scheme == .dark ? Color(red: 1, green: 0.62, blue: 0.39) : Color(red: 0.89, green: 0.35, blue: 0.17)
        VStack(spacing: 16) {
            StudyHeader(data: data)
            HStack(spacing: 0) {
                MetricColumn(first: "今日学习", upper: studyDuration(data.todaySeconds),
                             second: "连续学习", lower: "\(data.streak) 天")
                    .help("今天还没开始时，连续天数保留至昨天。")
                Divider()
                MetricColumn(first: "本周学习", upper: studyDuration(data.week),
                             second: "最长连续", lower: "\(data.longest) 天")
                    .help("本周从周一开始计算。")
                Divider()
                MetricColumn(first: "本月学习", upper: studyDuration(data.month),
                             second: "日均学习", lower: studyDuration(data.average))
                    .help("日均学习按有学习记录的天数计算。")
            }
            .padding(.vertical, 2)
            Divider()
            StudyTrend(data: data, tint: accent)
            Divider()
            StudyHeatmap(data: data)
            Divider()
            Milestone(data: data, tint: accent)
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .accessibilityElement(children: .contain)
    }
}

struct StatisticsView: View {
    @ObservedObject var model: StatisticsModel
    var retry: () -> Void = {}

    var body: some View {
        if let data = model.summary {
            ScrollView {
                StudyDashboard(data: data)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        } else if let problem = model.problem {
            VStack(spacing: 12) {
                Label(problem, systemImage: "exclamationmark.triangle")
                Button("重试", action: retry)
            }.padding()
        }
    }
}
