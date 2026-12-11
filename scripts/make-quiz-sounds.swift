// Synthesizes the sounds of the "La Suite !" lyrics quiz: an original theme, a board loop, a suspense loop and short stings.
// Usage: swift scripts/make-quiz-sounds.swift <output folder>, then convert each wav to caf with afconvert.
import AVFoundation
import Foundation

let sr = 44100.0
let bpm = 124.0
let beat = 60 / bpm

func midiHz(_ n: Double) -> Double { 440 * pow(2, (n - 69) / 12) }

struct Track {
    var l: [Float]
    var r: [Float]
    let wrap: Bool
    init(seconds: Double, wrap: Bool) {
        let n = Int(seconds * sr)
        l = .init(repeating: 0, count: n)
        r = .init(repeating: 0, count: n)
        self.wrap = wrap
    }
    var count: Int { l.count }
    mutating func add(_ i: Int, _ v: Double, pan: Double = 0) {
        var j = i
        if j >= count { guard wrap else { return }; j %= count }
        guard j >= 0 else { return }
        l[j] += Float(v * (1 - max(0, pan)))
        r[j] += Float(v * (1 + min(0, pan)))
    }
}

var seed: UInt64 = 0x5eed
func noise() -> Double {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Double(Int64(bitPattern: seed >> 11) % 2_000_000) / 1_000_000 - 1
}

/// Bright detuned saw with a closing low-pass: the "brass" of the jingle.
func brass(_ t: inout Track, at: Double, note: Double, dur: Double, amp: Double, pan: Double = 0) {
    let start = Int(at * sr), len = Int((dur + 0.35) * sr)
    var lp = 0.0
    for k in 0..<len {
        let x = Double(k) / sr
        let attack = min(1, x / 0.012)
        let release = x > dur ? exp(-(x - dur) * 12) : 1
        let env = attack * release * (0.75 + 0.25 * exp(-x * 5))
        var s = 0.0
        for d in [-0.07, 0.0, 0.07] {
            let ph = (x * midiHz(note + d)).truncatingRemainder(dividingBy: 1)
            s += 2 * ph - 1
        }
        let cutoff = 900 + 5200 * exp(-x * 4)
        let a = 1 - exp(-2 * .pi * cutoff / sr)
        lp += a * (s / 3 - lp)
        t.add(start + k, lp * env * amp, pan: pan)
    }
}

/// Electric-piano chord tone: sine with a soft bell partial.
func keys(_ t: inout Track, at: Double, note: Double, dur: Double, amp: Double, pan: Double = 0) {
    let start = Int(at * sr), len = Int((dur + 0.6) * sr)
    let f = midiHz(note)
    for k in 0..<len {
        let x = Double(k) / sr
        let env = min(1, x / 0.006) * exp(-x * 2.2) * (x > dur ? exp(-(x - dur) * 7) : 1)
        let s = sin(2 * .pi * f * x) + 0.28 * sin(2 * .pi * f * 2 * x) * exp(-x * 6) + 0.1 * sin(2 * .pi * f * 3.01 * x) * exp(-x * 9)
        t.add(start + k, s * env * amp, pan: pan)
    }
}

func bass(_ t: inout Track, at: Double, note: Double, dur: Double, amp: Double) {
    let start = Int(at * sr), len = Int((dur + 0.1) * sr)
    let f = midiHz(note)
    for k in 0..<len {
        let x = Double(k) / sr
        let env = min(1, x / 0.01) * (x > dur ? exp(-(x - dur) * 30) : 1) * (0.7 + 0.3 * exp(-x * 4))
        let s = sin(2 * .pi * f * x) + 0.25 * sin(2 * .pi * 2 * f * x)
        t.add(start + k, s * env * amp)
    }
}

func kick(_ t: inout Track, at: Double, amp: Double) {
    let start = Int(at * sr)
    var ph = 0.0
    for k in 0..<Int(0.35 * sr) {
        let x = Double(k) / sr
        ph += (48 + 110 * exp(-x * 30)) / sr
        t.add(start + k, sin(2 * .pi * ph) * exp(-x * 9) * amp)
    }
}

func snare(_ t: inout Track, at: Double, amp: Double, decay: Double = 18) {
    let start = Int(at * sr)
    var hp = 0.0, prev = 0.0
    for k in 0..<Int(0.3 * sr) {
        let x = Double(k) / sr
        let n = noise()
        hp = 0.6 * (hp + n - prev); prev = n
        let tone = sin(2 * .pi * 190 * x) * exp(-x * 25)
        t.add(start + k, (hp * 0.8 + tone * 0.5) * exp(-x * decay) * amp)
    }
}

func hat(_ t: inout Track, at: Double, amp: Double, pan: Double = 0.3) {
    let start = Int(at * sr)
    var hp = 0.0, prev = 0.0
    for k in 0..<Int(0.08 * sr) {
        let x = Double(k) / sr
        let n = noise()
        hp = 0.3 * (hp + n - prev); prev = n
        t.add(start + k, hp * exp(-x * 60) * amp, pan: pan)
    }
}

func cymbal(_ t: inout Track, at: Double, amp: Double) {
    let start = Int(at * sr)
    var hp = 0.0, prev = 0.0
    for k in 0..<Int(2.2 * sr) {
        let x = Double(k) / sr
        let n = noise()
        hp = 0.45 * (hp + n - prev); prev = n
        t.add(start + k, hp * exp(-x * 2.2) * amp, pan: k % 2 == 0 ? 0.3 : -0.3)
    }
}

/// Short Schroeder-style room so the synths sound less dry.
func room(_ t: inout Track, mix: Double) {
    let delays = [1557, 1617, 1491, 1422].map { $0 }
    for (ch, src) in [t.l, t.r].enumerated() {
        var out = src
        for (i, d) in delays.enumerated() {
            var buf = [Double](repeating: 0, count: d)
            var idx = 0
            for k in 0..<src.count {
                let y = buf[idx]
                buf[idx] = Double(src[k]) + y * 0.78
                idx = (idx + 1) % d
                out[k] += Float(y * mix / Double(delays.count) * (i % 2 == ch ? 1 : 0.8))
            }
        }
        if ch == 0 { t.l = out } else { t.r = out }
    }
}

func normalize(_ t: inout Track, peak: Double) {
    let m = max(t.l.map(abs).max() ?? 1, t.r.map(abs).max() ?? 1)
    let g = Float(peak) / max(m, 1e-6)
    for i in 0..<t.count { t.l[i] = tanh(t.l[i] * g * 1.1) / tanh(1.1); t.r[i] = tanh(t.r[i] * g * 1.1) / tanh(1.1) }
}

func write(_ t: Track, to url: URL) throws {
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(t.count))!
    buf.frameLength = AVAudioFrameCount(t.count)
    for i in 0..<t.count { buf.floatChannelData![0][i] = t.l[i]; buf.floatChannelData![1][i] = t.r[i] }
    let file = try AVAudioFile(forWriting: url, settings: fmt.settings)
    try file.write(from: buf)
}

/// Sustained detuned saw with a slow attack, for pads and drones.
func pad(_ t: inout Track, at: Double, note: Double, dur: Double, amp: Double, cutoff: Double = 1400, attack: Double = 0.4, pan: Double = 0, tremolo: Double = 0) {
    let start = Int(at * sr), len = Int((dur + 0.6) * sr)
    var lp = 0.0
    let a = 1 - exp(-2 * .pi * cutoff / sr)
    for k in 0..<len {
        let x = Double(k) / sr
        let env = min(1, x / attack) * (x > dur ? exp(-(x - dur) * 6) : 1)
        var s = 0.0
        for d in [-0.1, 0.0, 0.1] {
            let ph = (x * midiHz(note + d)).truncatingRemainder(dividingBy: 1)
            s += 2 * ph - 1
        }
        lp += a * (s / 3 - lp)
        let trem = tremolo > 0 ? 0.65 + 0.35 * sin(2 * .pi * tremolo * x) : 1
        t.add(start + k, lp * env * amp * trem, pan: pan)
    }
}

/// A drone whose frequency is nudged to a whole number of cycles over the loop, so the loop has no seam.
func drone(_ t: inout Track, note: Double, amp: Double, cutoff: Double, tremolo: Double = 0, pan: Double = 0) {
    let n = t.count
    let length = Double(n) / sr
    var lp = 0.0
    let a = 1 - exp(-2 * .pi * cutoff / sr)
    let fs = [-0.08, 0.0, 0.08].map { (midiHz(note + $0) * length).rounded() / length }
    let tf = tremolo > 0 ? (tremolo * length).rounded() / length : 0
    for k in 0..<(n + Int(0.2 * sr)) {
        let x = Double(k) / sr
        var s = 0.0
        for f in fs { s += 2 * (x * f).truncatingRemainder(dividingBy: 1) - 1 }
        lp += a * (s / 3 - lp)
        guard k >= Int(0.2 * sr) else { continue }
        let y = Double(k - Int(0.2 * sr)) / sr
        let trem = tf > 0 ? 0.6 + 0.4 * sin(2 * .pi * tf * y) : 1
        t.add(k - Int(0.2 * sr), lp * amp * trem, pan: pan)
    }
}

/// A muted trombone-like note that bends down and wobbles, for the "not quite" sting.
func wah(_ t: inout Track, at: Double, note: Double, dur: Double, amp: Double, bend: Double = -0.3, vibrato: Double = 0) {
    let start = Int(at * sr), len = Int((dur + 0.25) * sr)
    var lp = 0.0, ph = 0.0
    for k in 0..<len {
        let x = Double(k) / sr
        let env = min(1, x / 0.03) * (x > dur ? exp(-(x - dur) * 14) : 1)
        let n = note + bend * min(1, x / dur) + vibrato * sin(2 * .pi * 5.5 * x) * min(1, x / 0.3)
        ph += midiHz(n) / sr
        let s = 2 * ph.truncatingRemainder(dividingBy: 1) - 1
        let cutoff = 500 + 1300 * (0.5 + 0.5 * sin(2 * .pi * 3 * x - .pi / 2))
        let a = 1 - exp(-2 * .pi * cutoff / sr)
        lp += a * (s - lp)
        t.add(start + k, lp * env * amp)
    }
}

func reverseSwell(_ t: inout Track, endAt: Double, length: Double, amp: Double) {
    let start = Int((endAt - length) * sr), len = Int(length * sr)
    var hp = 0.0, prev = 0.0
    for k in 0..<len {
        let x = Double(k) / Double(len)
        let n = noise()
        hp = 0.5 * (hp + n - prev); prev = n
        t.add(start + k, hp * pow(x, 2.5) * amp, pan: k % 2 == 0 ? 0.25 : -0.25)
    }
}

func click(_ t: inout Track, at: Double, amp: Double) {
    let start = Int(at * sr)
    var hp = 0.0, prev = 0.0
    for k in 0..<Int(0.2 * sr) {
        let x = Double(k) / sr
        let n = noise()
        hp = 0.2 * (hp + n - prev); prev = n
        let ring = sin(2 * .pi * 2230 * x) * 0.6 + sin(2 * .pi * 3410 * x) * 0.4
        t.add(start + k, (hp * exp(-x * 220) + ring * exp(-x * 38) * 0.5) * amp)
    }
}

func fadeOut(_ t: inout Track, seconds: Double) {
    let n = min(t.count, Int(seconds * sr))
    for k in 0..<n {
        let g = Float(Double(n - k) / Double(n))
        t.l[t.count - n + k] *= g; t.r[t.count - n + k] *= g
    }
}

let qBpm = 128.0
let qb = 60 / qBpm
let e8 = qb / 2

/// Disco bass in octaves on eighths.
func octaveBass(_ t: inout Track, at: Double, root: Double, beats: Int, amp: Double) {
    for i in 0..<(beats * 2) {
        bass(&t, at: at + Double(i) * e8, note: root + (i % 2 == 0 ? 0 : 12), dur: e8 * 0.7, amp: amp * (i % 2 == 0 ? 1 : 0.7))
    }
}

func groove(_ t: inout Track, at: Double, beats: Int, amp: Double) {
    for i in 0..<beats {
        let b0 = at + Double(i) * qb
        kick(&t, at: b0, amp: 0.6 * amp)
        if i % 2 == 1 { snare(&t, at: b0, amp: 0.22 * amp, decay: 20) }
        hat(&t, at: b0 + e8, amp: 0.2 * amp)
        hat(&t, at: b0, amp: 0.07 * amp, pan: -0.3)
    }
}

func stab(_ t: inout Track, at: Double, notes: [Double], amp: Double, dur: Double = qb * 0.35) {
    for (i, n) in notes.enumerated() { keys(&t, at: at, note: n, dur: dur, amp: amp, pan: Double(i - notes.count / 2) * 0.2) }
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")

// MARK: Theme: a snare pickup, a two-bar brass hook ("chan-tez la sui-te") answered a step lower, three stabs and a big F major chord.
do {
    var t = Track(seconds: 7.6, wrap: false)
    let s16 = qb / 4
    reverseSwell(&t, endAt: qb, length: 1.0, amp: 0.25)
    for i in 0..<4 { snare(&t, at: Double(i) * s16, amp: 0.1 + 0.06 * Double(i), decay: 24) }
    let b1 = qb, b2 = b1 + 4 * qb, b3 = b2 + 4 * qb
    let hook1: [(Double, Double, Double)] = [(0, 72, 0.9), (1, 74, 0.9), (2, 77, 0.9), (3, 81, 0.9), (4, 79, 3.2)]
    let hook2: [(Double, Double, Double)] = [(0, 81, 0.9), (1, 79, 0.9), (2, 77, 0.9), (3, 74, 0.9), (4, 77, 3.2)]
    for (start, hook) in [(b1, hook1), (b2, hook2)] {
        for (i, n, len) in hook {
            brass(&t, at: start + i * e8, note: n, dur: len * e8, amp: 0.3, pan: -0.1)
            brass(&t, at: start + i * e8, note: n - 12, dur: len * e8, amp: 0.14, pan: 0.15)
        }
    }
    groove(&t, at: b1, beats: 8, amp: 1)
    octaveBass(&t, at: b1, root: 41, beats: 2, amp: 0.38)
    octaveBass(&t, at: b1 + 2 * qb, root: 36, beats: 2, amp: 0.38)
    octaveBass(&t, at: b2, root: 46, beats: 2, amp: 0.38)
    octaveBass(&t, at: b2 + 2 * qb, root: 41, beats: 2, amp: 0.38)
    for (bar, chord) in [(b1, [65.0, 69, 72]), (b1 + 2 * qb, [64.0, 67, 70]), (b2, [65.0, 70, 74]), (b2 + 2 * qb, [65.0, 69, 72])] {
        stab(&t, at: bar + e8, notes: chord, amp: 0.09)
        stab(&t, at: bar + qb + e8, notes: chord, amp: 0.09)
    }
    let tags: [(Double, [Double], Double)] = [(0, [62, 65, 70, 74], 34), (0.75, [64, 67, 72, 76], 36)]
    for (off, chord, root) in tags {
        for n in chord { brass(&t, at: b3 + off * qb, note: n, dur: qb * 0.45, amp: 0.2) }
        kick(&t, at: b3 + off * qb, amp: 0.7); snare(&t, at: b3 + off * qb, amp: 0.35)
        bass(&t, at: b3 + off * qb, note: root, dur: qb * 0.5, amp: 0.45)
    }
    let hit = b3 + 1.5 * qb
    for (i, n) in [53.0, 60, 65, 69, 72, 77, 81].enumerated() { brass(&t, at: hit, note: n, dur: 2.2, amp: 0.16, pan: Double(i - 3) * 0.12) }
    for (i, n) in [77.0, 81, 84, 89, 93].enumerated() { keys(&t, at: hit + 0.12 + Double(i) * 0.07, note: n, dur: 0.8, amp: 0.08, pan: Double(i - 2) * 0.2) }
    kick(&t, at: hit, amp: 0.9); snare(&t, at: hit, amp: 0.45, decay: 10); cymbal(&t, at: hit, amp: 0.38)
    bass(&t, at: hit, note: 29, dur: 2.0, amp: 0.5)
    room(&t, mix: 0.22)
    normalize(&t, peak: 0.89)
    fadeOut(&t, seconds: 0.4)
    try write(t, to: out.appendingPathComponent("quiz-theme.wav"))
}

// MARK: Board loop: eight light bars of F, Dm, Bb, C under the theme choice; the hook comes back softly every four bars.
do {
    let bar = 4 * qb
    var t = Track(seconds: bar * 8, wrap: true)
    let chords: [(Double, [Double])] = [(41, [65, 69, 72]), (38, [65, 69, 74]), (46, [65, 70, 74]), (36, [64, 67, 72])]
    for i in 0..<8 {
        let (root, tones) = chords[i / 2]
        let t0 = Double(i) * bar
        octaveBass(&t, at: t0, root: root, beats: 4, amp: 0.3)
        groove(&t, at: t0, beats: 4, amp: 0.7)
        for s in [0.5, 1.5, 2.5, 3.5] { stab(&t, at: t0 + s * qb, notes: tones, amp: 0.07) }
        if i % 4 == 3 {
            for (k, n) in [72.0, 74, 77, 81].enumerated() { keys(&t, at: t0 + 2 * qb + Double(k) * e8, note: n + 12, dur: e8 * 0.8, amp: 0.06, pan: 0.3) }
        }
    }
    room(&t, mix: 0.18)
    normalize(&t, peak: 0.55)
    try write(t, to: out.appendingPathComponent("quiz-board.wav"))
}

// MARK: Suspense loop: a low drone with a trembling minor second over a slow double heartbeat.
do {
    let hb = 60.0 / 72
    var t = Track(seconds: hb * 8, wrap: true)
    drone(&t, note: 38, amp: 0.22, cutoff: 420)
    drone(&t, note: 45, amp: 0.12, cutoff: 600, pan: -0.2)
    drone(&t, note: 63, amp: 0.05, cutoff: 1500, tremolo: 6, pan: 0.3)
    drone(&t, note: 62, amp: 0.05, cutoff: 1500, tremolo: 6, pan: -0.3)
    for i in 0..<8 {
        let b0 = Double(i) * hb
        kick(&t, at: b0, amp: 0.55)
        kick(&t, at: b0 + 0.2, amp: 0.32)
        hat(&t, at: b0 + hb / 2, amp: 0.05, pan: 0.1)
    }
    room(&t, mix: 0.25)
    normalize(&t, peak: 0.6)
    try write(t, to: out.appendingPathComponent("quiz-suspense.wav"))
}

// MARK: Stop: a reverse swell into a single low hit, when the music stops and the blanks appear.
do {
    var t = Track(seconds: 2.2, wrap: false)
    reverseSwell(&t, endAt: 0.9, length: 0.9, amp: 0.3)
    kick(&t, at: 0.9, amp: 0.9)
    for n in [41.0, 53, 60, 65] { brass(&t, at: 0.9, note: n, dur: 0.25, amp: 0.2) }
    cymbal(&t, at: 0.9, amp: 0.2)
    room(&t, mix: 0.3)
    normalize(&t, peak: 0.8)
    fadeOut(&t, seconds: 0.3)
    try write(t, to: out.appendingPathComponent("quiz-stop.wav"))
}

// MARK: Lock: a firm metallic clack and a low thud when the answer is locked in.
do {
    var t = Track(seconds: 0.9, wrap: false)
    click(&t, at: 0, amp: 0.7)
    kick(&t, at: 0.01, amp: 0.8)
    keys(&t, at: 0.02, note: 77, dur: 0.15, amp: 0.15)
    keys(&t, at: 0.02, note: 84, dur: 0.15, amp: 0.1)
    room(&t, mix: 0.2)
    normalize(&t, peak: 0.8)
    try write(t, to: out.appendingPathComponent("quiz-lock.wav"))
}

// MARK: Word verdicts during the reveal.
do {
    var r = Track(seconds: 0.9, wrap: false)
    keys(&r, at: 0, note: 84, dur: 0.08, amp: 0.3)
    keys(&r, at: 0.07, note: 91, dur: 0.3, amp: 0.3)
    room(&r, mix: 0.25)
    normalize(&r, peak: 0.7)
    try write(r, to: out.appendingPathComponent("quiz-word-right.wav"))

    // A short low "bonk": two detuned square-ish tones (E2 and F2) under a ~900 Hz low-pass, with a soft thud.
    var w = Track(seconds: 0.6, wrap: false)
    var lp1 = 0.0, lp2 = 0.0
    for k in 0..<Int(0.28 * sr) {
        let x = Double(k) / sr
        let env = min(1, x / 0.004) * exp(-x * 9)
        var sq = 0.0
        for n in [40.0, 41.0] {
            let ph = (x * midiHz(n)).truncatingRemainder(dividingBy: 1)
            sq += tanh(sin(2 * .pi * ph) * 3)
        }
        let a = 1 - exp(-2 * .pi * 900 / sr)
        lp1 += a * (sq / 2 - lp1)
        lp2 += a * (lp1 - lp2)
        let thud = sin(2 * .pi * 55 * x * (1 + 0.6 * exp(-x * 30))) * exp(-x * 22)
        w.add(k, (lp2 * 0.55 + thud * 0.45) * env)
    }
    room(&w, mix: 0.12)
    normalize(&w, peak: 0.7)
    fadeOut(&w, seconds: 0.15)
    try write(w, to: out.appendingPathComponent("quiz-word-wrong.wav"))
}

// MARK: Win: a snare roll, a fast run up and the full band on F.
do {
    var t = Track(seconds: 4.2, wrap: false)
    let s16 = qb / 4
    for i in 0..<8 { snare(&t, at: Double(i) * s16 / 2, amp: 0.08 + 0.03 * Double(i), decay: 30) }
    let run0 = 4 * s16
    for (i, n) in [65.0, 69, 72, 77, 81].enumerated() { brass(&t, at: run0 + Double(i) * s16, note: n, dur: s16 * 0.9, amp: 0.3) }
    let hit = run0 + 5 * s16 + s16
    for (i, n) in [53.0, 65, 69, 72, 77, 81, 84].enumerated() { brass(&t, at: hit, note: n, dur: 2.0, amp: 0.16, pan: Double(i - 3) * 0.12) }
    for (i, n) in [84.0, 89, 93, 96].enumerated() { keys(&t, at: hit + 0.1 + Double(i) * 0.06, note: n, dur: 0.6, amp: 0.08, pan: Double(i) * 0.15 - 0.2) }
    kick(&t, at: hit, amp: 0.9); snare(&t, at: hit, amp: 0.45, decay: 10); cymbal(&t, at: hit, amp: 0.4)
    bass(&t, at: hit, note: 29, dur: 1.8, amp: 0.5)
    room(&t, mix: 0.22)
    normalize(&t, peak: 0.89)
    fadeOut(&t, seconds: 0.4)
    try write(t, to: out.appendingPathComponent("quiz-win.wav"))
}

// MARK: Miss: falling minor brass stabs over a timpani roll, a soft cymbal and a closing filter. Sympathetic, never mocking.
do {
    var t = Track(seconds: 3.4, wrap: false)
    for n in [60.0, 63, 67, 70] { brass(&t, at: 0, note: n, dur: 0.22, amp: 0.2) }
    for n in [58.0, 61, 65] { brass(&t, at: 0.35, note: n, dur: 0.22, amp: 0.2) }
    for (i, n) in [56.0, 60, 63, 67].enumerated() { brass(&t, at: 0.7, note: n - 12, dur: 1.4, amp: 0.17, pan: Double(i - 2) * 0.12) }
    // Timpani roll: a low sine and noise, swelling then decaying.
    var lp = 0.0
    for k in 0..<Int(2.6 * sr) {
        let x = Double(k) / sr
        let env = x < 1.3 ? pow(x / 1.3, 1.6) : exp(-(x - 1.3) * 2.4)
        let roll = 0.7 + 0.3 * sin(2 * .pi * 14 * x)
        let a = 1 - exp(-2 * .pi * 300 / sr)
        lp += a * (noise() - lp)
        t.add(Int(0.1 * sr) + k, (sin(2 * .pi * 55 * x) * 0.5 + lp * 0.9) * env * roll * 0.35)
    }
    cymbal(&t, at: 0.7, amp: 0.12)
    // The tail darkens: a one-pole low-pass that closes from 6 kHz to 400 Hz over the held chord.
    var fl = 0.0, fr = 0.0
    for k in 0..<t.count {
        let x = Double(k) / sr
        let cutoff = x < 0.7 ? 6000 : max(400, 6000 * exp(-(x - 0.7) * 1.6))
        let a = 1 - exp(-2 * .pi * cutoff / sr)
        fl += a * (Double(t.l[k]) - fl); fr += a * (Double(t.r[k]) - fr)
        t.l[k] = Float(fl); t.r[k] = Float(fr)
    }
    room(&t, mix: 0.22)
    normalize(&t, peak: 0.75)
    fadeOut(&t, seconds: 0.5)
    try write(t, to: out.appendingPathComponent("quiz-miss.wav"))
}

// MARK: Bell: an inharmonic bell struck three times, when the second player takes the lead.
do {
    var t = Track(seconds: 3.4, wrap: false)
    let f0 = 1568.0
    let partials: [(ratio: Double, amp: Double, decay: Double)] = [(1, 1, 1.6), (2.76, 0.55, 2.6), (5.4, 0.3, 4.2), (8.93, 0.18, 6.5)]
    for strike in 0..<3 {
        let start = Int(Double(strike) * 0.32 * sr)
        for k in 0..<Int(2.0 * sr) {
            let x = Double(k) / sr
            var v = 0.0
            for p in partials { v += sin(2 * .pi * f0 * p.ratio * x) * p.amp * exp(-x * p.decay) }
            v += noise() * exp(-x * 300) * 0.3
            t.add(start + k, v * min(1, x / 0.002) * 0.25, pan: Double(strike - 1) * 0.15)
        }
    }
    room(&t, mix: 0.25)
    normalize(&t, peak: 0.8)
    fadeOut(&t, seconds: 0.4)
    try write(t, to: out.appendingPathComponent("quiz-bell.wav"))
}

// MARK: Step: three rising brass notes for a finale step won.
do {
    var t = Track(seconds: 1.6, wrap: false)
    for (i, n) in [67.0, 72, 76].enumerated() {
        let at = Double(i) * 0.13
        brass(&t, at: at, note: n, dur: i == 2 ? 0.6 : 0.11, amp: 0.25)
        brass(&t, at: at, note: n - 12, dur: i == 2 ? 0.6 : 0.11, amp: 0.12, pan: 0.15)
    }
    keys(&t, at: 0.26, note: 88, dur: 0.5, amp: 0.08)
    room(&t, mix: 0.22)
    normalize(&t, peak: 0.75)
    fadeOut(&t, seconds: 0.3)
    try write(t, to: out.appendingPathComponent("quiz-step.wav"))
}

print("quiz sounds written to \(out.path)")
