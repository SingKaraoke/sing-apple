import SwiftUI

/// A colourful 3D light show behind a win: drifting colour glows, a spinning floor of rays seen in perspective,
/// tilted rings of light and rising sparks of every colour. Full screen; never pink or blue.
public struct QuizCelebration: View {
    var start: Date
    var clockOffset: TimeInterval
    var colors: [Color]
    var scale: CGFloat
    var intensity: Double

    /// Warm stage colours plus greens and violet, so a win looks like a party, not a single tint.
    public static let festive = ["#FFC145", "#FF7A2E", "#9BE564", "#B28DFF", "#FFE45C", "#4FD08A", "#F2A541", "#E8FF6B"].map(Color.init(hex:))

    public init(start: Date, clockOffset: TimeInterval = 0, colors: [Color] = [], scale: CGFloat = 1, intensity: Double = 1) {
        self.start = start
        self.clockOffset = clockOffset
        self.colors = colors
        self.scale = scale
        self.intensity = intensity
    }

    public var body: some View {
        TimelineView(.animation) { tl in
            let t = max(0, tl.date.addingTimeInterval(clockOffset).timeIntervalSince(start))
            let all = colors + Self.festive
            let a = ScoreShow.easeOut(t / 0.8) * intensity
            // Laid over a clear screen-sized view: the floor of rays is larger than the TV and would push the scores off it.
            Color.clear
                .overlay {
                    ZStack {
                        glows(t, all).opacity(a)
                        rays(t, all).opacity(0.55 * a)
                        rings(t, all).opacity(a)
                    }
                }
                .overlay { sparks(t, all).opacity(a) }
                .clipped()
                .drawingGroup()
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private func glows(_ t: Double, _ c: [Color]) -> some View {
        ZStack {
            ForEach(0..<6, id: \.self) { i in
                let r = 560 * scale
                Circle()
                    .fill(RadialGradient(colors: [c[i % c.count].opacity(0.6), .clear], center: .center, startRadius: 0, endRadius: r))
                    .frame(width: r * 2, height: r * 2)
                    .offset(x: cos(t * 0.31 + Double(i) * 1.1) * 640 * scale, y: sin(t * 0.23 + Double(i) * 2.3) * 320 * scale)
                    .blendMode(.plusLighter)
            }
        }
    }

    /// Light rays turning on a floor tilted away from the viewer.
    private func rays(_ t: Double, _ c: [Color]) -> some View {
        var stops: [Gradient.Stop] = []
        let n = 18
        for i in 0..<n {
            let p = Double(i) / Double(n)
            stops.append(.init(color: .clear, location: p))
            stops.append(.init(color: c[i % c.count].opacity(0.9), location: p + 0.5 / Double(n)))
            stops.append(.init(color: .clear, location: p + 1 / Double(n) - 0.0001))
        }
        return Circle()
            .fill(AngularGradient(stops: stops, center: .center))
            .frame(width: 2600 * scale, height: 2600 * scale)
            .rotationEffect(.degrees(t * 14))
            .rotation3DEffect(.degrees(62), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .offset(y: 260 * scale)
            .blur(radius: 6 * scale)
            .mask(RadialGradient(colors: [.white, .white.opacity(0.4), .clear], center: .center, startRadius: 0, endRadius: 1300 * scale))
            .blendMode(.plusLighter)
    }

    /// Rings of light, each on its own tilt, popping in and slowly turning.
    private func rings(_ t: Double, _ c: [Color]) -> some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                ring(i, t, c)
            }
        }
        .offset(y: 60 * scale)
    }

    private func ring(_ i: Int, _ t: Double, _ c: [Color]) -> some View {
        let k = Double(i)
        let pop: Double = ScoreShow.pop(t, at: 0.15 + k * 0.18)
        let line: CGFloat = CGFloat(14 - k * 2) * scale
        let side: CGFloat = CGFloat(700 + k * 260) * scale
        let direction: Double = i.isMultiple(of: 2) ? 1 : -1
        let turn: Double = t * (30 + k * 12) * direction
        let tilt: Double = 68 + sin(t * 0.7 + k) * 8
        let lean: CGFloat = CGFloat(i % 2) * 0.35
        let colors: [Color] = Array(c.prefix(6)) + [c[0]]
        return Circle()
            .strokeBorder(AngularGradient(colors: colors, center: .center), lineWidth: line)
            .frame(width: side, height: side)
            .rotationEffect(.degrees(turn))
            .rotation3DEffect(.degrees(tilt), axis: (x: 1, y: lean, z: 0), perspective: 0.6)
            .scaleEffect(max(0.01, pop))
            .shadow(color: c[i % c.count].opacity(0.8), radius: 24 * scale)
            .blendMode(.plusLighter)
            .opacity(0.8 - k * 0.12)
    }

    /// Sparks rising in depth: farther ones smaller and slower, so the screen feels deep.
    private func sparks(_ t: Double, _ c: [Color]) -> some View {
        Canvas { ctx, size in
            for i in 0..<70 {
                let seed = Double(i) * 12.9898
                let rx = (sin(seed) * 43758.5453).truncatingRemainder(dividingBy: 1)
                let rz = (sin(seed * 1.7) * 24634.6345).truncatingRemainder(dividingBy: 1)
                let depth = 0.35 + abs(rz) * 0.65
                let speed = 90 * depth * scale
                let y = size.height + 40 - (t * speed + abs(rx) * size.height * 1.3).truncatingRemainder(dividingBy: size.height + 80)
                let x = size.width * (0.5 + rx * 0.55) + sin(t * 1.3 + seed) * 30 * scale * depth
                let r = (3 + 9 * depth) * scale
                let twinkle = 0.55 + 0.45 * sin(t * 6 + seed)
                let soft = r + (1 - depth) * 4 * scale, col = c[i % c.count]
                ctx.opacity = twinkle * depth
                ctx.fill(Path(ellipseIn: CGRect(x: x - soft, y: y - soft, width: soft * 2, height: soft * 2)),
                         with: .radialGradient(Gradient(stops: [.init(color: col, location: 0), .init(color: col, location: max(0, 2 * r / soft - 1)), .init(color: col.opacity(0), location: 1)]),
                                               center: CGPoint(x: x, y: y), startRadius: 0, endRadius: soft))
            }
        }
        .blendMode(.plusLighter)
    }
}

public extension View {
    /// A headline that flips in towards the viewer in 3D, then floats gently.
    func quizFlipIn(_ age: Double, at: Double = 0.1, scale: CGFloat) -> some View {
        let p = ScoreShow.pop(age, at: at)
        return self
            .rotation3DEffect(.degrees((1 - p) * 75 + sin(age * 1.4) * 4), axis: (x: 1, y: 0.2, z: 0), perspective: 0.55)
            .scaleEffect(0.6 + 0.4 * p)
            .offset(y: sin(age * 1.1) * 6 * scale)
    }
}
