import Foundation

/// One singer's live pitch while several mics are on: a phone or tablet, or a channel of the Mac's interface.
public struct LiveVoice: Sendable, Hashable, Identifiable {
    /// The mic source id ("phone-<padID>" or "input-<channel>").
    public var id: String
    public var name: String
    public var emoji: String?
    public var colorHex: String
    public var points: [LivePitchPoint]
    public var score: Int?

    public init(id: String, name: String, emoji: String? = nil, colorHex: String, points: [LivePitchPoint], score: Int? = nil) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.colorHex = colorHex
        self.points = points
        self.score = score
    }
}

/// Gives every singer on stage a color of their own: their profile color when it is free and allowed,
/// otherwise the palette color that stands furthest from the ones already taken. Never pink or blue.
public enum SingerColors {
    static let pool: [String] = {
        var out: [String] = []
        for h in VoicePalette.hex + Singer.palette + ["#3DDBB0", "#FF4D4D"] where !out.contains(h.uppercased()) && !isPinkOrBlue(h) { out.append(h.uppercased()) }
        return out
    }()

    /// Hue in degrees, saturation and brightness, from "#RRGGBB".
    static func hsv(_ hex: String) -> (h: Double, s: Double, v: Double)? {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6 || s.count == 8, let raw = UInt64(s.prefix(6), radix: 16) else { return nil }
        let r = Double((raw >> 16) & 0xFF) / 255, g = Double((raw >> 8) & 0xFF) / 255, b = Double(raw & 0xFF) / 255
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = 60 * ((b - r) / d + 2) }
            else { h = 60 * ((r - g) / d + 4) }
        }
        if h < 0 { h += 360 }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    public static func isPinkOrBlue(_ hex: String) -> Bool {
        guard let c = hsv(hex), c.s >= 0.2 else { return false }
        return (175...255).contains(c.h) || (290...345).contains(c.h)
    }

    /// 0 for the same color, up to 180 for opposite hues; washed-out colors count as far from vivid ones.
    static func distance(_ a: String, _ b: String) -> Double {
        guard let x = hsv(a), let y = hsv(b) else { return 0 }
        let grayX = x.s < 0.2, grayY = y.s < 0.2
        if grayX || grayY { return grayX && grayY ? abs(x.v - y.v) * 180 : 90 }
        let dh = abs(x.h - y.h)
        return min(dh, 360 - dh)
    }

    /// One color per singer, in order: `wanted[i]` is kept when it is valid, allowed and far enough from the earlier ones.
    public static func assign(_ wanted: [String?], minDistance: Double = 28) -> [String] {
        var taken: [String] = []
        for w in wanted {
            if let w, hsv(w) != nil, !isPinkOrBlue(w), taken.allSatisfy({ distance($0, w) >= minDistance }) {
                taken.append(w.uppercased())
                continue
            }
            let free = pool.filter { !taken.contains($0) }
            let candidates = free.isEmpty ? pool : free
            let best = candidates.max { a, b in
                (taken.map { distance($0, a) }.min() ?? 360) < (taken.map { distance($0, b) }.min() ?? 360)
            }
            taken.append(best ?? pool[taken.count % pool.count])
        }
        return taken
    }
}

/// The newest stretch of the live pitch lines, sent to remote screens (Apple TV, tablets).
/// Points are `[time, midi, onTarget (0 or 1)]` to keep the frames small; each frame repeats
/// the last few tenths of a second so a lost frame leaves no gap.
public struct LivePitchFrame: Codable, Sendable, Hashable {
    public struct Voice: Codable, Sendable, Hashable {
        public var id: String
        public var name: String
        public var emoji: String?
        public var colorHex: String
        public var points: [[Double]]
        public var score: Int?

        public init(id: String, name: String, emoji: String? = nil, colorHex: String, points: [[Double]], score: Int? = nil) {
            self.id = id
            self.name = name
            self.emoji = emoji
            self.colorHex = colorHex
            self.points = points
            self.score = score
        }
    }

    /// The main line (the lead singer, or everyone mixed).
    public var points: [[Double]]
    public var score: Int?
    /// One line per singer while several mics sing; empty otherwise.
    public var voices: [Voice]

    public init(points: [[Double]], score: Int?, voices: [Voice] = []) {
        self.points = points
        self.score = score
        self.voices = voices
    }

    public static func pack(_ pts: some Sequence<LivePitchPoint>) -> [[Double]] {
        pts.map { [($0.time * 1000).rounded() / 1000, Double((($0.midi * 100).rounded() / 100)), $0.onTarget ? 1 : 0] }
    }

    public static func unpack(_ raw: [[Double]]) -> [LivePitchPoint] {
        raw.compactMap { r in r.count >= 2 ? LivePitchPoint(time: r[0], midi: Float(r[1]), onTarget: r.count > 2 && r[2] > 0.5) : nil }
    }

    /// The frame for the lines as they stand at `time`, with only the last `window` seconds of points.
    public static func frame(points: [LivePitchPoint], score: Int?, voices: [LiveVoice], window: TimeInterval = 0.4) -> LivePitchFrame {
        let latest = max(points.last?.time ?? 0, voices.compactMap { $0.points.last?.time }.max() ?? 0)
        let recent = { (p: [LivePitchPoint]) in pack(p.filter { $0.time > latest - window }) }
        return LivePitchFrame(points: recent(points), score: score, voices: voices.map {
            Voice(id: $0.id, name: $0.name, emoji: $0.emoji, colorHex: $0.colorHex, points: recent($0.points), score: $0.score)
        })
    }
}

/// Rebuilds the live lines on a remote screen from the frames the Mac sends.
public struct LivePitchBuffer: Sendable {
    public private(set) var points: [LivePitchPoint] = []
    public private(set) var score: Int?
    public private(set) var voices: [LiveVoice] = []
    /// Seconds of line kept behind the newest point.
    public var keep: TimeInterval = 6

    public init() {}

    /// Replaces what overlaps the new points (or comes after them, as when a song starts over) and keeps the rest.
    public static func merge(_ old: [LivePitchPoint], _ new: [LivePitchPoint], keep: TimeInterval) -> [LivePitchPoint] {
        guard let first = new.first, let last = new.last else { return old }
        return (old.filter { $0.time < first.time && $0.time > last.time - keep }) + new
    }

    public mutating func apply(_ f: LivePitchFrame) {
        points = Self.merge(points, LivePitchFrame.unpack(f.points), keep: keep)
        score = f.score
        voices = f.voices.map { v in
            let old = voices.first { $0.id == v.id }?.points ?? []
            return LiveVoice(id: v.id, name: v.name, emoji: v.emoji, colorHex: v.colorHex,
                             points: Self.merge(old, LivePitchFrame.unpack(v.points), keep: keep), score: v.score)
        }
    }

    public mutating func reset() { self = LivePitchBuffer() }
}
