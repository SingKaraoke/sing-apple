#if os(macOS)
import Foundation
import SingCore

extension HostController {
    /// Live mic levels for pads and other screens, eight times a second while a song plays.
    func startMeters() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(125))
                guard let self, self.nowPlaying.state == .playing || self.nowPlaying.state == .paused else { return }
                guard self.mic.isRunning, await self.server?.hasClients == true else { continue }
                await self.server?.broadcast(.meter(.init(levels: self.micLevels, sources: self.sourceLevels)))
                if self.nowPlaying.state == .playing, !self.livePoints.isEmpty || !self.liveVoices.isEmpty {
                    await self.server?.broadcast(.livePitch(LivePitchFrame.frame(points: self.livePoints, score: self.liveScore, voices: self.liveVoices)))
                }
            }
        }
    }

    public var micChannels: Int { mic.channelCount }

    /// Video looped behind the lyrics when the TV background is set to video.
    public var tvVideoURL: URL? {
        get { UserDefaults.standard.url(forKey: "tvVideoURL") }
        set { UserDefaults.standard.set(newValue, forKey: "tvVideoURL") }
    }

    /// Starts the wireless-mic receiver if needed and hands this device a key.
    public func startPhoneMic(pad: PadIdentity, start: PhoneMicStart = PhoneMicStart()) throws -> PhoneMicSession {
        let p = UInt16(port + 2)
        try mic.phones.start(port: p)
        let key = mic.phones.issueKey(for: pad.padID, name: pad.name, singerID: start.singerID, voice: start.voice)
        applySourceGains()
        // The Mac's own mic can stay off: the phones then feed the mic chain alone.
        syncMicEngine()
        guard mic.isRunning || settings.playback.micEnabled else {
            mic.phones.revoke(pad.padID)
            throw ErrorBody(code: "mic", message: "The Mac could not start the sound for wireless mics.")
        }
        audit(pad.name, "started using this device as a mic")
        refreshShowMics()
        scheduleBroadcast()
        return PhoneMicSession(port: Int(p), key: key.base64EncodedString())
    }

    public func stopPhoneMic(pad: PadIdentity) {
        mic.phones.revoke(pad.padID)
        syncMicEngine()
        refreshShowMics()
        scheduleBroadcast()
    }

    /// Where this device's voice loses time on its way to the room; with `test`, beeps measure the speakers too.
    public func phoneMicLatency(pad: PadIdentity, test: Bool) async -> PhoneMicLatency {
        let d = mic.phones.device(pad.padID)
        var loop = d?.loopMs
        var heard: Bool?
        if test, let d {
            let measured = await mic.phones.runBeepTest(padID: pad.padID)
            heard = measured != nil
            if let measured { d.loopMs = measured; loop = measured }
        }
        let capture = d?.captureMs
        let network = d?.networkMs
        let buffer = (d?.ring.averageQueued ?? 0) / PhoneMicReceiver.sampleRate * 1000
        let macMs = mic.chainLatency * 1000
        let out = mic.outputDevice
        var speakers: Double?
        if let loop { speakers = max(0, loop - (capture ?? 0) - (network ?? 0) - macMs) }
        let total = loop.map { $0 + buffer } ?? ((capture ?? 0) + (network ?? 0) + buffer + macMs)
        return PhoneMicLatency(captureMs: capture, networkMs: network, bufferMs: buffer, macMs: macMs, speakersMs: speakers,
                               totalMs: total, outputName: out?.name, outputKind: out?.kind, beepHeard: heard)
    }

    var phonePitch: Float? { mic.phones.midi }

    public var micLevels: [Float] { mic.isRunning ? mic.channelLevels + (mic.phones.activeDevices.isEmpty ? [] : [mic.phones.level]) : [] }

    /// Mac inputs one by one only when they are mixed separately; otherwise the Mac's mic is one source.
    private var separateInputs: Bool { (settings.playback.separateMics || showSplitsInputs) && mic.channelCount > 1 }

    func sourceGain(_ id: String) -> Double {
        if let gate = micGate, !gateLets(id, gate) { return 0 }
        return settings.playback.mutedMicSources.contains(id) ? 0 : volume(of: id)
    }

    func volume(of id: String) -> Double {
        if let g = settings.playback.micSourceGains[id] { return g }
        if id.hasPrefix("input-"), let c = Int(id.dropFirst(6)), settings.playback.micChannelGains.indices.contains(c) { return settings.playback.micChannelGains[c] }
        return 1
    }

    func applySourceGains() {
        let channels = max(1, mic.channelCount)
        mic.mixGains.values = (0..<4).map { c in Float(sourceGain(separateInputs ? "input-\(min(c, channels - 1))" : "input-0")) }
        mic.fadeInput(to: Float(sourceGain("input-0")))
        var phones: [String: Float] = [:]
        for d in mic.phones.devices { phones[d.padID] = Float(sourceGain("phone-\(d.padID)")) }
        mic.phones.setGains(phones)
    }

    public var micSources: [MicSource] {
        var out: [MicSource] = []
        let p = settings.playback
        let colors = voiceColorMap
        func source(_ id: String, _ name: String, _ kind: String, _ pad: String? = nil) -> MicSource {
            MicSource(id: id, name: name, kind: kind, padID: pad, gain: volume(of: id), muted: p.mutedMicSources.contains(id), colorHex: colors[id])
        }
        if p.micEnabled, mic.isRunning, mic.usesMacMic {
            if separateInputs {
                for c in 0..<mic.channelCount { out.append(source("input-\(c)", "Mic \(c + 1)", "input")) }
            } else {
                out.append(source("input-0", mic.deviceName ?? "Mac mic", "input"))
            }
        }
        for d in mic.phones.devices { out.append(source("phone-\(d.padID)", d.name, "phone", d.padID)) }
        return out
    }

    var sourceLevels: [String: Float] {
        var out: [String: Float] = [:]
        if mic.isRunning, mic.usesMacMic {
            if separateInputs { for (c, l) in mic.channelLevels.enumerated() { out["input-\(c)"] = l } } else { out["input-0"] = mic.level }
        }
        for d in mic.phones.activeDevices { out["phone-\(d.padID)"] = d.meter.value }
        return out
    }

    /// With one mic per singer, each singer is scored on their own input channel.
    func micScores(_ entry: QueueEntry) -> [RankedName]? {
        guard mic.channelCount > 1, entry.singers.count >= 2 else { return nil }
        var out: [RankedName] = []
        for (i, s) in entry.singers.prefix(4).enumerated() {
            let ch = settings.playback.micSlots.indices.contains(i) ? settings.playback.micSlots[i] : i
            let ranges = part(of: i, entry).flatMap(voiceRanges)
            let during: ((Double) -> Bool)? = ranges.map { rs in { t in rs.contains { t >= $0.0 - 0.2 && t <= $0.1 + 0.2 } } }
            guard ch < mic.channelCount, let r = channelKeepers[ch].result(track: pitchTrack, upTo: playback.duration, tolerance: scoreTolerance, during: during) else { continue }
            out.append(RankedName(name: s.name, count: r.total, colorHex: s.colorHex))
        }
        return out.count >= 2 ? out : nil
    }

    /// Nudges the voice toward the guide note; strength 1 snaps fully, small values only tidy up.
    /// Auto-tune snaps fully to the guide note, or to the nearest semitone where there is no guide.
    func correctPitch(target: Float?) {
        let p = settings.playback
        guard p.pitchCorrection > 0 || p.autoTune > 0 else { return }
        guard let sung = mic.livePitch.midi ?? phonePitch else { mic.correctionCents = 0; return }
        if p.autoTune > 0 {
            let toGuide = target.map { $0 - PitchTrack.foldOctave(sung, toward: $0) }
            let off = toGuide.flatMap { abs($0) < 3 ? $0 : nil } ?? (sung.rounded() - sung)
            mic.correctionCents = Float(off) * 100 * Float(max(p.autoTune, p.pitchCorrection))
            return
        }
        guard let t = target else { mic.correctionCents = 0; return }
        let folded = PitchTrack.foldOctave(sung, toward: t)
        let off = t - folded
        mic.correctionCents = abs(off) < 1.5 ? Float(off) * 100 * Float(p.pitchCorrection) : 0
    }
}
#endif
