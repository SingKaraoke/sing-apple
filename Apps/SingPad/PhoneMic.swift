import AVFoundation
import Network
import SingClient
import SingCore

/// Streams this device's microphone to the Mac as a wireless mic (24 kHz mono, 5 ms UDP packets).
final class PhoneMicSender: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var connection: NWConnection?
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: true)!
    private var pending = Data()
    private var seq: UInt32 = 0
    private var key = Data()
    private(set) var running = false
    /// Loudness of the last buffer, 0…1, for the quiz answer screen.
    private(set) var level: Float = 0

    func start(host: String, session: PhoneMicSession) throws {
        stop()
        key = Data(base64Encoded: session.key) ?? Data()
        let av = AVAudioSession.sharedInstance()
        try av.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try av.setPreferredIOBufferDuration(0.005)
        try av.setActive(true)
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(session.port))!, using: .udp)
        c.start(queue: .global(qos: .userInteractive))
        connection = c
        echo(c)
        captureMicros = UInt32(max(0, (av.inputLatency + av.ioBufferDuration) * 1_000_000))
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        converter = AVAudioConverter(from: format, to: target)
        input.installTap(onBus: 0, bufferSize: 256, format: format, block: Self.tap(self))
        try engine.start()
        running = true
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        connection?.cancel()
        connection = nil
        running = false
    }

    private var captureMicros: UInt32 = 0

    /// Sends the Mac's pings straight back so it can time the Wi-Fi.
    private func echo(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            if let data, data.count >= 20, data.dropFirst(8).prefix(4).allSatisfy({ $0 == 0xFF }) {
                c.send(content: data, completion: .idempotent)
            }
            if error == nil, self?.connection === c { self?.echo(c) }
        }
    }

    static func tap(_ s: PhoneMicSender) -> AVAudioNodeTapBlock {
        { buf, _ in s.process(buf) }
    }

    private func process(_ buf: AVAudioPCMBuffer) {
        if let d = buf.floatChannelData?[0], buf.frameLength > 0 {
            var sum: Float = 0
            for i in 0..<Int(buf.frameLength) { sum += d[i] * d[i] }
            level = min(1, sqrt(sum / Float(buf.frameLength)) * 6)
        }
        guard let converter else { return }
        let ratio = target.sampleRate / buf.format.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buf.frameLength) * ratio) + 32) else { return }
        var fed = false
        converter.convert(to: out, error: nil) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buf
        }
        guard let ch = out.int16ChannelData?[0] else { return }
        pending.append(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        while pending.count >= 240 {
            var packet = key
            var s = seq.bigEndian
            packet.append(Data(bytes: &s, count: 4))
            packet.append(pending.prefix(240))
            pending.removeFirst(240)
            seq &+= 1
            connection?.send(content: packet, completion: .idempotent)
            if seq % 200 == 0 {
                var report = key
                var r = UInt32(0xFFFF_FFFE).bigEndian, m = captureMicros.bigEndian
                report.append(Data(bytes: &r, count: 4))
                report.append(Data(bytes: &m, count: 4))
                connection?.send(content: report, completion: .idempotent)
            }
        }
    }
}
