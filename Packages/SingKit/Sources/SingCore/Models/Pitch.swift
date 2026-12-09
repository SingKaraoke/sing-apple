import Foundation

/// A straight piece of the melody: flat when `endMidi` is nil, a slide (diagonal) otherwise.
public struct PitchNote: Codable, Sendable, Hashable {
    public var start: TimeInterval
    public var end: TimeInterval
    public var midi: Float
    public var endMidi: Float?
    /// No melody was heard here: the note is borrowed from the neighbouring words, as a hint of when to sing.
    public var guess: Bool?

    public init(start: TimeInterval, end: TimeInterval, midi: Float, endMidi: Float? = nil, guess: Bool? = nil) {
        self.start = start
        self.end = end
        self.midi = midi
        self.endMidi = endMidi
        self.guess = guess
    }

    public var finalMidi: Float { endMidi ?? midi }

    public func midi(at t: TimeInterval) -> Float {
        guard let e = endMidi, end > start else { return midi }
        let f = Float(max(0, min(1, (t - start) / (end - start))))
        return midi + (e - midi) * f
    }
}

/// The reference melody of a song, extracted once from the separated vocals.
public struct PitchTrack: Codable, Sendable, Hashable {
    public var version: Int
    public var notes: [PitchNote]
    public var low: Float
    public var high: Float
    /// Fingerprint of the lyric timing the melody was cleaned with; a new timing means a new extraction.
    public var lyricsKey: String?

    /// 3: shorter syllables kept, quieter singing kept, lyric offset applied.
    public static let currentVersion = 3

    /// A stable fingerprint of the words' timing (10 ms steps).
    public static func lyricsKey(_ lyrics: Lyrics?) -> String? {
        guard let lyrics, lyrics.kind >= .word else { return nil }
        var h: UInt64 = 1469598103934665603
        for seg in lyrics.lines.flatMap(\.segments) {
            for v in [Int64((seg.start * 100).rounded()), Int64((seg.end * 100).rounded())] {
                h = (h ^ UInt64(bitPattern: v)) &* 1099511628211
            }
        }
        return String(h, radix: 36)
    }

    public init(version: Int = 1, notes: [PitchNote]) {
        self.version = version
        self.notes = notes
        let sorted = (notes.map(\.midi) + notes.compactMap(\.endMidi)).sorted()
        low = sorted.isEmpty ? 48 : sorted[Int(Double(sorted.count - 1) * 0.03)] - 2
        high = sorted.isEmpty ? 72 : sorted[Int(Double(sorted.count - 1) * 0.97)] + 2
    }

    public func note(at t: TimeInterval) -> PitchNote? {
        var lo = 0, hi = notes.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if notes[mid].end < t { lo = mid + 1 } else if notes[mid].start > t { hi = mid - 1 } else { return notes[mid] }
        }
        return nil
    }

    /// The melody's pitch at a time, following slides.
    public func target(at t: TimeInterval) -> Float? { note(at: t)?.midi(at: t) }

    public func notes(in range: ClosedRange<TimeInterval>) -> ArraySlice<PitchNote> {
        var lo = 0, hi = notes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if notes[mid].end < range.lowerBound { lo = mid + 1 } else { hi = mid }
        }
        var end = lo
        while end < notes.count, notes[end].start <= range.upperBound { end += 1 }
        return notes[lo..<end]
    }

    /// The display version for word-timed lyrics: one bar per sung syllable, at the pitch heard there,
    /// so every word on screen has its note and its start is where to come in. Long syllables that move
    /// keep their shape. Syllables where no melody was heard borrow their neighbours' note, marked `guess`.
    public func aligned(to lyrics: Lyrics) -> PitchTrack {
        let syllables = lyrics.lines.flatMap(\.segments).filter { seg in
            seg.end - seg.start >= 0.05 && seg.text.contains { $0.isLetter || $0.isNumber }
        }
        var bars: [[PitchNote]?] = []
        for seg in syllables {
            var pieces: [PitchNote] = []
            for n in notes(in: seg.start...seg.end) {
                let a = max(n.start, seg.start), b = min(n.end, seg.end)
                guard b - a >= 0.03 else { continue }
                let m0 = n.midi(at: a), m1 = n.midi(at: b)
                let piece = abs(m1 - m0) >= 1.5 ? PitchNote(start: a, end: b, midi: m0, endMidi: m1) : PitchNote(start: a, end: b, midi: (m0 + m1) / 2)
                if let last = pieces.last, last.endMidi == nil, piece.endMidi == nil, abs(last.midi - piece.midi) < 1, a - last.end < 0.12 {
                    let w0 = last.end - last.start, w1 = b - a
                    pieces[pieces.count - 1] = PitchNote(start: last.start, end: b, midi: Float((Double(last.midi) * w0 + Double(piece.midi) * w1) / (w0 + w1)))
                } else {
                    pieces.append(piece)
                }
            }
            let heard = pieces.reduce(0) { $0 + $1.end - $1.start }
            let length = seg.end - seg.start
            guard heard >= min(0.08, length * 0.25) else { bars.append(nil); continue }
            if pieces.count > 1 { pieces = pieces.filter { $0.end - $0.start >= 0.07 } }
            if pieces.isEmpty { bars.append(nil); continue }
            // The bar covers the whole syllable: the first piece starts with it, gaps are bridged.
            pieces[0].start = seg.start
            for k in 0..<(pieces.count - 1) { pieces[k].end = pieces[k + 1].start }
            pieces[pieces.count - 1].end = seg.end
            for k in pieces.indices where pieces[k].endMidi == nil { pieces[k].midi = pieces[k].midi.rounded() }
            bars.append(pieces)
        }
        // A syllable an octave away from both neighbours is a tracker slip: bring it back.
        for i in bars.indices {
            guard let cur = bars[i] else { continue }
            let prev = bars[..<i].last { $0 != nil }??.last?.finalMidi
            let next = bars[(i + 1)...].first { $0 != nil }??.first?.midi
            guard let ref = prev ?? next, let m = cur.first?.midi, abs(m - ref) > 8, next.map({ abs(m - $0) > 8 }) ?? true else { continue }
            bars[i] = cur.map { n in
                var n = n
                n.midi = Self.foldOctave(n.midi, toward: ref)
                n.endMidi = n.endMidi.map { Self.foldOctave($0, toward: ref) }
                return n
            }
        }
        var out: [PitchNote] = []
        for (i, seg) in syllables.enumerated() {
            var pieces: [PitchNote]
            if let b = bars[i] {
                pieces = b
            } else {
                // Borrow the closest heard note within a few seconds; without one, leave the word bare.
                let before = (0..<i).reversed().first { bars[$0] != nil && seg.start - syllables[$0].end < 4 }
                let after = ((i + 1)..<syllables.count).first { bars[$0] != nil && syllables[$0].start - seg.end < 4 }
                let src = [before, after].compactMap { $0 }.min { a, b in
                    abs(syllables[a].start - seg.start) < abs(syllables[b].start - seg.start)
                }
                guard let src, let m = (src < i ? bars[src]?.last?.finalMidi : bars[src]?.first?.midi) else { continue }
                pieces = [PitchNote(start: seg.start, end: seg.end, midi: m.rounded(), guess: true)]
            }
            // A small break between syllables shows where each one starts.
            if let nextStart = i + 1 < syllables.count ? syllables[i + 1].start : nil, nextStart - seg.end < 0.05 {
                let cut = min(0.05, (seg.end - seg.start) * 0.15)
                pieces[pieces.count - 1].end = max(pieces[pieces.count - 1].start + 0.02, pieces[pieces.count - 1].end - cut)
            }
            out.append(contentsOf: pieces)
        }
        var t = PitchTrack(version: version, notes: out.sorted { $0.start < $1.start })
        t.low = low
        t.high = high
        t.lyricsKey = lyricsKey
        return t
    }

    /// The TV version of a syllable track: a few syllables in a row share one bar, flat or sloped, that follows
    /// the melody's trend instead of every syllable. Notes far off their neighbours (tracker slips) are pulled back first.
    public func trend(maxNotes: Int = 4, tolerance: Float = 1.6, phraseGap: TimeInterval = 0.35) -> PitchTrack {
        var src = notes
        for i in src.indices {
            let around = src[max(0, i - 3)...min(src.count - 1, i + 3)].enumerated().filter { $0.offset != min(i, 3) }.map { ($0.element.midi + $0.element.finalMidi) / 2 }.sorted()
            guard around.count >= 2 else { continue }
            let median = around[around.count / 2]
            let mid = (src[i].midi + src[i].finalMidi) / 2
            guard abs(mid - median) > 6 else { continue }
            var shift = Self.foldOctave(mid, toward: median) - mid
            if abs(mid + shift - median) > 6 { shift = median - mid }
            src[i].midi += shift
            src[i].endMidi = src[i].endMidi.map { $0 + shift }
        }
        func fit(_ g: [PitchNote]) -> (a: Float, b: Float, worst: Float) {
            var sw = 0.0, st = 0.0, sm = 0.0, stt = 0.0, stm = 0.0
            for n in g {
                let w = max(n.end - n.start, 0.02), t = (n.start + n.end) / 2, m = Double(n.midi + n.finalMidi) / 2
                sw += w; st += w * t; sm += w * m; stt += w * t * t; stm += w * t * m
            }
            let den = sw * stt - st * st
            let b = abs(den) < 1e-9 ? 0 : (sw * stm - st * sm) / den
            let a = (sm - b * st) / sw
            let worst = g.map { n -> Float in
                let t = (n.start + n.end) / 2
                return abs(Float(a + b * t) - (n.midi + n.finalMidi) / 2)
            }.max() ?? 0
            return (Float(a), Float(b), worst)
        }
        var groups: [[PitchNote]] = []
        for n in src {
            if var g = groups.last, let last = g.last, n.start - last.end < phraseGap, (last.guess ?? false) == (n.guess ?? false), g.count < maxNotes {
                g.append(n)
                if fit(g).worst <= tolerance {
                    groups[groups.count - 1] = g
                    continue
                }
            }
            groups.append([n])
        }
        var out: [PitchNote] = []
        for g in groups {
            let start = g[0].start, end = g[g.count - 1].end
            let f = fit(g)
            let m0 = f.a + f.b * Float(start), m1 = f.a + f.b * Float(end)
            if g.count > 1, abs(m1 - m0) >= 1.5 {
                out.append(PitchNote(start: start, end: end, midi: m0, endMidi: m1, guess: g[0].guess))
            } else {
                out.append(PitchNote(start: start, end: end, midi: ((m0 + m1) / 2).rounded(), guess: g[0].guess))
            }
        }
        var t = PitchTrack(version: version, notes: out)
        t.low = low
        t.high = high
        t.lyricsKey = lyricsKey
        return t
    }

    /// A calmer version for display: close notes merge into longer bars that follow the melody's trend.
    public func simplified(maxGap: TimeInterval = 0.3, tolerance: Float = 2.5, minLength: TimeInterval = 0.45) -> PitchTrack {
        var merged: [PitchNote] = []
        var weight: [Double] = []
        for n in notes {
            let d = n.end - n.start
            if let last = merged.last, n.start - last.end <= maxGap, abs(n.midi - last.midi) <= tolerance {
                let w = weight[weight.count - 1]
                let m = Float((Double(last.midi) * w + Double(n.midi) * d) / (w + d))
                merged[merged.count - 1] = PitchNote(start: last.start, end: n.end, midi: m)
                weight[weight.count - 1] = w + d
            } else {
                merged.append(n)
                weight.append(d)
            }
        }
        let kept = merged.filter { $0.end - $0.start >= minLength }.map { PitchNote(start: $0.start, end: $0.end, midi: $0.midi.rounded()) }
        var out = PitchTrack(version: version, notes: kept)
        out.low = low
        out.high = high
        return out
    }

    /// The display version of a detailed contour: each phrase is averaged over ~0.35 s windows,
    /// then reduced to a few flat notes and slides so it shows the shape, not every syllable.
    public func coarse(window: TimeInterval = 0.35, epsilon: Float = 1.1, minPhrase: TimeInterval = 0.3) -> PitchTrack {
        var phrases: [[PitchNote]] = []
        for n in notes {
            if let last = phrases.last?.last, n.start - last.end < 0.2 { phrases[phrases.count - 1].append(n) } else { phrases.append([n]) }
        }
        var out: [PitchNote] = []
        for ph in phrases {
            let start = ph[0].start, end = ph[ph.count - 1].end
            guard end - start >= minPhrase else { continue }
            var pts: [(Double, Float)] = []
            var t = start
            while t < end {
                let w = min(window, end - t)
                var samples: [Float] = []
                var u = t
                while u < t + w {
                    if let n = ph.first(where: { $0.start <= u && $0.end >= u }) { samples.append(n.midi(at: u)) }
                    u += 0.02
                }
                if !samples.isEmpty {
                    samples.sort()
                    pts.append((t + w / 2, samples[samples.count / 2]))
                }
                t += w
            }
            guard pts.count >= 1 else { continue }
            if pts.count == 1 {
                out.append(PitchNote(start: start, end: end, midi: pts[0].1.rounded()))
                continue
            }
            pts[0].0 = start
            pts[pts.count - 1].0 = end
            let kept = Self.rdp(pts, epsilon: epsilon)
            for k in 0..<(kept.count - 1) {
                let a = kept[k], b = kept[k + 1]
                let flat = abs(b.1 - a.1) < 0.8
                let m = flat ? ((a.1 + b.1) / 2).rounded() : a.1
                out.append(PitchNote(start: a.0, end: b.0, midi: m, endMidi: flat ? nil : b.1))
            }
        }
        var t = PitchTrack(version: version, notes: out)
        t.low = low
        t.high = high
        return t
    }

    static func rdp(_ pts: [(Double, Float)], epsilon: Float) -> [(Double, Float)] {
        guard pts.count > 2 else { return pts }
        let a = pts[0], b = pts[pts.count - 1]
        var maxD: Float = 0
        var idx = 0
        for i in 1..<(pts.count - 1) {
            let f = Float((pts[i].0 - a.0) / max(b.0 - a.0, 1e-6))
            let d = abs(pts[i].1 - (a.1 + (b.1 - a.1) * f))
            if d > maxD { maxD = d; idx = i }
        }
        guard maxD > epsilon else { return [a, b] }
        return Array(rdp(Array(pts[0...idx]), epsilon: epsilon).dropLast()) + rdp(Array(pts[idx...]), epsilon: epsilon)
    }

    /// Octave-tolerant: moves a sung pitch by whole octaves to the octave closest to the target.
    public static func foldOctave(_ sung: Float, toward target: Float) -> Float {
        var s = sung
        while s - target > 6 { s -= 12 }
        while target - s > 6 { s += 12 }
        return s
    }
}

public struct LivePitchPoint: Sendable, Hashable {
    public var time: TimeInterval
    public var midi: Float
    public var onTarget: Bool

    public init(time: TimeInterval, midi: Float, onTarget: Bool) {
        self.time = time
        self.midi = midi
        self.onTarget = onTarget
    }
}
