import SwiftUI

/// Transparent 2× sprites, decoded only if this style is visible.
private struct GuardArtwork {
    static let shared = GuardArtwork()
    let ready, happy, tomato, cherry, sparkle: Image
    let jumpers: [Image]

    init?() {
        guard let url = Bundle.main.url(forResource: "TomatoGuard", withExtension: "svg"),
              let image = NSImage(contentsOf: url),
              let sheet = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        func crop(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Image? {
            let scale = CGFloat(sheet.width) / 520
            let rect = CGRect(x: x, y: y, width: w, height: h)
            guard let part = sheet.cropping(to: rect.applying(.init(scaleX: scale, y: scale))) else { return nil }
            return Image(decorative: part, scale: scale)
        }
        guard let ready = crop(0, 1, 110, 99), let happy = crop(112, 1, 110, 99),
              let tomato = crop(226, 78, 48, 42), let cherry = crop(279, 82, 32, 32),
              let sparkle = crop(314, 88, 16, 20) else { return nil }
        self.ready = ready
        self.happy = happy
        self.tomato = tomato
        self.cherry = cherry
        self.sparkle = sparkle
        jumpers = (0..<4).compactMap { crop(227 + 64 * $0, 0, 64, 75) }
        guard jumpers.count == 4 else { return nil }
    }
}

/// All coordinates are in the illustration's viewBox. Time is relative to a
/// single completion, so reopening a panel cannot restart an old shot.
private struct GuardFrame {
    static let positions: [Double] = [176, 273, 368, 462]
    let art: GuardArtwork
    let count: Int
    let time: Double
    private var target: Int { count - 1 }
    static func impactTime(_ count: Int) -> Double { 0.795 + Double(count - 1) * 0.090 }
    static func duration(_ count: Int) -> Duration {
        .seconds(impactTime(count) + (count == 4 ? 1.002 : 0.930))
    }
    private var impact: Double { Self.impactTime(count) }
    private var sinceImpact: Double { time - impact }
    private var celebrating: Bool { count == 4 && sinceImpact > 0.330 }

    private func unit(_ x: Double) -> Double { min(1, max(0, x)) }
    private func ease(_ x: Double) -> Double { 1 - pow(1 - unit(x), 3) }
    private func hop(_ x: Double) -> Double { sin(.pi * unit(x)) }

    func draw(_ context: inout GraphicsContext, size: CGSize) {
        context.scaleBy(x: size.width / 520, y: size.height / 120)
        context.translateBy(x: 0, y: -8)
        drawGuard(context)
        for (i, x) in Self.positions.enumerated() {
            var local = context
            local.translateBy(x: x, y: 116)
            if i >= count || (i == target && sinceImpact < 0.355) {
                drawJumper(local, index: i)
            }
            if i < target || (i == target && sinceImpact > 0.18) {
                drawTomato(local, index: i)
            }
        }
        guard Self.positions.indices.contains(target) else { return }
        if time >= 0.315 && sinceImpact < 0 {
            let q = unit((time - 0.315) / (impact - 0.315))
            var flying = context
            flying.translateBy(x: 94 + (Self.positions[target] - 98) * q,
                               y: 63 + 16 * q - (13 + Double(target) * 4) * hop(q))
            flying.rotate(by: .degrees(q * 38 - 15))
            let trail = Path { path in
                path.move(to: CGPoint(x: -7, y: -3))
                path.addLine(to: CGPoint(x: -34, y: 0))
                path.addLine(to: CGPoint(x: -7, y: 3))
            }
            flying.fill(trail, with: .color(Color(red: 1, green: 0.725, blue: 0.259).opacity(0.88)))
            flying.draw(art.cherry, at: .zero)
        } else if sinceImpact >= 0 && sinceImpact < 0.27 {
            let bounce = sinceImpact / 0.27
            let scale = 1 - unit((bounce - 0.69) / 0.31)
            var cherry = context
            cherry.translateBy(x: Self.positions[target], y: 79 + 22 * bounce - 18 * hop(bounce))
            cherry.rotate(by: .degrees(360 * bounce))
            cherry.scaleBy(x: scale, y: scale)
            cherry.draw(art.cherry, at: .zero)
        }
        if sinceImpact >= 0 && sinceImpact < 0.6 { burst(context) }
    }

    private func drawGuard(_ context: GraphicsContext) {
        var guardPose = context
        let pull = unit(time / 0.24) * (1 - ease((time - 0.24) / 0.075))
        let recoil = hop((time - 0.275) / 0.26)
        let cheer = celebrating ? hop((sinceImpact - 0.33) / 0.48) : 0
        guardPose.translateBy(x: 53 - 2 * pull - 5 * recoil, y: 116 - 15 * cheer)
        guardPose.rotate(by: .degrees(-6 * pull + 6 * recoil - 5 * cheer))
        guardPose.draw(celebrating ? art.happy : art.ready, at: CGPoint(x: -52, y: -95), anchor: .topLeading)
        let pouch = CGPoint(x: 41 - 23 * pull, y: -53)
        let band = Path { p in
            p.move(to: CGPoint(x: 31, y: -55))
            p.addLine(to: pouch)
            p.addLine(to: CGPoint(x: 51, y: -55))
        }
        guardPose.stroke(band, with: .color(Color(red: 0.40, green: 0.25, blue: 0.29)),
                         style: .init(lineWidth: 3, lineCap: .round))
        if time < 0.315 || (count < 4 && sinceImpact > 0.37) {
            let scale = time < 0.315 ? 1 : ease((sinceImpact - 0.37) / 0.18)
            guardPose.translateBy(x: pouch.x, y: pouch.y)
            guardPose.scaleBy(x: scale, y: scale)
            guardPose.draw(art.cherry, at: .zero)
        }
    }

    private func drawJumper(_ context: GraphicsContext, index: Int) {
        var jumper = context
        if index == target {
            let knock = unit(sinceImpact / 0.355)
            let lift = 6 * hop((time - 0.085) / 0.5) + 26 * hop(knock)
            jumper.translateBy(x: 17 * knock, y: -lift)
            jumper.rotate(by: .degrees(68 * knock))
            jumper.scaleBy(x: 1 - knock * knock, y: 1 - knock * knock)
        }
        jumper.draw(art.jumpers[index], at: CGPoint(x: -37, y: -72), anchor: .topLeading)
    }

    private func drawTomato(_ context: GraphicsContext, index: Int) {
        var fruit = context
        if index == target {
            let t = unit((sinceImpact - 0.18) / 0.39) - 1
            let scale = 1 + 2.6 * t * t * t + 1.6 * t * t
            fruit.scaleBy(x: scale, y: scale)
        }
        let wave = sinceImpact - 0.37 - Double(index) * 0.055
        if celebrating && wave > 0 && (index < target || sinceImpact >= 0.57) {
            fruit.translateBy(x: 0, y: -9 * hop(wave / 0.37))
        }
        fruit.draw(art.tomato, at: CGPoint(x: -24, y: -38), anchor: .topLeading)
        if celebrating && wave > 0.005 {
            context.draw(art.sparkle, at: CGPoint(x: 23, y: -38))
            context.draw(art.sparkle, in: CGRect(x: -29, y: -34, width: 10, height: 13))
        }
    }

    private func burst(_ context: GraphicsContext) {
        let t = sinceImpact / 0.6
        let colors: [Color] = [.white, .green, .yellow, .orange]
        for i in 0..<14 {
            let angle = Double(i) * 2 * Double.pi / 14
            let radius = (i.isMultiple(of: 2) ? 40.0 : 56.0) * ease(t)
            var piece = context
            piece.translateBy(x: Self.positions[target] + cos(angle) * radius,
                              y: 75 + sin(angle) * radius * 0.78 + 9 * t * t)
            piece.rotate(by: .degrees(Double(i * 25) + 130 * t))
            piece.scaleBy(x: 1 - t * t, y: 1 - t * t)
            if i.isMultiple(of: 3) {
                piece.draw(art.sparkle, at: .zero)
            } else {
                piece.fill(Path(ellipseIn: CGRect(x: -3, y: -3, width: 11, height: 6)), with: .color(colors[i % 4]))
            }
        }
    }
}

struct TomatoGuardScene: View {
    let count: Int
    let shotStart: ContinuousClock.Instant?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var frameTime = ContinuousClock.now

    var body: some View {
        let start = reduceMotion ? nil : shotStart
        let duration = start?.duration(to: frameTime).components
        let time = duration.map { max(0, Double($0.seconds) + Double($0.attoseconds) / 1e18) } ?? 3
        if let art = GuardArtwork.shared {
            Canvas(opaque: false) { context, size in
                GuardFrame(art: art, count: count, time: time).draw(&context, size: size)
            }
            .allowsHitTesting(false)
            .task(id: start) {
                guard let start else { return }
                // No repeating timer for idle, paused or completed scenes.
                let end = start.advanced(by: GuardFrame.duration(count))
                while !Task.isCancelled {
                    frameTime = .now
                    if frameTime >= end { break }
                    do { try await Task.sleep(for: .milliseconds(33)) } catch { break }
                }
            }
        } else {
            Text(String(repeating: "● ", count: count) + String(repeating: "○ ", count: 4 - count))
        }
    }
}

/// The settings rehearsal has its own state and never sends timer actions.
struct GroupProgressPreview: View {
    let style: FocusProgressStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @ViewState private var playing: Bool
    @ViewState private var count = 0
    @ViewState private var shot: ContinuousClock.Instant?

    init(style: FocusProgressStyle) {
        self.style = style
        _playing = ViewState(initialValue: style == .native)
    }

    private var circles: some View {
        let ink = scheme == .dark ? Color.white : Color.primary
        return HStack(spacing: 26) {
            ForEach(1...4, id: \.self) { index in
                ZStack {
                    Circle().strokeBorder(ink.opacity(0.65), lineWidth: 1.7)
                    Circle().fill(ink)
                        .scaleEffect(index <= count ? 1 : 0)
                        .animation(reduceMotion || count == 0 ? nil : .easeOut(duration: 0.23), value: count)
                }
                .frame(width: 21, height: 21)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 6) {
            Button {
                if !playing { count = 0 }
                playing.toggle()
            } label: {
                Label(playing ? "停止演示" : "演示整组", systemImage: playing ? "stop.fill" : "play.fill")
            }
            .help("仅预览动画，不影响计时和统计")
            .accessibilityLabel(playing ? "停止演示" : "演示整组")
            Text("预览 \(count)/4").font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    var body: some View {
        HStack(spacing: 16) {
            Group {
                switch style {
                case .native: circles
                case .tomatoGuard: TomatoGuardScene(count: count, shotStart: shot)
                }
            }
            .aspectRatio(520.0 / 120.0, contentMode: .fit)
            .accessibilityHidden(true)
            controls
        }
        .task(id: playing) {
            guard playing else { return }
            for i in 1...4 {
                guard !Task.isCancelled else { return }
                switch style {
                case .native:
                    do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                    count = i
                case .tomatoGuard:
                    count = i
                    shot = .now
                    do { try await Task.sleep(for: GuardFrame.duration(i)) } catch { return }
                }
            }
            playing = false
        }
        .onChange(of: playing) { active in
            if !active { shot = nil }
        }
    }
}
