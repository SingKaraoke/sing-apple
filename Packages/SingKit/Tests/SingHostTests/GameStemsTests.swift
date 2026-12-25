import Foundation
import Testing
@testable import SingHost

struct GameStemsTests {
    @Test func compressedStemsStayInStep() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stems-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A click every half second: any delay added by the compression would move them.
        let n = 44100 * 6
        var x = [Float](repeating: 0, count: n)
        for k in stride(from: 22050, to: n - 100, by: 22050) { for i in 0..<60 { x[k + i] = i % 2 == 0 ? 0.8 : -0.8 } }
        let url = dir.appendingPathComponent("drums.m4a")
        try StereoAudio(left: x, right: x, sampleRate: 44100).writeCompressed(to: url)
        let back = try StereoAudio.load(url)
        for k in stride(from: 22050, to: n - 22050, by: 22050) {
            let around = back.left[(k - 2000)..<(k + 2000)]
            let peak = around.indices.max { abs(around[$0]) < abs(around[$1]) }!
            #expect(abs(peak - k) < 220, "off by \(peak - k) samples")
        }
    }

    @Test func layersNeedEveryInstrument() {
        let on = [Float](repeating: 0.1, count: 200), off = [Float](repeating: 0, count: 200)
        var late = off
        for i in 80..<200 { late[i] = 0.1 }
        #expect(Envelope.layers(drums: on, bass: on, other: on, vocals: on) != nil)
        #expect(Envelope.layers(drums: off, bass: on, other: on, vocals: on) == nil)
        #expect(Envelope.layers(drums: on, bass: on, other: on, vocals: off) == nil)
        #expect(Envelope.layers(drums: late, bass: on, other: on, vocals: on)! >= 19)
        #expect(Envelope.layers(drums: Array(on.prefix(40)), bass: on, other: on, vocals: on) == nil)
    }

    /// The real model on twenty seconds of a real song: SING_STEMS=<audio file>, SING_MODEL=<htdemucs.mlmodelc>.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SING_STEMS"] != nil)) func theFourStemsAddUp() throws {
        let env = ProcessInfo.processInfo.environment
        var audio = try StereoAudio.load(URL(fileURLWithPath: env["SING_STEMS"]!))
        let range = (44100 * 60)..<(44100 * 80)
        audio = StereoAudio(left: Array(audio.left[range]), right: Array(audio.right[range]), sampleRate: 44100)
        let s = try DemucsSeparator(modelURL: URL(fileURLWithPath: env["SING_MODEL"]!), computeUnits: .cpuAndNeuralEngine)
        let all = try s.separateAll(audio)
        let voice = try s.separateVocals(audio)
        #expect(all.count == 4)
        func rms(_ x: [Float]) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot() }
        #expect(rms(zip(all[3].left, voice.left).map { $0 - $1 }) < 0.001, "the voice is the same as before")
        let sum = audio.left.indices.map { i in all.reduce(Float(0)) { $0 + $1.left[i] } - audio.left[i] }
        print("mix", rms(audio.left), "left over", rms(sum), "stems", all.map { rms($0.left) })
        #expect(rms(sum) < rms(audio.left) * 0.15)
    }
}
