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
        var connection: NWConnection?
        /// From the device's mic to the packet leaving it, as the device reports it.
        var captureMs: Double?
        var roundTrips: [Double] = []
        /// The last beep test's loop, kept so later readings still show the speakers' share.
        var loopMs: Double?
        /// The volume reached so far: it glides to the wanted one, so opening or closing a mic never clicks.
        var level: Float?
        var networkMs: Double? { roundTrips.isEmpty ? nil : roundTrips.sorted()[roundTrips.count / 2] / 2 }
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
    private var pinger: DispatchSourceTimer?
    private var beep: BeepTest?

    /// From silence to full volume in 15 ms.
    static let glide = Float(1 / (0.015 * sampleRate))
    static let pingSeq: UInt32 = 0xFFFF_FFFF
    static let reportSeq: UInt32 = 0xFFFF_FFFE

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
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in self?.ping() }
        t.resume()
        pinger = t
    }

    func stop() {
        listener?.cancel()
        listener = nil
        pinger?.cancel()
        pinger = nil
    }

    /// Devices that echo it give their Wi-Fi round trip; older apps ignore it.
    private func ping() {
        let since = Date.now.addingTimeInterval(-2)
        let list = lock.withLock { keys.filter { $0.value.lastPacket > since } }
        for (key, d) in list {
            guard let c = d.connection else { continue }
            var packet = key
            withUnsafeBytes(of: Self.pingSeq.bigEndian) { packet.append(contentsOf: $0) }
            withUnsafeBytes(of: DispatchTime.now().uptimeNanoseconds.bigEndian) { packet.append(contentsOf: $0) }
            c.send(content: packet, completion: .idempotent)
        }
    }

    func device(_ padID: String) -> Device? { lock.withLock { keys.values.first { $0.padID == padID } } }

    /// Plays a few beeps through the mic chain and listens for them in this device's stream.
    func runBeepTest(padID: String) async -> Double? {
        let test = BeepTest(padID: padID)
        lock.withLock { beep = test }
        try? await Task.sleep(for: .seconds(BeepTest.duration))
        lock.withLock { beep = nil }
        return test.loopMs()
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
            var now = d.level ?? k
            if now == k {
                if k > 0 { for i in 0..<n { out[i] += scratch[i] * k } }
            } else {
                let step = Self.glide
                for i in 0..<n {
                    now = now < k ? min(k, now + step) : max(k, now - step)
                    out[i] += scratch[i] * now
                }
            }
            d.level = now
        }
        if let b = lock.withLock({ beep }) { b.render(into: out, count: n) }
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, data.count > 12 { self.handle(data, from: c) }
            if error == nil { self.receive(c) }
        }
    }

    private func handle(_ packet: Data, from c: NWConnection) {
        let key = Data(packet.prefix(8))
        guard let device = lock.withLock({ keys[key] }) else { return }
        device.connection = c
        let bytes = [UInt8](packet.dropFirst(8).prefix(12))
        let seq = bytes.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        if seq == Self.pingSeq, bytes.count >= 12 {
            let sent = bytes.dropFirst(4).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let rtt = Double(DispatchTime.now().uptimeNanoseconds &- sent) / 1_000_000
            if rtt >= 0, rtt < 2000 { device.roundTrips = Array((device.roundTrips + [rtt]).suffix(15)) }
            return
        }
        if seq == Self.reportSeq, bytes.count >= 8 {
            let micros = bytes.dropFirst(4).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            device.captureMs = Double(micros) / 1000
            return
        }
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
        if let b = lock.withLock({ beep }), b.padID == device.padID { b.heard(floats) }
    }
}
#endif
