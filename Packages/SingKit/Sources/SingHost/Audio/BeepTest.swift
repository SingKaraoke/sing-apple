#if os(macOS)
import Foundation

/// Measures the whole loop Mac → speakers → room → device mic → Wi-Fi → Mac with short beeps,
/// all on the Mac's clock, so the delay the TV or speakers add shows up even though macOS cannot see it.
final class BeepTest: @unchecked Sendable {
    static let duration = 5.4
    private static let rate = PhoneMicReceiver.sampleRate
    private static let beeps = 4
    private static let spacing: UInt64 = 1_000_000_000
    /// 6 ms of 2 kHz under a Hann window: short and sharp enough to time, easy to tell from a voice.
    static let template: [Float] = (0..<144).map { i in
        let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / 143)
        return Float(sin(2 * Double.pi * 2000 * Double(i) / rate) * w)
    }

    let padID: String
    private let lock = NSLock()
    private let start = DispatchTime.now().uptimeNanoseconds + 300_000_000
    private var emits: [UInt64] = []
    private var pos = -1
    private var heardSamples: [Float] = []
    /// For each packet: how many samples had arrived after it, and when it arrived.
    private var arrivals: [(end: Int, at: UInt64)] = []

    init(padID: String) { self.padID = padID }

    func render(into out: UnsafeMutablePointer<Float>, count: Int) {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.withLock {
            if pos < 0, emits.count < Self.beeps, now >= start + UInt64(emits.count) * Self.spacing {
                pos = 0
                emits.append(now)
            }
            guard pos >= 0 else { return }
            let t = Self.template
            var i = 0
            while i < count, pos < t.count { out[i] += t[pos] * 0.8; i += 1; pos += 1 }
            if pos >= t.count { pos = -1 }
        }
    }

    func heard(_ s: [Float]) {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.withLock {
            heardSamples += s
            arrivals.append((heardSamples.count, now))
        }
    }

    /// The median delay from a beep leaving the mic chain to the device's copy reaching the Mac, in ms.
    func loopMs() -> Double? {
        lock.withLock {
            guard arrivals.count > 20, !emits.isEmpty else { return nil }
            // Each sample's arrival on a steady clock, ignoring Wi-Fi bunching: the typical packet offset.
            let offsets = arrivals.map { Double($0.at) / 1e9 - Double($0.end) / Self.rate }.sorted()
            let base = offsets[offsets.count / 2]
            let t = Self.template
            var energy: Float = 0
            for x in t { energy += x * x }
            var delays: [Double] = []
            for e in emits {
                let from = Int(((Double(e) / 1e9) - base) * Self.rate)
                let to = from + Int(Self.rate * 0.95)
                guard from >= 0, to + t.count < heardSamples.count else { continue }
                var best: Float = 0, bestAt = -1
                heardSamples.withUnsafeBufferPointer { h in
                    for i in from..<to {
                        var dot: Float = 0, local: Float = 0
                        for k in 0..<t.count { dot += h[i + k] * t[k]; local += h[i + k] * h[i + k] }
                        let score = local > 0 ? dot / (energy * local).squareRoot() : 0
                        if score > best { best = score; bestAt = i }
                    }
                }
                if best > 0.45, bestAt >= 0 { delays.append(Double(bestAt - from) / Self.rate * 1000) }
            }
            guard delays.count >= 2 else { return nil }
            return delays.sorted()[delays.count / 2]
        }
    }
}
#endif
