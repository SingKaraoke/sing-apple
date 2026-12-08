import AVFoundation
import Foundation
import Network
import Testing
@testable import SingHost

/// Plays through the real audio device, so it only runs when asked (SING_AUDIO_PROBE=1).
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SING_AUDIO_PROBE"] != nil))
struct PhoneMicAudioTests {
    func stream(port: UInt16, key: Data, seconds: Double, amplitude: Float, frequency: Double) async {
        let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .udp)
        c.start(queue: .global())
        let rate = PhoneMicReceiver.sampleRate
        var phase = 0.0
        for seq in 0..<Int(seconds * 200) {
            var packet = key
            withUnsafeBytes(of: UInt32(seq).bigEndian) { packet.append(contentsOf: $0) }
            for _ in 0..<120 {
                let s = Int16(Float(sin(phase)) * amplitude * 32767)
                phase += 2 * .pi * frequency / rate
                withUnsafeBytes(of: s.littleEndian) { packet.append(contentsOf: $0) }
            }
            c.send(content: packet, completion: .contentProcessed { _ in })
            try? await Task.sleep(for: .milliseconds(5))
        }
        c.cancel()
    }

    func rms(_ url: URL) throws -> Float {
        let f = try AVAudioFile(forReading: url)
        let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: buf)
        let d = buf.floatChannelData![0]
        var sum: Float = 0
        for i in 0..<Int(buf.frameLength) { sum += d[i] * d[i] }
        return (sum / Float(max(1, buf.frameLength))).squareRoot()
    }

    func record(_ m: MicEngine, port: UInt16, keys: [Data], amplitude: Float = 0.3) async throws -> Float {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString).caf")
        m.startRecording(to: url)
        await withTaskGroup(of: Void.self) { g in
            for (i, k) in keys.enumerated() { g.addTask { await self.stream(port: port, key: k, seconds: 1, amplitude: amplitude, frequency: 220 * Double(i + 1)) } }
        }
        m.stopRecording()
        return try rms(url)
    }

    @Test func phonesAreHeardWithTheirOwnVolumeAndEffects() async throws {
        let m = MicEngine()
        m.gain = 0
        m.reverbMix = 0
        m.preset = .natural
        let port = UInt16.random(in: 52000..<53000)
        try m.phones.start(port: port)
        let a = m.phones.issueKey(for: "a", name: "Tablet")
        let b = m.phones.issueKey(for: "b", name: "Phone")
        try m.start(macMic: false)
        let both = try await record(m, port: port, keys: [a, b])
        #expect(both > 0.05)
        m.phones.setGains(["a": 0, "b": 0])
        try await Task.sleep(for: .milliseconds(800))
        let muted = try await record(m, port: port, keys: [a, b])
        #expect(muted < 0.01)
        m.phones.setGains([:])
        m.autoTune = 1
        m.voicePitch = 3
        m.doubler = 0.5
        m.telephone = 0.6
        m.robot = 0.7
        let effects = try await record(m, port: port, keys: [a])
        #expect(effects > 0.02)
        print("PROBE rms both \(both) muted \(muted) effects \(effects)")
        m.stop()
    }
}
