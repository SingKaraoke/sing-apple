import Foundation

/// How a phone streams its mic to the Mac: UDP to `port`, each packet = key (8 bytes) + sequence (4 bytes, big endian) + 16-bit little-endian mono PCM.
public struct PhoneMicSession: Codable, Sendable {
    public var port: Int
    public var key: String
    public var sampleRate: Int
    public var samplesPerPacket: Int

    public init(port: Int, key: String, sampleRate: Int = 24000, samplesPerPacket: Int = 480) {
        self.port = port
        self.key = key
        self.sampleRate = sampleRate
        self.samplesPerPacket = samplesPerPacket
    }
}

/// Who sings into this device, and which part of a duet.
public struct PhoneMicStart: Codable, Sendable {
    public var singerID: SingerID?
    /// A lyrics agent id such as "v1"; nil sings every line.
    public var voice: String?

    public init(singerID: SingerID? = nil, voice: String? = nil) {
        self.singerID = singerID
        self.voice = voice
    }
}

/// Where a wireless mic's delay goes, in milliseconds; nil where it could not be measured.
public struct PhoneMicLatency: Codable, Sendable, Hashable {
    /// On the device, from its mic to the packet leaving it.
    public var captureMs: Double?
    /// Half the Wi-Fi round trip.
    public var networkMs: Double?
    /// The Mac's cushion against Wi-Fi jitter.
    public var bufferMs: Double
    /// Voice effects and the Mac's own audio output, as macOS reports them.
    public var macMs: Double
    /// What the TV or speakers add on top, found with the beep test.
    public var speakersMs: Double?
    /// From voice to sound in the room: the beep test when it worked, otherwise the parts that are known.
    public var totalMs: Double
    public var outputName: String?
    /// hdmi, bluetooth, airplay, usb, builtin or other.
    public var outputKind: String?
    /// False when the beep was not heard (music too loud, mic volume at zero, tablet too far).
    public var beepHeard: Bool?

    public init(captureMs: Double?, networkMs: Double?, bufferMs: Double, macMs: Double, speakersMs: Double?, totalMs: Double, outputName: String?, outputKind: String?, beepHeard: Bool?) {
        self.captureMs = captureMs
        self.networkMs = networkMs
        self.bufferMs = bufferMs
        self.macMs = macMs
        self.speakersMs = speakersMs
        self.totalMs = totalMs
        self.outputName = outputName
        self.outputKind = outputKind
        self.beepHeard = beepHeard
    }
}
