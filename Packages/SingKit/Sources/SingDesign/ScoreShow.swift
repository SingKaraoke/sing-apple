import SingCore
import SwiftUI

/// The end-of-song show shared by the TV and every tablet. Everything is a pure function of the time since
/// `PerformanceResult.endedAt` (on the Mac's clock) and of the entry id, so all screens play the same moment.
/// The Android app mirrors these numbers; see protocol/score-show.md.
public enum ScoreShow {
    public static let push1 = 0.726
    public static let push2 = 1.089
    public static let burst = 1.452
    public static let countStart = 1.55
    public static let countEnd = 3.6
    public static let stamp = 3.75
    public static let text = 4.1
    public static let details = 4.5
    public static let badges = 5.4
    public static let board = 5.8
    public static let share = 6.2

    public enum Tier: Int, Sendable { case gentle, bright, fireworks, legend }

    public static func tier(_ grade: String?) -> Tier {
        switch grade {
        case "S": .legend
        case "A": .fireworks
        case "B", nil: .bright
        default: .gentle
        }
    }

    public static func appear(_ t: Double, at start: Double, over: Double = 0.7) -> Double {
        max(0, min(1, (t - start) / over))
    }

    public static func easeOut(_ x: Double) -> Double { 1 - pow(1 - max(0, min(1, x)), 3) }

    /// A spring that overshoots once, for things that land.
    public static func pop(_ t: Double, at start: Double) -> Double {
        let x = t - start
        guard x > 0 else { return 0 }
        return 1 - exp(-6 * x) * cos(11 * x)
    }

    public static func countUp(_ total: Int, _ t: Double) -> Int {
        Int((Double(total) * easeOut((t - countStart) / (countEnd - countStart))).rounded())
    }

    /// Small shake on the burst and the grade stamp.
    public static func shake(_ t: Double, scale: CGFloat) -> CGSize {
        func kick(_ at: Double, _ amp: Double) -> Double { let x = t - at; return x > 0 ? amp * exp(-9 * x) : 0 }
        let a = kick(burst, 14) + kick(stamp, 9)
        return CGSize(width: sin(t * 63) * a * scale, height: cos(t * 51) * a * scale)
    }

    public static let gold = Color(hex: "#FFC145")

    /// The singers' colours, then the theme's, so the show always has a few to play with.
    public static func palette(_ result: PerformanceResult, theme: SingTheme) -> [Color] {
        var hexes = result.singers.map(\.colorHex) + (result.details ?? []).compactMap(\.colorHex)
        hexes = hexes.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        return hexes.map(Color.init(hex:)) + [theme.accent, theme.accentSoft, .white]
    }

    public static func color(hex: String?) -> Color? { hex.map(Color.init(hex:)) }
}

/// Same numbers on every platform: FNV-1a of the entry id, then a 32-bit integer hash.
struct ShowRandom {
    let seed: UInt32

    init(_ key: String) {
        var h: UInt32 = 2_166_136_261
        for b in key.utf8 { h ^= UInt32(b); h = h &* 16_777_619 }
        seed = h
    }

    func callAsFunction(_ i: Int, _ k: Int) -> Double {
        var x = seed &+ UInt32(truncatingIfNeeded: i) &* 0x9E37_79B9 &+ UInt32(truncatingIfNeeded: k) &* 0x85EB_CA6B
        x ^= x >> 16
        x = x &* 0x7FEB_352D
        x ^= x >> 15
        x = x &* 0x846C_A68B
        x ^= x >> 16
        return Double(x) / 4_294_967_296
    }
}

/// Light, particles and flying objects behind the score.
public struct ScoreShowEffects: View {
    var start: Date
    var clockOffset: TimeInterval
    var key: String
    var tier: ScoreShow.Tier
    var colors: [Color]
    var confetti: Bool
    var scale: CGFloat
    /// Where the score sits, as a fraction of the screen.
    var focus: UnitPoint

    public init(start: Date, clockOffset: TimeInterval = 0, key: String, tier: ScoreShow.Tier, colors: [Color], confetti: Bool = true, scale: CGFloat = 1, focus: UnitPoint = .center) {
        self.start = start
        self.clockOffset = clockOffset
        self.key = key
        self.tier = tier
        self.colors = colors.isEmpty ? [.white] : colors
        self.confetti = confetti
        self.scale = scale
        self.focus = focus
    }

    public var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.addingTimeInterval(clockOffset).timeIntervalSince(start)
            Canvas { ctx, size in
                ShowPainter(t: t, size: size, rnd: ShowRandom(key), tier: tier, colors: colors, confetti: confetti, s: scale,
                            c: CGPoint(x: size.width * focus.x, y: size.height * focus.y))
                    .paint(&ctx)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ShowPainter {
    var t: Double
    var size: CGSize
    var rnd: ShowRandom
    var tier: ScoreShow.Tier
    var colors: [Color]
    var confetti: Bool
    var s: CGFloat
    var c: CGPoint

    var diag: Double { Double(hypot(size.width, size.height)) }
    func color(_ i: Int) -> Color { colors[abs(i) % colors.count] }

    func paint(_ ctx: inout GraphicsContext) {
        vignette(&ctx)
        var glow = ctx
        glow.blendMode = .plusLighter
        beams(&glow)
        if t < ScoreShow.burst + 0.2 { converge(&glow); core(&glow) }
        rays(&glow)
        shockwaves(&glow, at: ScoreShow.burst, count: 3, color: .white)
        sparks(&glow, at: ScoreShow.burst, count: 150, id: 1, speed: 1500)
        if t >= ScoreShow.stamp {
            shockwaves(&glow, at: ScoreShow.stamp, count: 2, color: tier == .legend ? ScoreShow.gold : color(0))
            sparks(&glow, at: ScoreShow.stamp, count: tier.rawValue >= ScoreShow.Tier.fireworks.rawValue ? 90 : 50, id: 2, speed: 1000)
        }
        if tier.rawValue >= ScoreShow.Tier.fireworks.rawValue { fireworks(&glow) }
        if tier == .legend { goldRain(&glow) }
        if tier == .gentle { bubbles(&glow) }
        objects(&ctx)
        if confetti, tier != .gentle { confettiFall(&ctx) }
        flash(&ctx)
    }

    private func vignette(_ ctx: inout GraphicsContext) {
        let dim = min(1, t / 1.2) * (t < ScoreShow.burst ? 0.62 : 0.62 - 0.22 * min(1, (t - ScoreShow.burst) / 2))
        guard dim > 0 else { return }
        let rect = CGRect(origin: .zero, size: size)
        ctx.fill(Path(rect), with: .radialGradient(
            Gradient(colors: [.black.opacity(dim * 0.35), .black.opacity(dim)]),
            center: c, startRadius: 0, endRadius: diag * 0.6))
    }

    /// Four spotlights sweep in from the corners during the build, flashing on each push of the jingle.
    private func beams(_ ctx: inout GraphicsContext) {
        guard t > 0, t < ScoreShow.burst + 0.6 else { return }
        let fadeIn = min(1, t / 0.5)
        let fadeOut = t > ScoreShow.burst ? max(0, 1 - (t - ScoreShow.burst) / 0.6) : 1
        let pulse = 1 + 0.9 * kick(ScoreShow.push1) + 1.3 * kick(ScoreShow.push2)
        let origins = [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)]
        for (i, o) in origins.enumerated() {
            let sweep = (1 - ScoreShow.easeOut(t / ScoreShow.burst)) * (i % 2 == 0 ? 1 : -1) * 0.5
            let toward = atan2(Double(c.y - o.y), Double(c.x - o.x)) + sweep
            let len = diag
            let width = 0.09 + 0.02 * sin(t * 3 + Double(i))
            var p = Path()
            p.move(to: o)
            p.addLine(to: CGPoint(x: o.x + cos(toward - width) * len, y: o.y + sin(toward - width) * len))
            p.addLine(to: CGPoint(x: o.x + cos(toward + width) * len, y: o.y + sin(toward + width) * len))
            p.closeSubpath()
            let a = 0.16 * fadeIn * fadeOut * pulse
            ctx.fill(p, with: .radialGradient(Gradient(colors: [color(i).opacity(a), color(i).opacity(a * 0.4), .clear]), center: o, startRadius: 0, endRadius: len * 0.9))
        }
    }

    /// Specks of light spiral into the centre, faster as the burst nears.
    private func converge(_ ctx: inout GraphicsContext) {
        for i in 0..<110 {
            let delay = rnd(i, 1) * 0.6
            let p = pow(max(0, min(1, (t - delay) / (ScoreShow.burst - delay))), 2.2)
            guard t > delay, p < 1 else { continue }
            let r0 = diag * (0.35 + 0.3 * rnd(i, 2))
            let a = rnd(i, 3) * .pi * 2 + p * (2.4 + rnd(i, 4))
            let r = r0 * (1 - p)
            let pt = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r * 0.8)
            let rad = (2 + 3 * rnd(i, 5)) * Double(s) * (0.6 + p)
            let col = color(i)
            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - rad * 3, y: pt.y - rad * 3, width: rad * 6, height: rad * 6)),
                     with: .radialGradient(Gradient(colors: [col.opacity(0.5 * p + 0.2), .clear]), center: pt, startRadius: 0, endRadius: rad * 3))
            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - rad, y: pt.y - rad, width: rad * 2, height: rad * 2)), with: .color(.white.opacity(0.9)))
        }
    }

    private func core(_ ctx: inout GraphicsContext) {
        let g = ScoreShow.easeOut(t / ScoreShow.burst)
        let r = (30 + 140 * g + 40 * kick(ScoreShow.push1) + 60 * kick(ScoreShow.push2)) * Double(s)
        let a = t < ScoreShow.burst ? 0.25 + 0.5 * g : max(0, 0.75 - (t - ScoreShow.burst) * 4)
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                 with: .radialGradient(Gradient(colors: [.white.opacity(a), color(0).opacity(a * 0.6), .clear]), center: c, startRadius: 0, endRadius: r))
    }

    /// Slow rays turning behind the score once it lands; more of them the better the grade.
    private func rays(_ ctx: inout GraphicsContext) {
        guard t > ScoreShow.burst else { return }
        let count = [0, 8, 12, 16][tier.rawValue]
        guard count > 0 else { return }
        let a = min(1, (t - ScoreShow.burst) / 1.2) * (tier == .legend ? 0.2 : 0.12)
        let len = diag * 0.75
        for i in 0..<count {
            let ang = Double(i) / Double(count) * .pi * 2 + t * 0.12
            let w = .pi / Double(count) * 0.45
            var p = Path()
            p.move(to: c)
            p.addLine(to: CGPoint(x: c.x + cos(ang - w) * len, y: c.y + sin(ang - w) * len))
            p.addLine(to: CGPoint(x: c.x + cos(ang + w) * len, y: c.y + sin(ang + w) * len))
            p.closeSubpath()
            let col = tier == .legend ? ScoreShow.gold : color(i)
            ctx.fill(p, with: .radialGradient(Gradient(colors: [col.opacity(a), .clear]), center: c, startRadius: 60 * Double(s), endRadius: len))
        }
    }

    private func shockwaves(_ ctx: inout GraphicsContext, at start: Double, count: Int, color col: Color) {
        for k in 0..<count {
            let x = t - start - Double(k) * 0.13
            guard x > 0, x < 1.4 else { continue }
            let r = ScoreShow.easeOut(x / 1.4) * diag * 0.55
            let a = (1 - x / 1.4) * 0.8
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(col.opacity(a)), lineWidth: (14 - Double(k) * 4) * Double(s) * (1 - x / 1.4) + 1)
        }
    }

    /// Glowing streaks thrown out from the centre, slowed by drag and pulled down a little.
    private func sparks(_ ctx: inout GraphicsContext, at start: Double, count: Int, id: Int, speed: Double) {
        let x = t - start
        guard x > 0, x < 2.8 else { return }
        for i in 0..<count {
            let life = 1.4 + 1.3 * rnd(i, id * 10 + 1)
            guard x < life else { continue }
            let ang = rnd(i, id * 10 + 2) * .pi * 2
            let v = speed * (0.35 + 0.65 * rnd(i, id * 10 + 3)) * Double(s)
            let drag = 1.8
            let dist = v * (1 - exp(-drag * x)) / drag
            let fall = 260 * Double(s) * x * x
            let pt = CGPoint(x: c.x + cos(ang) * dist, y: c.y + sin(ang) * dist + fall)
            let vNow = v * exp(-drag * x)
            let tail = CGPoint(x: pt.x - cos(ang) * vNow * 0.045, y: pt.y - sin(ang) * vNow * 0.045 - 2 * 260 * Double(s) * x * 0.045)
            let fade = 1 - x / life
            var p = Path()
            p.move(to: tail)
            p.addLine(to: pt)
            let col = tier == .legend && i % 3 == 0 ? ScoreShow.gold : color(i)
            ctx.stroke(p, with: .linearGradient(Gradient(colors: [.clear, col.opacity(fade), .white.opacity(fade)]), startPoint: tail, endPoint: pt),
                       style: StrokeStyle(lineWidth: (2 + 2.5 * rnd(i, id * 10 + 4)) * Double(s), lineCap: .round))
        }
    }

    /// Rockets go up from the bottom and burst, one after another, starting with the grade stamp.
    private func fireworks(_ ctx: inout GraphicsContext) {
        let interval = tier == .legend ? 0.55 : 0.95
        let since = t - ScoreShow.stamp
        guard since > 0 else { return }
        let newest = Int(since / interval)
        for n in max(0, newest - 4)...newest {
            let launch = ScoreShow.stamp + Double(n) * interval
            let x = t - launch
            guard x > 0 else { continue }
            let base = n * 7 + 100
            let target = CGPoint(x: size.width * (0.12 + 0.76 * rnd(base, 1)), y: size.height * (0.12 + 0.33 * rnd(base, 2)))
            let rise = 0.6
            let col = tier == .legend && n % 2 == 0 ? ScoreShow.gold : color(n)
            if x < rise {
                let p = ScoreShow.easeOut(x / rise)
                let pt = CGPoint(x: target.x, y: size.height + 20 - (size.height + 20 - target.y) * p)
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 4 * s, y: pt.y - 4 * s, width: 8 * s, height: 8 * s)), with: .color(.white))
                var trail = Path()
                trail.move(to: pt)
                trail.addLine(to: CGPoint(x: pt.x, y: pt.y + 70 * s))
                ctx.stroke(trail, with: .linearGradient(Gradient(colors: [col.opacity(0.9), .clear]), startPoint: pt, endPoint: CGPoint(x: pt.x, y: pt.y + 70 * s)), lineWidth: 3 * s)
                continue
            }
            let e = x - rise
            guard e < 2 else { continue }
            let fade = 1 - e / 2
            if e < 0.25 {
                let r = 120 * Double(s) * (1 - e / 0.25)
                ctx.fill(Path(ellipseIn: CGRect(x: target.x - r, y: target.y - r, width: r * 2, height: r * 2)),
                         with: .radialGradient(Gradient(colors: [.white.opacity(0.6), col.opacity(0.3), .clear]), center: target, startRadius: 0, endRadius: r))
            }
            for i in 0..<64 {
                let ang = Double(i) / 64 * .pi * 2 + rnd(base, 3)
                let v = (260 + 60 * rnd(base + i, 4)) * Double(s)
                let dist = v * (1 - exp(-2.2 * e)) / 2.2
                let pt = CGPoint(x: target.x + cos(ang) * dist, y: target.y + sin(ang) * dist + 70 * Double(s) * e * e)
                let twinkle = 0.6 + 0.4 * sin(e * 30 + Double(i))
                let r = 2.6 * Double(s)
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)), with: .color((i % 5 == 0 ? Color.white : col).opacity(fade * twinkle)))
            }
        }
    }

    private func goldRain(_ ctx: inout GraphicsContext) {
        guard t > ScoreShow.stamp else { return }
        let x = t - ScoreShow.stamp
        for i in 0..<70 {
            let delay = rnd(i, 61) * 2
            let e = x - delay
            guard e > 0 else { continue }
            let speed = (120 + 120 * rnd(i, 62)) * Double(s)
            let span = Double(size.height) + 40
            let y = (e * speed).truncatingRemainder(dividingBy: span) - 20
            let px = Double(size.width) * rnd(i, 63) + sin(e * 1.5 + Double(i)) * 14 * Double(s)
            let tw = 0.5 + 0.5 * sin(e * 9 + Double(i) * 2)
            let r = (1.5 + 1.5 * rnd(i, 64)) * Double(s)
            ctx.fill(Path(ellipseIn: CGRect(x: px - r, y: y - r, width: r * 2, height: r * 2)), with: .color(ScoreShow.gold.opacity(0.4 + 0.6 * tw)))
        }
    }

    private func bubbles(_ ctx: inout GraphicsContext) {
        guard t > ScoreShow.burst else { return }
        let x = t - ScoreShow.burst
        for i in 0..<40 {
            let e = x - rnd(i, 71) * 3
            guard e > 0 else { continue }
            let speed = (50 + 70 * rnd(i, 72)) * Double(s)
            let span = Double(size.height) + 80
            let y = Double(size.height) + 40 - (e * speed).truncatingRemainder(dividingBy: span)
            let px = Double(size.width) * rnd(i, 73) + sin(e * 1.2 + Double(i)) * 24 * Double(s)
            let r = (8 + 22 * rnd(i, 74)) * Double(s)
            let rect = CGRect(x: px - r, y: y - r, width: r * 2, height: r * 2)
            ctx.stroke(Path(ellipseIn: rect), with: .color(color(i).opacity(0.45)), lineWidth: 1.5 * s)
            ctx.fill(Path(ellipseIn: rect.insetBy(dx: r * 0.55, dy: r * 0.55).offsetBy(dx: -r * 0.3, dy: -r * 0.3)), with: .color(.white.opacity(0.35)))
        }
    }

    /// Stars, notes, mics and hearts that pop out with the burst and float up through the scene.
    private func objects(_ ctx: inout GraphicsContext) {
        guard t > ScoreShow.burst else { return }
        var symbols = ["star.fill", "music.note", "sparkles", "music.mic", "heart.fill", "music.quarternote.3"]
        if tier == .legend { symbols.append("crown.fill") }
        if tier.rawValue >= ScoreShow.Tier.fireworks.rawValue { symbols.append("trophy.fill") }
        let resolved = symbols.map { ctx.resolve(Image(systemName: $0)) }
        let count = [14, 22, 26, 30][tier.rawValue]
        let x = t - ScoreShow.burst
        for i in 0..<count {
            let depth = 0.45 + 0.55 * rnd(i, 21)
            let ang = rnd(i, 22) * .pi * 2
            let throwDist = (180 + 320 * rnd(i, 23)) * Double(s) * depth
            let out = ScoreShow.easeOut(x / 1.1)
            let rise = max(0, x - 0.6) * (26 + 40 * rnd(i, 24)) * Double(s) * depth
            let span = Double(size.height) + 160 * Double(s)
            var y = Double(c.y) + sin(ang) * throwDist * out * 0.75 - rise + 80 * Double(s)
            y = y.truncatingRemainder(dividingBy: span)
            if y < 0 { y += span }
            let pt = CGPoint(x: Double(c.x) + cos(ang) * throwDist * out + sin(x * (0.8 + rnd(i, 25)) + Double(i)) * 18 * Double(s), y: y - 80 * Double(s))
            let grow = ScoreShow.pop(t, at: ScoreShow.burst + rnd(i, 26) * 0.25)
            let side = (34 + 46 * rnd(i, 27)) * Double(s) * depth * grow
            guard side > 1 else { continue }
            var img = resolved[i % resolved.count]
            let col = (tier == .legend && i % 3 == 0) || symbols[i % symbols.count] == "crown.fill" || symbols[i % symbols.count] == "trophy.fill" ? ScoreShow.gold : color(i)
            img.shading = .color(col.opacity(0.35 + 0.55 * depth))
            var c2 = ctx
            c2.translateBy(x: pt.x, y: pt.y)
            c2.rotate(by: .radians(sin(x * (0.6 + rnd(i, 28)) + Double(i)) * 0.5))
            c2.draw(img, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
        }
    }

    private func confettiFall(_ ctx: inout GraphicsContext) {
        guard t > ScoreShow.burst else { return }
        let x = t - ScoreShow.burst
        let count = tier == .bright ? 70 : 100
        for i in 0..<count {
            let e = x - rnd(i, 31) * 2.5
            guard e > 0 else { continue }
            let speed = (140 + 170 * rnd(i, 32)) * Double(s)
            let span = Double(size.height) + 60
            let y = (e * speed).truncatingRemainder(dividingBy: span) - 30
            let px = Double(size.width) * rnd(i, 33) + sin(e * 2 + Double(i)) * 22 * Double(s)
            var c2 = ctx
            c2.translateBy(x: px, y: y)
            c2.rotate(by: .radians(e * (2 + 3 * rnd(i, 34))))
            c2.scaleBy(x: cos(e * (3 + 4 * rnd(i, 35))), y: 1)
            let col = tier == .legend && i % 4 == 0 ? ScoreShow.gold : color(i)
            c2.fill(Path(roundedRect: CGRect(x: -6 * s, y: -11 * s, width: 12 * s, height: 22 * s), cornerRadius: 3 * s), with: .color(col.opacity(0.9)))
        }
    }

    private func flash(_ ctx: inout GraphicsContext) {
        let x = t - ScoreShow.burst
        guard x > 0, x < 0.6 else { return }
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.75 * exp(-x * 8))))
    }

    private func kick(_ at: Double) -> Double {
        let x = t - at
        return x > 0 ? exp(-x * 7) : 0
    }
}

/// The score in a ring that fills as it counts up, with the grade stamped in at the end.
public struct ScoreMedallion: View {
    var t: Double
    var total: Int?
    var grade: String?
    var color: Color
    var diameter: CGFloat
    var label: String?

    public init(t: Double, total: Int?, grade: String?, color: Color, diameter: CGFloat, label: String? = nil) {
        self.t = t
        self.total = total
        self.grade = grade
        self.color = color
        self.diameter = diameter
        self.label = label
    }

    public var body: some View {
        let d = diameter
        let land = ScoreShow.pop(t, at: ScoreShow.burst)
        let legend = grade == "S"
        ZStack {
            Circle().fill(color).blur(radius: d * 0.2).opacity(0.35).padding(d * 0.12)
            if let total {
                let shown = ScoreShow.countUp(total, t)
                Circle().stroke(.white.opacity(0.14), lineWidth: d * 0.014)
                Circle()
                    .trim(from: 0, to: CGFloat(shown) / 100)
                    .stroke(AngularGradient(colors: [color, .white, legend ? ScoreShow.gold : color], center: .center), style: StrokeStyle(lineWidth: d * 0.026, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: color.opacity(0.9), radius: d * 0.03)
                VStack(spacing: 0) {
                    if let label { Text(label).font(.system(size: d * 0.06, weight: .bold)).textCase(.uppercase).opacity(0.75) }
                    Text("\(shown)").font(.system(size: d * 0.42, weight: .black, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(value: Double(shown)))
                }
                if let grade {
                    let stamp = ScoreShow.pop(t, at: ScoreShow.stamp)
                    ZStack {
                        Circle().fill(legend ? ScoreShow.gold : color).shadow(color: .black.opacity(0.4), radius: d * 0.03, y: d * 0.01)
                        Text(grade).font(.system(size: d * 0.15, weight: .black, design: .rounded)).foregroundStyle(legend ? .black : .white)
                        if legend {
                            Image(systemName: "crown.fill").font(.system(size: d * 0.09)).foregroundStyle(ScoreShow.gold)
                                .offset(y: -d * 0.2)
                        }
                    }
                    .frame(width: d * 0.26, height: d * 0.26)
                    .scaleEffect(t < ScoreShow.stamp ? 3 : 3 - 2 * stamp)
                    .opacity(ScoreShow.appear(t, at: ScoreShow.stamp, over: 0.12))
                    .rotationEffect(.degrees(-12))
                    .offset(x: d * 0.36, y: d * 0.33)
                }
            } else {
                Text("Bravo!").font(.system(size: d * 0.26, weight: .black, design: .rounded))
            }
        }
        .frame(width: d, height: d)
        .scaleEffect(0.2 + 0.8 * land)
        .opacity(min(1, land * 3))
    }
}
