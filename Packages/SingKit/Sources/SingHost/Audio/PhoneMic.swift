#if os(macOS)
import AVFoundation
import Foundation
import Network
import SingCore

/// Phones and tablets as wireless mics: each sends 5 to 20 ms UDP packets of 24 kHz 16-bit mono,
/// prefixed with an 8-byte key handed out over HTTP and a 4-byte sequence number.
final class PhoneMicReceiver: @unchecked Sendable {
    static let sampleRate = 24000.0

    /// One streaming device, with its own buffer so two phones never interleave.
    final class Device: @unchecked Sendable {
        let padID: String
        let name: String
        /// About 10 ms of slack against Wi-Fi jitter, trimmed back every quarter second, never more than 40 ms behind.
        let ring = MonoRing(cushion: 240, ceiling: 960, window: 6000)
        let pitch = LivePitch()
        let meter = LevelMeter()
        var lastPacket = Date.distantPast
        var singerID: SingerID?
        var voice: String?
        init(padID: String, name: String) { self.padID = padID; self.name = name }
    }

    private let lock = NSLock()
    private var listener: NWListener?
    private var keys: [Data: Device] = [:]
    /// Volume of each device by pad id, 0 is muted.
    private var gains: [String: Float] = [:]
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    private(set) var port: UInt16 = 0
    /// The voices before any effect, for the quiz's speech recognition.
    let dry = DryTaps()

    func start(port: UInt16) throws {
        guard listener == nil else { return }
        let l = try NWListener(using: .udp, on: NWEndpoint.Port(rawValue: port)!)
        l.newConnectionHandler = { [weak self] c in
            c.start(queue: .global(qos: .userInteractive))
            self?.receive(c)
        }
        l.start(queue: .global(qos: .userInteractive))
        listener = l
        self.port = port
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    /// A new key for one device; it stops working when the device asks again or the Mac restarts.
    func issueKey(for padID: String, name: String, singerID: SingerID? = nil, voice: String? = nil) -> Data {
        var bytes = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, 8, &bytes)
        let key = Data(bytes)
        lock.withLock {
            keys = keys.filter { $0.value.padID != padID }
            let d = Device(padID: padID, name: name)
            d.singerID = singerID
            d.voice = voice
            keys[key] = d
        }
        return key
    }

    func revoke(_ padID: String) { lock.withLock { keys = keys.filter { $0.value.padID != padID } } }

    func setGains(_ g: [String: Float]) { lock.withLock { gains = g } }

    /// Devices that were handed a key and have not stopped yet.
    var hasDevices: Bool { lock.withLock { !keys.isEmpty } }

    var devices: [Device] { lock.withLock { keys.values.sorted { $0.name < $1.name } } }

    var activeDevices: [Device] {
        let since = Date.now.addingTimeInterval(-1)
        return lock.withLock { keys.values.filter { $0.lastPacket > since } }
    }

    /// The pitch of the loudest device that is streaming.
    var midi: Float? { activeDevices.max { $0.meter.value < $1.meter.value }?.pitch.midi }
    var level: Float { activeDevices.map(\.meter.value).max() ?? 0 }

    /// Sums every device at its own volume, for the mic chain's source node.
    func render(into out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count { out[i] = 0 }
        let (list, g) = lock.withLock { (Array(keys.values), gains) }
        let n = min(count, 8192)
        for d in list {
            d.ring.read(into: scratch, count: n)
            let k = g[d.padID] ?? 1
            guard k > 0 else { continue }
            for i in 0..<n { out[i] += scratch[i] * k }
        }
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, data.count > 12 { self.handle(data) }
            if error == nil { self.receive(c) }
        }
    }

    private func handle(_ packet: Data) {
        let key = Data(packet.prefix(8))
        guard let device = lock.withLock({ keys[key] }) else { return }
        device.lastPacket = .now
        let pcm = packet.dropFirst(12)
        let count = pcm.count / 2
        var floats = [Float](repeating: 0, count: count)
        pcm.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            for i in 0..<count { floats[i] = Float(Int16(littleEndian: s[i])) / 32768 }
        }
        var peak: Float = 0
        for x in floats { peak = max(peak, abs(x)) }
        device.meter.value = peak
        floats.withUnsafeBufferPointer {
            device.pitch.process($0.baseAddress!, count: count, sampleRate: Self.sampleRate)
            if dry.active { dry.feed("phone-\(device.padID)", $0.baseAddress!, count, Self.sampleRate) }
        }
        device.ring.write(floats)
    }
}
#endif
