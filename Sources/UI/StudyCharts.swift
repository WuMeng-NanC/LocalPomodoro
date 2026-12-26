import SwiftUI

private func shortDate(_ day: Int, year: Bool = false) -> String {
    let c = StudyDay.parts(day)
    return (year ? "\(c.year)/" : "") + "\(c.month)/\(c.day)"
}

private func label(_ string: String) -> Text {
    Text(verbatim: string).font(.system(size: 11)).foregroundColor(.secondary)
}

private enum Period: String, CaseIterable {
    case week = "近 7 天"
    case month = "近 30 天"
    case all = "全部"
}

private struct TrendPlot {
    let points: [(day: Int, seconds: Int)]
    let cumulative: Bool
    let start: Int
    let end: Int
    let peak: Int
    let maximum: Int
    private let margin: CGFloat = 52

    init(_ data: StudyStatistics, period: Period) {
        cumulative = period == .all
        if cumulative {
            points = data.cumulative
        } else {
            let first = data.today - (period == .week ? 6 : 29)
            points = (first...data.today).map { ($0, data.seconds[$0, default: 0]) }
        }
        start = points.first!.day
        end = points.last!.day
        let peak = points.map(\.seconds).max() ?? 0
        self.peak = peak
        let steps = [5, 10, 15, 20, 30, 60, 120, 180, 240, 360, 600, 1200, 1800, 3000, 6000, 12000]
        let step = steps.first { $0 * 180 >= peak } ?? ((peak + 179999) / 180000) * 1000
        maximum = peak == 0 ? 3600 : 180 * step
    }

    func day(at x: CGFloat, width: CGFloat) -> Int? {
        guard x >= margin, x <= width - 8 else { return nil }
        let fraction = (x - margin) / max(1, width - margin - 8)
        let delta = cumulative ? Int((fraction * CGFloat(end-start)).rounded()) : Int(fraction * CGFloat(points.count))
        return min(end, start + delta)
    }

    func value(on day: Int) -> Int {
        if !cumulative { return points[day - start].seconds }
        return points.last(where: { $0.day <= day })?.seconds ?? 0
    }

    func draw(_ c: inout GraphicsContext, size: CGSize, tint: Color, selected: Int?) {
        let width = max(1, size.width - margin - 8)
        let bottom = size.height - 23
        let h = bottom - 8
        let step = width / CGFloat(points.count)
        func x(_ day: Int) -> CGFloat {
            let delta = CGFloat(day - start)
            return margin + (cumulative ? width * delta / CGFloat(end - start) : step * (delta + 0.5))
        }
        func y(_ seconds: Int) -> CGFloat { bottom - h * CGFloat(seconds) / CGFloat(maximum) }

        for i in 0...3 {
            let value = maximum * i / 3
            let y0 = y(value)
            var grid = Path()
            grid.move(to: CGPoint(x: margin, y: y0))
            grid.addLine(to: CGPoint(x: margin + width, y: y0))
            c.stroke(grid, with: .color(.secondary.opacity(0.22)), style: StrokeStyle(lineWidth: 0.7, dash: i == 0 ? [] : [3, 3]))
            let tick = value == 0 ? "0" : (maximum >= 10800 ? "\(value / 3600)时" : "\(value / 60)分")
            c.draw(label(tick), at: CGPoint(x: margin - 10, y: y0), anchor: .trailing)
        }
        let fullDate = end - start > 365
        let n = min(fullDate ? 4 : 6, end-start)
        for i in 0...n {
            let d = start + Int((Double(end - start) * Double(i) / Double(n)).rounded())
            let text = (!cumulative && i == n) ? "今天" : shortDate(d, year: fullDate)
            let anchor: UnitPoint = cumulative && i == 0 ? .leading : (i == n && (cumulative || points.count > 7) ? .trailing : .center)
            c.draw(label(text), at: CGPoint(x: x(d), y: bottom + 15), anchor: anchor)
        }
        if cumulative {
            var line = Path()
            line.addLines(points.map { CGPoint(x: x($0.day), y: y($0.seconds)) })
            var area = line
            area.addLine(to: CGPoint(x: x(end), y: bottom))
            area.addLine(to: CGPoint(x: x(start), y: bottom))
            area.closeSubpath()
            c.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.23), tint.opacity(0.02)]),
                                              startPoint: .zero, endPoint: CGPoint(x: 0, y: bottom)))
            c.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
            let d = selected ?? end
            let p = CGPoint(x: x(d), y: y(value(on: d)))
            if selected != nil {
                var guide = Path()
                guide.move(to: p)
                guide.addLine(to: CGPoint(x: p.x, y: bottom))
                c.stroke(guide, with: .color(tint.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            c.fill(Path(ellipseIn: CGRect(x: p.x-4, y: p.y-4, width: 8, height: 8)), with: .color(tint))
        } else {
            let w = min(32, step * 0.64)
            for (d, seconds) in points where seconds > 0 {
                let barHeight = max(2, bottom - y(seconds))
                let rect = CGRect(x: x(d) - w/2, y: bottom - barHeight, width: w, height: barHeight)
                let ink = tint.opacity(selected == nil || selected == d ? 1 : 0.52)
                c.fill(Path(roundedRect: rect, cornerRadius: min(5, barHeight/2)),
                       with: .linearGradient(Gradient(colors: [ink, ink.opacity(0.66)]),
                           startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: bottom)))
            }
        }
        if peak == 0 {
            c.draw(label("这段时间还没有学习记录"), at: CGPoint(x: margin + width/2, y: 8 + h/2))
        }
    }
}

struct StudyTrend: View {
    let data: StudyStatistics
    let tint: Color
    @ViewState private var period: Period = .week
    @ViewState private var hover: Int?

    var body: some View {
        let plot = TrendPlot(data, period: period)
        let day = hover.flatMap { (plot.start...plot.end).contains($0) ? $0 : nil }
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(period == .all ? "累计学习趋势" : "学习趋势").font(.headline)
                if let day {
                    Text(shortDate(day, year: period == .all) + " · " + studyDuration(plot.value(on: day)))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                Picker("时间范围", selection: $period) {
                    ForEach(Period.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 205)
                .onChange(of: period) { _ in hover = nil }
            }
            GeometryReader { geo in
                Canvas { context, size in plot.draw(&context, size: size, tint: tint, selected: day) }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase { hover = plot.day(at: point.x, width: geo.size.width) }
                        else { hover = nil }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel(period == .all ? "累计学习" : period.rawValue + "单日最高")
                    .accessibilityValue(studyDuration(plot.peak))
            }
            .frame(height: 124)
        }
    }
}

private struct YearGrid {
    let year: Int
    let start: Int
    let end: Int
    let monday: Int
    let columns: Int
    let pitch: CGFloat
    let side: CGFloat
    let margin: CGFloat
    let top: CGFloat = 18
    var height: CGFloat { top + pitch * 7 }

    init(year: Int, width: CGFloat) {
        self.year = year
        start = StudyDay.number(year)
        end = StudyDay.number(year + 1) - 1
        monday = start - StudyDay.weekday(start)
        columns = (end - monday)/7 + 1
        pitch = max(3, min(12.4, (width - 29) / CGFloat(columns)))
        side = pitch - 2
        margin = 29 + max(0, (width - 29 - pitch * CGFloat(columns))/2)
    }

    func rect(_ day: Int) -> CGRect {
        let x = margin + CGFloat((day-monday) / 7) * pitch
        let y = top + CGFloat((day-monday) % 7) * pitch
        return CGRect(x: x, y: y, width: side, height: side)
    }

    func day(at point: CGPoint) -> Int? {
        guard point.x >= margin, point.y >= top, point.y < height else { return nil }
        let col = Int((point.x - margin)/pitch)
        let row = Int((point.y - top)/pitch)
        let day = monday + col*7 + row
        return (start...end).contains(day) ? day : nil
    }

    func draw(_ c: inout GraphicsContext, data: StudyStatistics, inks: [Color], hover: Int?) {
        for month in 1...12 {
            c.draw(label("\(month)月"), at: CGPoint(x: rect(StudyDay.number(year, month)).minX, y: 7), anchor: .leading)
        }
        for (row, title) in [(0,"周一"), (2,"周三"), (4,"周五"), (6,"周日")] {
            c.draw(label(title), at: CGPoint(x: margin-7, y: rect(monday+row).midY), anchor: .trailing)
        }
        var paths = Array(repeating: Path(), count: 6)
        for day in start...end {
            let duration = data.seconds[day, default: 0]
            let bin: Int
            switch duration {
            case 0: bin = day > data.today ? 5 : 0
            case ..<3600: bin = 1
            case ..<10800: bin = 2
            case ..<18000: bin = 3
            default: bin = 4
            }
            paths[bin].addRoundedRect(in: rect(day), cornerSize: CGSize(width: 2, height: 2))
        }
        for i in 0...4 { c.fill(paths[i], with: .color(inks[i])) }
        c.fill(paths[5], with: .color(inks[0].opacity(0.42)))
        if let day = hover, (start...end).contains(day) {
            c.stroke(Path(roundedRect: rect(day), cornerRadius: 2), with: .color(.primary), lineWidth: 1.2)
        }
    }
}

struct StudyHeatmap: View {
    let data: StudyStatistics
    @ViewState private var selectedYear: Int?
    @ViewState private var hover: Int?
    @Environment(\.colorScheme) private var scheme

    private var inks: [Color] {
        let levels: [UInt32] = scheme == .dark ? [0x254C40, 0x31785C, 0x52B785, 0x94E6AD] : [0xBCE9CF, 0x75D09F, 0x37A872, 0x10754D]
        return [Color.primary.opacity(0.085)] + levels.map {
            Color(red: Double($0 >> 16)/255, green: Double(($0 >> 8)&255)/255, blue: Double($0&255)/255)
        }
    }

    var body: some View {
        let year = min(data.lastYear, max(data.firstYear, selectedYear ?? data.year))
        let palette = inks
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("学习足迹").font(.headline)
                if let day = hover {
                    Text(shortDate(day) + " · " + studyDuration(data.seconds[day, default: 0]))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    Text("少")
                    ForEach(0..<5, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2).fill(palette[index]).frame(width: 9, height: 9)
                    }
                    Text("多")
                }
                .font(.caption).foregroundStyle(.secondary)
                .help("灰色表示未学习。绿色从浅至深分别为不足 1 小时、1 至 3 小时、3 至 5 小时、5 小时及以上。")
                Divider().frame(height: 12)
                HStack(spacing: 4) {
                    Button { selectedYear = year - 1; hover = nil } label: { Image(systemName: "chevron.left").frame(width: 18, height: 20) }
                        .disabled(year <= data.firstYear).accessibilityLabel("上一年")
                    Text(String(year)).font(.system(.callout, weight: .semibold)).monospacedDigit()
                    Button { selectedYear = year + 1; hover = nil } label: { Image(systemName: "chevron.right").frame(width: 18, height: 20) }
                        .disabled(year >= data.lastYear).accessibilityLabel("下一年")
                }.buttonStyle(.borderless)
            }
            GeometryReader { geo in
                let grid = YearGrid(year: year, width: geo.size.width)
                Canvas { context, _ in grid.draw(&context, data: data, inks: palette, hover: hover) }
                    .frame(height: grid.height)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase { hover = grid.day(at: point) }
                        else { hover = nil }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel(String(year) + " 年学习足迹")
                    .accessibilityValue("\(data.days.filter { (grid.start...grid.end).contains($0) }.count) 个学习日")
            }
            .frame(height: 105)
        }
    }
}
