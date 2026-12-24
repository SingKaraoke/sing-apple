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
    /// Extra saturated hues mixed into every show so it stays colourful whatever the singers' colours.
    public static let vivid = ["#FFC145", "#FF7A3D", "#7BE07B", "#B28DFF", "#FFE45C", "#C6F06B"].map(Color.init(hex:))

    /// The singers' colours, then the theme's, so the show always has a few to play with.
    public static func palette(_ result: PerformanceResult, theme: SingTheme) -> [Color] {
        var hexes = result.singers.map(\.colorHex) + (result.details ?? []).compactMap(\.colorHex)
        hexes = hexes.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        return hexes.map(Color.init(hex:)) + [theme.accent, theme.accentSoft, .white]
    }

    public static func color(hex: String?) -> Color? { hex.map(Color.init(hex:)) }

    /// Where the score ring sits inside the effects' area, so the burst comes out of the score itself.
    public static func focus(of ring: CGRect, in area: CGRect, fallback: UnitPoint) -> UnitPoint {
        guard ring.width > 0, area.width > 0, area.height > 0 else { return fallback }
        return UnitPoint(x: (ring.midX - area.minX) / area.width, y: (ring.midY - area.minY) / area.height)
    }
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

/// Light, 3D sparks, flares and fireworks behind the score. The show is busy only while the score arrives, then settles to a still glow.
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
        // The confetti and the last shells are gone by 10.5 s; what stays is a slow glow.
        SettlingTimeline(until: start.addingTimeInterval(10.5 - clockOffset), rest: 1 / 20) { date in
            let t = date.addingTimeInterval(clockOffset).timeIntervalSince(start)
            Canvas { ctx, size in
                ShowPainter(t: t, size: size, rnd: ShowRandom(key), tier: tier, colors: colors, hues: colors + ScoreShow.vivid, confetti: confetti, s: scale,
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
    var hues: [Color]
    var confetti: Bool
    var s: CGFloat
    var c: CGPoint

    var S: Double { Double(s) }
    var diag: Double { Double(hypot(size.width, size.height)) }
    /// Camera distance for the 3D bursts: closer particles are bigger, brighter and faster.
    var focal: Double { 1400 * S }
    func color(_ i: Int) -> Color { colors[abs(i) % colors.count] }
    func hue(_ i: Int) -> Color { hues[abs(i) % hues.count] }

    func paint(_ ctx: inout GraphicsContext) {
        vignette(&ctx)
        var glow = ctx
        glow.blendMode = .plusLighter
        nebula(&glow)
        halo(&glow)
        if t < ScoreShow.burst + 0.4 { warp(&glow) }
        beams(&glow)
        if t < ScoreShow.burst + 0.2 { converge(&glow); core(&glow) }
        rays(&glow)
        orbits(&glow)
        shockwaves(&glow, at: ScoreShow.burst, count: 3, color: .white)
        sparks(&glow, at: ScoreShow.burst, count: tier == .gentle ? 160 : 260, id: 1, speed: 1500)
        glitter(&glow)
        flare(&glow, at: ScoreShow.burst, strength: 1)
        if t >= ScoreShow.stamp {
            flare(&glow, at: ScoreShow.stamp, strength: 0.55)
            shockwaves(&glow, at: ScoreShow.stamp, count: 2, color: tier == .legend ? ScoreShow.gold : color(0))
            sparks(&glow, at: ScoreShow.stamp, count: tier.rawValue >= ScoreShow.Tier.fireworks.rawValue ? 140 : 70, id: 2, speed: 1000)
        }
        fireworks(&glow)
        if tier == .legend { goldRain(&glow) }
        if confetti, tier != .gentle { confettiCannons(&ctx) }
        flash(&ctx)
    }

    private func kick(_ at: Double) -> Double {
        let x = t - at
        return x > 0 ? exp(-x * 7) : 0
    }

    /// 0 to 1, fading the busy effects out once the score has settled so the screen stays calm.
    private var settle: Double { max(0, 1 - (t - (ScoreShow.stamp + 1.5)) / 1.5) }

    private func project(_ x: Double, _ y: Double, _ z: Double) -> (CGPoint, Double) {
        let k = focal / max(focal * 0.25, focal + z)
        return (CGPoint(x: Double(c.x) + x * k, y: Double(c.y) + y * k), k)
    }

    /// Big soft clouds of colour drifting around the score; bright during the show, quieter once it settles.
    private func nebula(_ ctx: inout GraphicsContext) {
        let a = min(1, t / 1.0) * (0.16 + 0.14 * settle)
        guard a > 0 else { return }
        for i in 0..<6 {
            let ang = rnd(i, 101) * .pi * 2 + t * (0.05 + 0.05 * rnd(i, 102)) * (i % 2 == 0 ? 1 : -1)
            let dist = diag * (0.12 + 0.22 * rnd(i, 103))
            let pt = CGPoint(x: Double(c.x) + cos(ang) * dist * 1.3, y: Double(c.y) + sin(ang) * dist * 0.7)
            let r = diag * (0.22 + 0.16 * rnd(i, 104))
            let col = hue(i + 1)
            ctx.fill(Path(ellipseIn: CGRect(x: Double(pt.x) - r, y: Double(pt.y) - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [col.opacity(a), col.opacity(a * 0.4), .clear]), center: pt, startRadius: 0, endRadius: r))
        }
    }

    /// Stars rushing at the camera while the light gathers, as if flying into the score.
    private func warp(_ ctx: inout GraphicsContext) {
        let fade = min(1, t / 0.4) * (t > ScoreShow.burst ? max(0, 1 - (t - ScoreShow.burst) / 0.4) : 1)
        guard fade > 0 else { return }
        let depth = 3000 * S
        let speed = (900 + 2600 * ScoreShow.easeOut(t / ScoreShow.burst)) * S
        for i in 0..<180 {
            let x0 = (rnd(i, 111) * 2 - 1) * Double(size.width) * 0.9
            let y0 = (rnd(i, 112) * 2 - 1) * Double(size.height) * 0.9
            func at(_ time: Double) -> (CGPoint, Double) {
                var z = (rnd(i, 113) * depth - time * speed).truncatingRemainder(dividingBy: depth)
                if z < 0 { z += depth }
                let k = focal / (focal * 0.4 + z)
                return (CGPoint(x: Double(c.x) + x0 * k * 0.5, y: Double(c.y) + y0 * k * 0.5), k)
            }
            let (head, k) = at(t)
            let (tail, k2) = at(t - 0.035)
            guard k2 < k else { continue }
            let w = (0.8 + 1.6 * rnd(i, 114)) * S * min(3, k)
            let a = fade * min(1, k * 0.6)
            var p = Path()
            p.move(to: tail)
            p.addLine(to: head)
            ctx.stroke(p, with: .linearGradient(Gradient(colors: [hue(i).opacity(0), hue(i).opacity(a), .white.opacity(a)]), startPoint: tail, endPoint: head),
                       style: StrokeStyle(lineWidth: w, lineCap: .round))
        }
    }

    /// Rings of light orbiting the score in 3D, tilted towards the camera; the near side glows, the far side fades.
    private func orbits(_ ctx: inout GraphicsContext) {
        guard t > ScoreShow.burst, settle > 0 else { return }
        let grow = ScoreShow.easeOut((t - ScoreShow.burst) / 0.9)
        let rings = tier == .legend ? 3 : tier == .gentle ? 1 : 2
        for ring in 0..<rings {
            let radius = (300 + 70 * Double(ring)) * S * (0.4 + 0.6 * grow)
            let tilt = 1.15 + 0.25 * Double(ring)
            let yaw = Double(ring) * 1.1
            let spin = t * (0.9 - 0.25 * Double(ring)) * (ring % 2 == 0 ? 1 : -1)
            let n = 70
            for j in 0..<n {
                let a = Double(j) / Double(n) * .pi * 2 + spin
                let x = cos(a) * radius, y0 = sin(a) * radius
                let y = y0 * cos(tilt), z = y0 * sin(tilt)
                let xr = x * cos(yaw) - y * sin(yaw), yr = x * sin(yaw) + y * cos(yaw)
                let (pt, k) = project(xr, yr, z)
                let front = 0.25 + 0.75 * (1 - (z / radius + 1) / 2)
                let r = (1.6 + 2.4 * front) * S * k
                let col = tier == .legend && ring == 0 ? ScoreShow.gold : hue(ring * 3 + j / 12)
                let alpha = front * settle * min(1, grow * 1.5)
                ctx.fill(Path(ellipseIn: CGRect(x: Double(pt.x) - r * 3, y: Double(pt.y) - r * 3, width: r * 6, height: r * 6)),
                         with: .radialGradient(Gradient(colors: [col.opacity(alpha * 0.5), .clear]), center: pt, startRadius: 0, endRadius: r * 3))
                ctx.fill(Path(ellipseIn: CGRect(x: Double(pt.x) - r, y: Double(pt.y) - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(alpha * 0.9)))
            }
        }
    }

    private func vignette(_ ctx: inout GraphicsContext) {
        let target = t < ScoreShow.burst ? 0.66 : 0.66 - 0.2 * min(1, (t - ScoreShow.burst) / 2.5)
        let dim = min(1, t / 1.2) * target
        guard dim > 0 else { return }
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(colors: [.black.opacity(dim * 0.3), .black.opacity(dim)]),
            center: c, startRadius: 0, endRadius: diag * 0.6))
    }

    /// A still, soft glow behind the score: the only light left once the show is over.
    private func halo(_ ctx: inout GraphicsContext) {
        guard t > ScoreShow.burst else { return }
        let a = 0.22 * min(1, (t - ScoreShow.burst) / 0.8)
        let col = tier == .legend ? ScoreShow.gold : color(0)
        let r = 420 * S
        ctx.fill(Path(ellipseIn: CGRect(x: Double(c.x) - r, y: Double(c.y) - r, width: r * 2, height: r * 2)),
                 with: .radialGradient(Gradient(colors: [col.opacity(a), col.opacity(a * 0.35), .clear]), center: c, startRadius: 0, endRadius: r))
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
            for (layer, width) in [(0, 0.11), (1, 0.035)] {
                var p = Path()
                p.move(to: o)
                p.addLine(to: CGPoint(x: Double(o.x) + cos(toward - width) * diag, y: Double(o.y) + sin(toward - width) * diag))
                p.addLine(to: CGPoint(x: Double(o.x) + cos(toward + width) * diag, y: Double(o.y) + sin(toward + width) * diag))
                p.closeSubpath()
                let a = (layer == 0 ? 0.12 : 0.22) * fadeIn * fadeOut * pulse
                let col = layer == 0 ? hue(i) : .white
                ctx.fill(p, with: .radialGradient(Gradient(colors: [col.opacity(a), col.opacity(a * 0.35), .clear]), center: o, startRadius: 0, endRadius: diag * 0.9))
            }
            for k in 0..<14 {
                let along = (rnd(i * 20 + k, 81) + t * 0.08).truncatingRemainder(dividingBy: 1) * diag * 0.7
                let off = (rnd(i * 20 + k, 82) - 0.5) * 0.16
                let pt = CGPoint(x: Double(o.x) + cos(toward + off) * along, y: Double(o.y) + sin(toward + off) * along)
                let r = (1 + 1.6 * rnd(i * 20 + k, 83)) * S
                ctx.fill(Path(ellipseIn: CGRect(x: Double(pt.x) - r, y: Double(pt.y) - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.5 * fadeIn * fadeOut)))
            }
        }
    }

    /// Specks of light spiral into the centre with short trails, faster as the burst nears.
    private func converge(_ ctx: inout GraphicsContext) {
        for i in 0..<140 {
            let delay = rnd(i, 1) * 0.6
            guard t > delay else { continue }
            func at(_ time: Double) -> (CGPoint, Double) {
                let p = pow(max(0, min(1, (time - delay) / (ScoreShow.burst - delay))), 2.2)
                let r = diag * (0.35 + 0.3 * rnd(i, 2)) * (1 - p)
                let a = rnd(i, 3) * .pi * 2 + p * (2.4 + rnd(i, 4))
                return (CGPoint(x: Double(c.x) + cos(a) * r, y: Double(c.y) + sin(a) * r * 0.8), p)
            }
            let (head, p) = at(t)
            guard p < 1 else { continue }
            let (tail, _) = at(t - 0.08)
            let w = (1.2 + 2.2 * rnd(i, 5)) * S * (0.6 + p)
            var line = Path()
            line.move(to: tail)
            line.addLine(to: head)
            let col = hue(i)
            ctx.stroke(line, with: .color(col.opacity(0.35 * (0.3 + p))), style: StrokeStyle(lineWidth: w * 4, lineCap: .round))
            ctx.stroke(line, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.95)]), startPoint: tail, endPoint: head), style: StrokeStyle(lineWidth: w, lineCap: .round))
        }
    }

    private func core(_ ctx: inout GraphicsContext) {
        let g = ScoreShow.easeOut(t / ScoreShow.burst)
        let r = (30 + 160 * g + 40 * kick(ScoreShow.push1) + 70 * kick(ScoreShow.push2)) * S
        let a = t < ScoreShow.burst ? 0.25 + 0.55 * g : max(0, 0.8 - (t - ScoreShow.burst) * 4)
        ctx.fill(Path(ellipseIn: CGRect(x: Double(c.x) - r, y: Double(c.y) - r, width: r * 2, height: r * 2)),
                 with: .radialGradient(Gradient(colors: [.white.opacity(a), color(0).opacity(a * 0.6), .clear]), center: c, startRadius: 0, endRadius: r))
        let spin = t * 1.4
        for k in 0..<2 {
            let ang = spin + Double(k) * .pi / 2
            let len = r * (1.6 + 0.6 * g)
            var p = Path()
            p.move(to: CGPoint(x: Double(c.x) - cos(ang) * len, y: Double(c.y) - sin(ang) * len))
            p.addLine(to: CGPoint(x: Double(c.x) + cos(ang) * len, y: Double(c.y) + sin(ang) * len))
            ctx.stroke(p, with: .color(.white.opacity(a * 0.5)), lineWidth: 2 * S)
        }
    }

    /// The anamorphic streak and star of a camera lens catching the burst.
    private func flare(_ ctx: inout GraphicsContext, at start: Double, strength: Double) {
        let x = t - start
        guard x > 0, x < 1.2 else { return }
        let a = strength * exp(-x * 3.2)
        let w = diag * (0.35 + 0.5 * ScoreShow.easeOut(x / 0.3)) * strength
        let h = 7 * S * (1 - x / 1.2) + 1
        let rect = CGRect(x: Double(c.x) - w, y: Double(c.y) - h / 2, width: w * 2, height: h)
        ctx.fill(Path(ellipseIn: rect), with: .linearGradient(Gradient(colors: [.clear, color(0).opacity(a * 0.6), .white.opacity(a), color(0).opacity(a * 0.6), .clear]),
                                                              startPoint: CGPoint(x: rect.minX, y: c.y), endPoint: CGPoint(x: rect.maxX, y: c.y)))
        star(&ctx, at: c, radius: 160 * S * strength * (1 + x), alpha: a, color: .white)
        for k in 1...3 {
            let f = Double(k) * 0.45
            let pt = CGPoint(x: Double(c.x) + (Double(size.width) / 2 - Double(c.x)) * f * 2, y: Double(c.y) + (Double(size.height) / 2 - Double(c.y)) * f * 2 + Double(k) * 30 * S)
            let r = (24 + 30 * Double(k)) * S
            ctx.fill(Path(ellipseIn: CGRect(x: Double(pt.x) - r, y: Double(pt.y) - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [hue(k).opacity(a * 0.18), hue(k).opacity(a * 0.08), .clear]), center: pt, startRadius: r * 0.6, endRadius: r))
        }
    }

    private func star(_ ctx: inout GraphicsContext, at pt: CGPoint, radius r: Double, alpha a: Double, color col: Color) {
        guard r > 0.5, a > 0.01 else { return }
        for horizontal in [true, false] {
            let len = horizontal ? r : r * 0.7
            let th = max(1, r * 0.035)
            let rect = horizontal ? CGRect(x: Double(pt.x) - len, y: Double(pt.y) - th, width: len * 2, height: th * 2)
                                  : CGRect(x: Double(pt.x) - th, y: Double(pt.y) - len, width: th * 2, height: len * 2)
            ctx.fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(colors: [col.opacity(a), .clear]), center: pt, startRadius: 0, endRadius: len))
        }
    }

    /// Slow rays behind the score while it lands; they fade away once it has settled.
    private func rays(_ ctx: inout GraphicsContext) {
        guard t > ScoreShow.burst, settle > 0 else { return }
        let count = [0, 10, 14, 18][tier.rawValue]
        guard count > 0 else { return }
        let a = min(1, (t - ScoreShow.burst) / 1.2) * settle * (tier == .legend ? 0.2 : 0.12)
        let len = diag * 0.75
        for i in 0..<count {
            let ang = Double(i) / Double(count) * .pi * 2 + t * 0.12
            let w = .pi / Double(count) * (0.25 + 0.3 * rnd(i, 91))
            var p = Path()
            p.move(to: c)
            p.addLine(to: CGPoint(x: Double(c.x) + cos(ang - w) * len, y: Double(c.y) + sin(ang - w) * len))
            p.addLine(to: CGPoint(x: Double(c.x) + cos(ang + w) * len, y: Double(c.y) + sin(ang + w) * len))
            p.closeSubpath()
            let col = tier == .legend ? ScoreShow.gold : hue(i)
            ctx.fill(p, with: .radialGradient(Gradient(colors: [col.opacity(a), .clear]), center: c, startRadius: 60 * S, endRadius: len))
        }
    }

    private func shockwaves(_ ctx: inout GraphicsContext, at start: Double, count: Int, color col: Color) {
        for k in 0..<count {
            let x = t - start - Double(k) * 0.13
            guard x > 0, x < 1.4 else { continue }
            let r = ScoreShow.easeOut(x / 1.4) * diag * 0.55
            let a = (1 - x / 1.4) * 0.8
            let rect = CGRect(x: Double(c.x) - r, y: Double(c.y) - r * 0.92, width: r * 2, height: r * 1.84)
            let w = (16 - Double(k) * 4) * S * (1 - x / 1.4) + 1
            let ring = k == 0 ? col : hue(k * 2 + 1)
            ctx.stroke(Path(ellipseIn: rect), with: .color(ring.opacity(a * 0.35)), lineWidth: w * 3)
            ctx.stroke(Path(ellipseIn: rect), with: .color(ring.opacity(a)), lineWidth: w)
        }
    }

    /// A sphere of glowing streaks thrown out in 3D from the score, slowed by drag and pulled down by gravity.
    private func sparks(_ ctx: inout GraphicsContext, at start: Double, count: Int, id: Int, speed: Double) {
        let x = t - start
        guard x > 0, x < 3 else { return }
        for i in 0..<count {
            let life = 1.3 + 1.5 * rnd(i, id * 10 + 1)
            guard x < life else { continue }
            let u = rnd(i, id * 10 + 2) * 2 - 1
            let th = rnd(i, id * 10 + 5) * .pi * 2
            let q = (1 - u * u).squareRoot()
            let v = speed * (0.35 + 0.65 * rnd(i, id * 10 + 3)) * S
            func pos(_ e: Double) -> (CGPoint, Double) {
                let e = max(0, e)
                let dist = v * (1 - exp(-1.8 * e)) / 1.8
                return project(q * cos(th) * dist, q * sin(th) * dist + 260 * S * e * e, u * dist)
            }
            let (head, k) = pos(x)
            let (tail, _) = pos(x - 0.05)
            let fade = pow(1 - x / life, 1.3) * min(1, 0.35 + 0.65 * k)
            let w = (1.4 + 2.4 * rnd(i, id * 10 + 4)) * S * k
            let col = tier == .legend && i % 3 == 0 ? ScoreShow.gold : hue(i)
            var p = Path()
            p.move(to: tail)
            p.addLine(to: head)
            ctx.stroke(p, with: .color(col.opacity(fade * 0.35)), style: StrokeStyle(lineWidth: w * 4, lineCap: .round))
            ctx.stroke(p, with: .linearGradient(Gradient(colors: [col.opacity(0), col.opacity(fade), .white.opacity(fade)]), startPoint: tail, endPoint: head),
                       style: StrokeStyle(lineWidth: w, lineCap: .round))
            if i % 7 == 0, fade > 0.3 {
                star(&ctx, at: head, radius: 26 * S * k * fade, alpha: fade * (0.6 + 0.4 * sin(x * 40 + Double(i))), color: .white)
            }
        }
    }

    /// Fine dust hanging in the air after the burst, twinkling out within a few seconds.
    private func glitter(_ ctx: inout GraphicsContext) {
        let x = t - ScoreShow.burst
        guard x > 0, x < 4 else { return }
        for i in 0..<110 {
            let life = 1.8 + 2.2 * rnd(i, 41)
            guard x < life else { continue }
            let u = rnd(i, 42) * 2 - 1
            let th = rnd(i, 43) * .pi * 2
            let q = (1 - u * u).squareRoot()
            let dist = (120 + 420 * rnd(i, 44)) * S * ScoreShow.easeOut(x / 1.6)
            let (pt, k) = project(q * cos(th) * dist, q * sin(th) * dist + 20 * S * x, u * dist)
            let tw = 0.5 + 0.5 * sin(x * (14 + 10 * rnd(i, 45)) + Double(i))
            let a = (1 - x / life) * tw * min(1, k)
            let r = (0.8 + 1.4 * rnd(i, 46)) * S * k
            ctx.fill(Path(ellipseIn: CGRect(x: Double(pt.x) - r, y: Double(pt.y) - r, width: r * 2, height: r * 2)), with: .color((i % 4 == 0 ? hue(i) : .white).opacity(a)))
        }
    }

    /// A few shells after the grade lands: rockets with sparkling tails, then spheres of trailing stars that crackle out.
    private func fireworks(_ ctx: inout GraphicsContext) {
        let shells = [0, 0, 3, 6][tier.rawValue]
        guard shells > 0 else { return }
        let interval = tier == .legend ? 0.45 : 0.7
        for n in 0..<shells {
            let launch = ScoreShow.stamp - 0.4 + Double(n) * interval
            let x = t - launch
            guard x > 0, x < 3.2 else { continue }
            let base = n * 7 + 100
            let side = n % 2 == 0 ? 0.0 : 1.0
            let target = CGPoint(x: Double(size.width) * (side == 0 ? 0.08 + 0.3 * rnd(base, 1) : 0.62 + 0.3 * rnd(base, 1)),
                                 y: Double(size.height) * (0.12 + 0.3 * rnd(base, 2)))
            let rise = 0.6
            let col = tier == .legend && n % 2 == 0 ? ScoreShow.gold : hue(n + 1)
            if x < rise {
                let p = ScoreShow.easeOut(x / rise)
                let y0 = Double(size.height) + 20
                let pt = CGPoint(x: target.x, y: y0 - (y0 - Double(target.y)) * p)
                let len = 90 * S * (1 - p * 0.6)
                var trail = Path()
                trail.move(to: pt)
                trail.addLine(to: CGPoint(x: pt.x, y: Double(pt.y) + len))
                ctx.stroke(trail, with: .linearGradient(Gradient(colors: [.white, col.opacity(0.7), .clear]), startPoint: pt, endPoint: CGPoint(x: pt.x, y: Double(pt.y) + len)),
                           style: StrokeStyle(lineWidth: 3 * S, lineCap: .round))
                for k in 0..<6 {
                    let e = (x - Double(k) * 0.05)
                    guard e > 0 else { continue }
                    let sp = CGPoint(x: Double(pt.x) + (rnd(base + k, 9) - 0.5) * 16 * S, y: Double(pt.y) + Double(k) * 14 * S)
                    let r = 1.4 * S
                    ctx.fill(Path(ellipseIn: CGRect(x: Double(sp.x) - r, y: Double(sp.y) - r, width: r * 2, height: r * 2)), with: .color(ScoreShow.gold.opacity(0.8 - Double(k) * 0.12)))
                }
                continue
            }
            let e = x - rise
            if e < 0.3 {
                let r = 160 * S * (1 - e / 0.3)
                ctx.fill(Path(ellipseIn: CGRect(x: Double(target.x) - r, y: Double(target.y) - r, width: r * 2, height: r * 2)),
                         with: .radialGradient(Gradient(colors: [.white.opacity(0.7), col.opacity(0.35), .clear]), center: target, startRadius: 0, endRadius: r))
            }
            let count = 120
            let v = (300 + 80 * rnd(base, 4)) * S
            for i in 0..<count {
                let z = 1 - 2 * (Double(i) + 0.5) / Double(count)
                let q = (1 - z * z).squareRoot()
                let th = Double(i) * 2.399963 + rnd(base, 3) * 6.28
                func pos(_ e: Double) -> (CGPoint, Double) {
                    let e = max(0, e)
                    let d = v * (1 - exp(-2.4 * e)) / 2.4
                    let k = focal / (focal + z * d)
                    return (CGPoint(x: Double(target.x) + q * cos(th) * d * k, y: Double(target.y) + (q * sin(th) * d + 90 * S * e * e) * k), k)
                }
                let life = 1.9 + 0.6 * rnd(base + i, 5)
                guard e < life else { continue }
                let (head, k) = pos(e)
                let (tail, _) = pos(e - 0.14)
                var fade = (1 - e / life) * min(1, 0.4 + 0.6 * k)
                if e > life * 0.65 { fade *= rnd(base + i, Int(e * 30)) > 0.5 ? 1 : 0.15 }
                let w = 2.2 * S * k
                var p = Path()
                p.move(to: tail)
                p.addLine(to: head)
                ctx.stroke(p, with: .linearGradient(Gradient(colors: [col.opacity(0), col.opacity(fade)]), startPoint: tail, endPoint: head), style: StrokeStyle(lineWidth: w, lineCap: .round))
                let r = w * 1.1
                ctx.fill(Path(ellipseIn: CGRect(x: Double(head.x) - r, y: Double(head.y) - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(fade)))
            }
        }
    }

    /// Gold specks falling once across the screen for an S.
    private func goldRain(_ ctx: inout GraphicsContext) {
        let x = t - ScoreShow.stamp
        guard x > 0, x < 6 else { return }
        for i in 0..<90 {
            let e = x - rnd(i, 61) * 1.5
            guard e > 0 else { continue }
            let speed = (160 + 160 * rnd(i, 62)) * S
            let y = e * speed - 20
            guard y < Double(size.height) + 10 else { continue }
            let px = Double(size.width) * rnd(i, 63) + sin(e * 1.5 + Double(i)) * 14 * S
            let tw = 0.5 + 0.5 * sin(e * 9 + Double(i) * 2)
            let r = (1.2 + 1.8 * rnd(i, 64)) * S
            var p = Path()
            p.move(to: CGPoint(x: px, y: y - speed * 0.05))
            p.addLine(to: CGPoint(x: px, y: y))
            ctx.stroke(p, with: .color(ScoreShow.gold.opacity((0.3 + 0.7 * tw) * 0.8)), style: StrokeStyle(lineWidth: r * 1.4, lineCap: .round))
        }
    }

    /// Two confetti cannons fire from the bottom corners on the burst; the pieces flutter down once and are gone.
    private func confettiCannons(_ ctx: inout GraphicsContext) {
        let x = t - ScoreShow.burst
        guard x > 0, x < 9 else { return }
        let count = tier == .bright ? 90 : 140
        let drag = 2.2, gravity = 520 * S
        for i in 0..<count {
            let left = i % 2 == 0
            let e = x - rnd(i, 31) * 0.25
            guard e > 0 else { continue }
            let spread = 0.25 + 0.55 * rnd(i, 32)
            let ang = -Double.pi / 2 + (left ? spread : -spread)
            let v = (1300 + 900 * rnd(i, 33)) * S
            let decay = (1 - exp(-drag * e)) / drag
            let px = (left ? 0 : Double(size.width)) + cos(ang) * v * decay + sin(e * (2 + 2 * rnd(i, 36)) + Double(i)) * 26 * S * min(1, e)
            let py = Double(size.height) + 10 + sin(ang) * v * decay + gravity / drag * (e - decay)
            guard py < Double(size.height) + 40 else { continue }
            var c2 = ctx
            c2.translateBy(x: px, y: py)
            c2.rotate(by: .radians(e * (2 + 4 * rnd(i, 34))))
            c2.scaleBy(x: cos(e * (4 + 6 * rnd(i, 35))), y: 1)
            let col = tier == .legend && i % 4 == 0 ? ScoreShow.gold : hue(i)
            let shade = (0.75 + 0.25 * sin(e * 7 + Double(i))) * min(1, (9 - x) / 2)
            if i % 5 == 0 {
                c2.fill(Path(ellipseIn: CGRect(x: -6 * S, y: -6 * S, width: 12 * S, height: 12 * S)), with: .color(col.opacity(0.95 * shade)))
            } else {
                c2.fill(Path(roundedRect: CGRect(x: -5 * S, y: -10 * S, width: 10 * S, height: 20 * S), cornerRadius: 2 * S), with: .color(col.opacity(0.95 * shade)))
            }
        }
    }

    private func flash(_ ctx: inout GraphicsContext) {
        let x = t - ScoreShow.burst
        guard x > 0, x < 0.6 else { return }
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.75 * exp(-x * 8))))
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
