#if os(macOS)
import AVFoundation
import Foundation
import QuartzCore
import SingCore
import SingObjC

func objc(_ body: () -> Void) throws {
    var error: NSError?
    if !SingTryObjC(body, &error) { throw error ?? NSError(domain: "SingObjC", code: 1) }
}

/// Plays the instrumental and vocal stems in lockstep, with the guide vocal as the vocal stem's volume.
@MainActor
public final class PlaybackEngine {
    private let engine = AVAudioEngine()
    private let instrumental = AVAudioPlayerNode()
    private let vocals = AVAudioPlayerNode()
    private let stemMixer = AVAudioMixerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private var instrumentalFile: AVAudioFile?
    private var vocalsFile: AVAudioFile?
    private var startFrame: AVAudioFramePosition = 0
    private var sampleRate: Double = 44100
    private var generation = 0
    private var outputUID: String?

    public private(set) var isPlaying = false
    public private(set) var duration: TimeInterval = 0
    public var onFinished: (() -> Void)?

    /// A second output (singer's headphones) that plays the same song in step.
    public var mirror: PlaybackEngine?
    /// Guide vocal level in the mirror, so the singer can hear the melody without the room hearing it.
    public var mirrorGuide: Double = 0.5

    public var guideVocal: Double = 0 { didSet { vocals.volume = Float(guideVocal) } }
    public var volume: Double = 0.9 { didSet { applyVolume() } }
    /// Per-song gain from loudness analysis, so every song plays at the same level.
    public var normalization: Double = 1 { didSet { applyVolume() } }
    /// Semitones; the voice guide and music move together.
    public var keyShift: Int = 0 { didSet { timePitch.pitch = Float(keyShift * 100); mirror?.keyShift = keyShift } }
    public var tempo: Double = 1 { didSet { timePitch.rate = Float(max(0.5, min(1.5, tempo))); mirror?.tempo = tempo } }

    /// Fade-in and fade-out envelope at the song's edges.
    public var fade: Double = 1 { didSet { if abs(fade - oldValue) > 0.005 { applyVolume() } } }
    private func applyVolume() { stemMixer.outputVolume = Float(volume * normalization * fade) }

    private var recorder: TapRecorder?
    let quizMixer = AVAudioMixerNode()
    let quizLoop = AVAudioPlayerNode()
    let quizShots = [AVAudioPlayerNode(), AVAudioPlayerNode(), AVAudioPlayerNode(), AVAudioPlayerNode()]
    var quizShotIndex = 0
    var quizLoopGeneration = 0
    let cueJingle = AVAudioPlayerNode()
    let cueBed = AVAudioPlayerNode()
    let cueMixer = AVAudioMixerNode()
    var cueGeneration = 0
    var engineForCue: AVAudioEngine { engine }

    /// Records the music as heard (after key and tempo) until `stopRecording`.
    func startRecording(to url: URL) {
        stopRecording()
        let rec = TapRecorder(url: url)
        recorder = rec
        let node = timePitch
        try? objc {
            node.removeTap(onBus: 0)
            node.installTap(onBus: 0, bufferSize: 4096, format: nil, block: recordingTap(rec))
        }
    }

    func stopRecording() {
        guard let rec = recorder else { return }
        let node = timePitch
        try? objc { node.removeTap(onBus: 0) }
        rec.close()
        recorder = nil
    }

    /// Called when the output device changes or disappears (HDMI unplugged).
    public var onConfigurationChange: (() -> Void)?
    nonisolated(unsafe) private var configObserver: NSObjectProtocol?

    public init() {
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onConfigurationChange?() }
        }
        engine.attach(instrumental)
        engine.attach(vocals)
        engine.attach(stemMixer)
        engine.attach(timePitch)
        engine.connect(stemMixer, to: timePitch, format: nil)
        engine.connect(timePitch, to: engine.mainMixerNode, format: nil)
    }

    public func setOutputDevice(uid: String?) {
        guard uid != outputUID else { return }
        outputUID = uid
        let wasRunning = engine.isRunning
        if wasRunning { engine.stop() }
        if let dev = AudioDevices.device(uid: uid), let unit = engine.outputNode.audioUnit {
            AudioDevices.assign(dev.id, to: unit)
        }
        if wasRunning { try? engine.start() }
    }

    /// Output latency in seconds, used to delay lyrics so they match what people hear.
    public var outputLatency: TimeInterval {
        let now = CACurrentMediaTime()
        if now - latencyReadAt > 1 {
            latencyReadAt = now
            knownLatency = engine.outputNode.presentationLatency
        }
        return knownLatency
    }
    private var knownLatency: TimeInterval = 0
    private var latencyReadAt = -Double.infinity
    private var steady = SteadyClock()

    /// `position` moves in steps, one per audio buffer. This follows it with the Mac's own clock,
    /// so what scrolls or fills with the song moves evenly on every frame.
    public var smoothPosition: TimeInterval {
        guard isPlaying else { steady.reset(); return position }
        return steady.follow(position, rate: Double(timePitch.rate), now: CACurrentMediaTime())
    }

    public func load(instrumental instURL: URL, vocals vocURL: URL?) throws {
        stop()
        if let m = mirror { try? m.load(instrumental: instURL, vocals: vocURL); m.guideVocal = mirrorGuide }
        let inst = try AVAudioFile(forReading: instURL)
        let voc = try vocURL.map { try AVAudioFile(forReading: $0) }
        instrumentalFile = inst
        vocalsFile = voc
        sampleRate = inst.processingFormat.sampleRate
        duration = Double(inst.length) / sampleRate
        let engine = self.engine, instrumental = self.instrumental, vocals = self.vocals, stemMixer = self.stemMixer
        try objc {
            engine.disconnectNodeOutput(instrumental)
            engine.disconnectNodeOutput(vocals)
            engine.connect(instrumental, to: stemMixer, format: inst.processingFormat)
            engine.connect(vocals, to: stemMixer, format: voc?.processingFormat ?? inst.processingFormat)
        }
        vocals.volume = Float(guideVocal)
        applyVolume()
        startFrame = 0
        engine.prepare()
    }

    /// After a device change the engine stops; restart it on whatever output is there now and carry on.
    public func recoverOutput() {
        let wasPlaying = isPlaying
        let at = position
        isPlaying = false
        generation += 1
        if let dev = AudioDevices.device(uid: outputUID), let unit = engine.outputNode.audioUnit {
            AudioDevices.assign(dev.id, to: unit)
        } else {
            outputUID = nil
        }
        engine.prepare()
        try? engine.start()
        if wasPlaying { try? play(from: at) } else { startFrame = AVAudioFramePosition(at * sampleRate) }
    }

    public var position: TimeInterval {
        guard let nodeTime = instrumental.lastRenderTime, isPlaying,
              let playerTime = instrumental.playerTime(forNodeTime: nodeTime) else {
            return Double(startFrame) / sampleRate
        }
        return Double(startFrame + playerTime.sampleTime) / sampleRate
    }

    /// What `ensureSongChain` last had to repair, for the error log.
    public var lastRepair: String?

    /// A device change can leave the song players unplugged; plug them back before playing.
    private func ensureSongChain() {
        let engine = self.engine
        var broken: [String] = []
        if engine.outputConnectionPoints(for: instrumental, outputBus: 0).isEmpty { broken.append("instrumental") }
        if engine.outputConnectionPoints(for: vocals, outputBus: 0).isEmpty { broken.append("vocals") }
        if engine.outputConnectionPoints(for: stemMixer, outputBus: 0).isEmpty { broken.append("stems") }
        if engine.outputConnectionPoints(for: timePitch, outputBus: 0).isEmpty { broken.append("timePitch") }
        guard !broken.isEmpty, let inst = instrumentalFile else { return }
        lastRepair = broken.joined(separator: ", ")
        let instrumental = self.instrumental, vocals = self.vocals, stemMixer = self.stemMixer, timePitch = self.timePitch, voc = vocalsFile
        try? objc {
            engine.stop()
            engine.disconnectNodeOutput(instrumental)
            engine.disconnectNodeOutput(vocals)
            engine.disconnectNodeOutput(stemMixer)
            engine.disconnectNodeOutput(timePitch)
            engine.connect(stemMixer, to: timePitch, format: nil)
            engine.connect(timePitch, to: engine.mainMixerNode, format: nil)
            engine.connect(instrumental, to: stemMixer, format: inst.processingFormat)
            engine.connect(vocals, to: stemMixer, format: voc?.processingFormat ?? inst.processingFormat)
            engine.prepare()
        }
    }

    public func play(from time: TimeInterval? = nil) throws {
        guard let inst = instrumentalFile else { return }
        if let time { startFrame = AVAudioFramePosition(max(0, min(time, duration)) * sampleRate) }
        ensureSongChain()
        if !engine.isRunning { try engine.start() }
        try? mirror?.play(from: Double(startFrame) / sampleRate)
        instrumental.stop()
        vocals.stop()
        generation += 1
        let gen = generation
        let remaining = AVAudioFrameCount(max(0, inst.length - startFrame))
        guard remaining > 0 else { onFinished?(); return }
        let length = inst.length
        instrumental.scheduleSegment(inst, startingFrame: startFrame, frameCount: remaining, at: nil, completionCallbackType: .dataPlayedBack, completionHandler: Self.completion { [weak self] in
            guard let self, self.generation == gen, self.isPlaying else { return }
            self.isPlaying = false
            self.startFrame = length
            self.onFinished?()
        })
        if let voc = vocalsFile {
            let vRemaining = AVAudioFrameCount(max(0, voc.length - startFrame))
            if vRemaining > 0 { vocals.scheduleSegment(voc, startingFrame: startFrame, frameCount: vRemaining, at: nil) }
        }
        let start = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
        let instrumental = self.instrumental, vocals = self.vocals, hasVocals = vocalsFile != nil
        try objc {
            instrumental.play(at: start)
            if hasVocals { vocals.play(at: start) }
        }
        isPlaying = true
    }

    nonisolated static func completion(_ body: @escaping @MainActor @Sendable () -> Void) -> AVAudioPlayerNodeCompletionHandler {
        { @Sendable _ in Task { @MainActor in body() } }
    }

    public func pause() {
        guard isPlaying else { return }
        mirror?.pause()
        startFrame = AVAudioFramePosition(position * sampleRate)
        isPlaying = false
        generation += 1
        instrumental.stop()
        vocals.stop()
    }

    public func seek(to time: TimeInterval) throws {
        if isPlaying {
            try play(from: time)
        } else {
            try? mirror?.seek(to: time)
            startFrame = AVAudioFramePosition(max(0, min(time, duration)) * sampleRate)
        }
    }

    public func stop() {
        mirror?.stop()
        isPlaying = false
        generation += 1
        instrumental.stop()
        vocals.stop()
        startFrame = 0
    }
}

/// Follows a clock that advances in uneven steps, without adding a delay: small gaps are absorbed
/// over about half a second and a real jump is taken at once.
struct SteadyClock {
    private var value = 0.0
    private var at: Double?

    mutating func reset() { at = nil }

    mutating func follow(_ raw: Double, rate: Double, now: Double) -> Double {
        guard let last = at else { value = raw; at = now; return raw }
        let dt = max(0, now - last)
        at = now
        value += dt * rate
        let error = raw - value
        if abs(error) > 0.12 || dt > 1 { value = raw } else { value += error * (1 - exp(-dt / 0.5)) }
        return value
    }
}

/// The results jingle and the soft music that follows it, on the same output as the songs.
extension PlaybackEngine {
    /// Plays the jingle, then loops the bed until `stopCue`. With `bed` nil only the jingle plays.
    public func playCue(jingle: URL, bed: URL?, volume: Double) {
        stopCue(fade: 0)
        guard let j = try? AVAudioFile(forReading: jingle) else { return }
        let b = bed.flatMap { try? AVAudioFile(forReading: $0) }
        let bedBuffer = b.flatMap { f -> AVAudioPCMBuffer? in
            guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { return nil }
            try? f.read(into: buf)
            return buf
        }
        let engine = self.engineForCue, jn = cueJingle, bn = cueBed, mixer = cueMixer
        do {
            try objc {
                if jn.engine == nil { engine.attach(jn); engine.attach(bn); engine.attach(mixer) }
                engine.disconnectNodeOutput(jn)
                engine.disconnectNodeOutput(bn)
                engine.connect(jn, to: mixer, format: j.processingFormat)
                engine.connect(bn, to: mixer, format: bedBuffer?.format ?? j.processingFormat)
                engine.connect(mixer, to: engine.mainMixerNode, fromBus: 0, toBus: engine.mainMixerNode.nextAvailableInputBus, format: nil)
            }
            if !engine.isRunning { try engine.start() }
        } catch { return }
        mixer.outputVolume = Float(volume)
        cueGeneration += 1
        let start = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
        jn.scheduleFile(j, at: nil)
        if let bedBuffer {
            // The bed comes in just under the jingle's last chord, so the music never stops.
            let offset = max(0, Double(j.length) / j.processingFormat.sampleRate - 0.9)
            let bedStart = AVAudioTime(hostTime: start.hostTime + AVAudioTime.hostTime(forSeconds: offset))
            bn.volume = 0.85
            bn.scheduleBuffer(bedBuffer, at: nil, options: .loops)
            try? objc { bn.play(at: bedStart) }
        }
        try? objc { jn.play(at: start) }
    }

    /// Fades the cue out over `fade` seconds.
    public func stopCue(fade: TimeInterval = 1.5) {
        cueGeneration += 1
        let gen = cueGeneration
        let jn = cueJingle, bn = cueBed, mixer = cueMixer
        guard jn.engine != nil, jn.isPlaying || bn.isPlaying else { return }
        guard fade > 0 else { jn.stop(); bn.stop(); return }
        let from = mixer.outputVolume
        Task { @MainActor [weak self] in
            let steps = 20
            for i in 1...steps {
                try? await Task.sleep(for: .seconds(fade / Double(steps)))
                guard let self, self.cueGeneration == gen else { return }
                mixer.outputVolume = from * Float(steps - i) / Float(steps)
            }
            jn.stop()
            bn.stop()
        }
    }

    public var cuePlaying: Bool { cueJingle.isPlaying || cueBed.isPlaying }
}

/// The quiz's sounds on the song output: short stings over anything, one loop at a time (board, suspense),
/// and the tape-stop that freezes the song on the missing words.
extension PlaybackEngine {
    private func attachQuizNodes() throws {
        let engine = self.engine, mixer = quizMixer, loop = quizLoop, shots = quizShots
        try objc {
            if mixer.engine == nil {
                engine.attach(mixer)
                engine.attach(loop)
                for s in shots { engine.attach(s) }
                engine.connect(mixer, to: engine.mainMixerNode, fromBus: 0, toBus: engine.mainMixerNode.nextAvailableInputBus, format: nil)
            }
        }
        if !engine.isRunning { try engine.start() }
    }

    /// A one-shot sound; several can overlap.
    public func playQuizSound(_ url: URL, volume: Double) {
        guard let file = try? AVAudioFile(forReading: url) else { return }
        do { try attachQuizNodes() } catch { return }
        let node = quizShots[quizShotIndex % quizShots.count]
        quizShotIndex += 1
        let engine = self.engine, mixer = quizMixer
        try? objc {
            node.stop()
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: mixer, format: file.processingFormat)
        }
        node.volume = Float(volume)
        node.scheduleFile(file, at: nil)
        try? objc { node.play() }
    }

    /// Loops a sound until another one replaces it or `stopQuizLoop` fades it.
    public func playQuizLoop(_ url: URL, volume: Double) {
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return }
        try? file.read(into: buffer)
        do { try attachQuizNodes() } catch { return }
        quizLoopGeneration += 1
        let node = quizLoop, engine = self.engine, mixer = quizMixer
        try? objc {
            node.stop()
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: mixer, format: buffer.format)
        }
        node.volume = Float(volume)
        node.scheduleBuffer(buffer, at: nil, options: .loops)
        try? objc { node.play() }
    }

    public func stopQuizLoop(fade: TimeInterval = 0.8) {
        quizLoopGeneration += 1
        let gen = quizLoopGeneration, node = quizLoop
        guard node.engine != nil, node.isPlaying else { return }
        guard fade > 0 else { node.stop(); return }
        let from = node.volume
        Task { @MainActor [weak self] in
            for i in 1...16 {
                try? await Task.sleep(for: .seconds(fade / 16))
                guard let self, self.quizLoopGeneration == gen else { return }
                node.volume = from * Float(16 - i) / 16
            }
            node.stop()
        }
    }

    /// Fades the song out (or slows it down like a tape coming to a halt) and pauses it.
    public func haltSong(tape: Bool, duration: TimeInterval) async {
        guard isPlaying else { return }
        let steps = 14
        let rate0 = timePitch.rate, pitch0 = timePitch.pitch
        for i in 1...steps {
            let k = Double(i) / Double(steps)
            if tape {
                timePitch.rate = max(1.0 / 32, rate0 * Float(1 - 0.85 * k))
                timePitch.pitch = pitch0 - Float(1200 * k * k)
            }
            fade = max(0, 1 - k * k)
            try? await Task.sleep(for: .seconds(duration / Double(steps)))
        }
        pause()
        timePitch.rate = rate0
        timePitch.pitch = pitch0
        fade = 1
    }

    /// Lowers the song to silence over `duration`, then stops it.
    public func fadeOutAndStop(_ duration: TimeInterval) async {
        let steps = 20
        for i in 1...steps {
            fade = 1 - Double(i) / Double(steps)
            try? await Task.sleep(for: .seconds(duration / Double(steps)))
        }
        pause()
        fade = 1
    }
}

/// Built outside the main actor so the audio thread can call it.
nonisolated func recordingTap(_ rec: TapRecorder) -> AVAudioNodeTapBlock {
    { @Sendable buf, _ in rec.write(buf) }
}

/// Integrated loudness, approximated as gated RMS of the full mix in dBFS.
enum Loudness {
    static let target = -18.0

    static func measure(_ urls: [URL]) -> Double? {
        var sum = 0.0, count = 0
        for url in urls {
            guard let file = try? AVAudioFile(forReading: url) else { continue }
            let chunk: AVAudioFrameCount = 1 << 15
            guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { continue }
            var blocks: [Double] = []
            while (try? file.read(into: buf, frameCount: chunk)) != nil, buf.frameLength > 0 {
                var s = 0.0
                for c in 0..<Int(buf.format.channelCount) {
                    guard let ch = buf.floatChannelData?[c] else { continue }
                    for i in stride(from: 0, to: Int(buf.frameLength), by: 4) { s += Double(ch[i] * ch[i]) }
                }
                blocks.append(s / Double(max(1, Int(buf.frameLength) / 4 * Int(buf.format.channelCount))))
            }
            let gate = (blocks.max() ?? 0) * 0.001
            for b in blocks where b > gate { sum += b; count += 1 }
        }
        guard count > 0, sum > 0 else { return nil }
        return 10 * log10(sum / Double(count))
    }

    static func gain(forDB db: Double) -> Double {
        max(0.5, min(2.0, pow(10, (target - db) / 20)))
    }
}

/// Live microphone with effects, routed to the chosen output on its own low-latency engine.
@MainActor
public final class MicEngine {
    private var engine = AVAudioEngine()
    /// False when only phones are used as mics: the Mac's own input is never opened.
    public private(set) var usesMacMic = true
    private var inputTouched = false
    private let reverb = AVAudioUnitReverb()
    private let delay = AVAudioUnitDelay()
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    private let eq = AVAudioUnitEQ(numberOfBands: 4)
    private let tuner = AVAudioUnitTimePitch()
    private let distortion = AVAudioUnitDistortion()
    private let doublerUnit = AVAudioUnitDelay()
    /// 0 disables the tuner so it adds no latency.
    public var correctionStrength: Double = 0 { didSet { guard correctionStrength != oldValue else { return }; tunerChanged(correctionStrength > 0 || oldValue > 0) } }
    /// Hard, fast correction; uses the same tuner.
    public var autoTune: Double = 0 { didSet { guard autoTune != oldValue else { return }; tunerChanged(autoTune > 0 || oldValue > 0) } }
    /// Semitones up or down.
    public var voicePitch: Double = 0 { didSet { guard voicePitch != oldValue else { return }; applyTunerPitch(); tunerChanged(voicePitch != 0 || oldValue != 0) } }
    public var doubler: Double = 0 { didSet { if doubler != oldValue { applyPreset() } } }
    public var telephone: Double = 0 { didSet { if telephone != oldValue { applyPreset() } } }
    public var robot: Double = 0 { didSet { if robot != oldValue { applyPreset() } } }
    public var correctionCents: Float = 0 { didSet { applyTunerPitch() } }
    /// Volume of the Mac's input when its channels are not mixed separately.
    public var inputVolume: Float = 1 { didSet { if usesMacMic, inputTouched { engine.inputNode.volume = inputVolume } } }
    private var inputFade: Task<Void, Never>?

    /// Glides the Mac's input to a volume in about 40 ms.
    func fadeInput(to target: Float) {
        inputFade?.cancel()
        let from = inputVolume
        guard abs(from - target) > 0.001, isRunning, usesMacMic else { inputVolume = target; return }
        inputFade = Task { [weak self] in
            for i in 1...5 {
                try? await Task.sleep(for: .milliseconds(8))
                guard let self, !Task.isCancelled else { return }
                self.inputVolume = from + (target - from) * Float(i) / 5
            }
        }
    }

    private var tunerOn = false
    var needsTuner: Bool { correctionStrength > 0 || autoTune > 0 || voicePitch != 0 }

    private func applyTunerPitch() {
        let limit: Float = autoTune > 0 ? 300 : 150
        tuner.pitch = Float(voicePitch * 100) + max(-limit, min(limit, correctionCents))
    }

    private func tunerChanged(_ touched: Bool) {
        guard touched else { return }
        tuner.bypass = !needsTuner
        if !needsTuner { correctionCents = 0 }
        if needsTuner != tunerOn, isRunning { stop(); try? start(macMic: usesMacMic) }
    }
    private let inputMixer = AVAudioMixerNode()
    private var aggregate: AudioDeviceID?
    private var configured = false
    public private(set) var isRunning = false
    public var level: Float { meter.value }
    private var recorder: TapRecorder?

    /// The voice with its effects, as the room hears it.
    func startRecording(to url: URL) {
        stopRecording()
        guard isRunning else { return }
        let rec = TapRecorder(url: url)
        recorder = rec
        let node = limiter
        try? objc {
            node.removeTap(onBus: 0)
            node.installTap(onBus: 0, bufferSize: 4096, format: nil, block: recordingTap(rec))
        }
    }

    func stopRecording() {
        guard let rec = recorder else { return }
        let node = limiter
        try? objc { node.removeTap(onBus: 0) }
        rec.close()
        recorder = nil
    }

    var inputLatency: TimeInterval { usesMacMic && inputTouched ? engine.inputNode.presentationLatency : 0 }
    /// Loudest sample since the mic started; exactly zero means macOS is feeding silence (access blocked).
    public var peakSinceStart: Float { meter.peak }
    public private(set) var deviceName: String?
    private let meter = LevelMeter()
    public let livePitch = LivePitch()
    /// One pitch tracker and meter per input channel (up to four mics on one interface).
    public let channelPitch = (0..<4).map { _ in LivePitch() }
    let channelMeters = (0..<4).map { _ in LevelMeter() }
    public private(set) var channelCount = 1
    /// When the engine last (re)started, so a silent first moment is not mistaken for blocked access.
    public private(set) var startedAt: Date?
    public var channelLevels: [Float] { channelMeters.prefix(channelCount).map(\.value) }
    /// Per-mic volume, used when the mics are mixed separately.
    public let mixGains = MixGains()
    /// Mix each channel with its own volume (adds about 40 ms of latency).
    public var separateMics = false { didSet { if separateMics != oldValue, isRunning { stop(); try? start(macMic: usesMacMic) } } }
    private var splitSource: AVAudioSourceNode?
    /// Wireless mics from phones, mixed in with the wired ones.
    let phones = PhoneMicReceiver()
    private var phoneSource: AVAudioSourceNode?
    private let ring = MonoRing()
    private var inputUID: String?
    private var outputUID: String?

    public var gain: Double = 0.8 { didSet { applyGain() } }
    /// Temporary cut while a howl is detected.
    public var duck: Double = 1 { didSet { applyGain() } }
    public var reverbMix: Double = 0.35 { didSet { reverb.wetDryMix = Float(reverbMix * 100) } }
    public var echo: Double = 0 { didSet { if echo != oldValue { applyPreset() } } }
    public var preset: MicPreset = .hall { didSet { if preset != oldValue { applyPreset() } } }

    private var loadedRoom: AVAudioUnitReverbPreset?

    private func applyGain() { engine.mainMixerNode.outputVolume = Float(gain * duck) }

    /// Each preset is a reverb room, an echo and a tone curve; the reverb amount slider scales the room.
    func applyPreset() {
        let room: AVAudioUnitReverbPreset
        var delayTime = 0.0, delayMix = 0.0, feedback = 0.0
        var presence: Float = 2.5, air: Float = 0
        switch preset {
        case .natural: room = .smallRoom; presence = 1
        case .studio: room = .mediumRoom; presence = 3; air = 2
        case .hall: room = .largeHall
        case .stadium: room = .cathedral; delayTime = 0.28; delayMix = 18; feedback = 25
        case .echo: room = .mediumHall; delayTime = 0.36; delayMix = 30; feedback = 40
        case .radio: room = .smallRoom; presence = 6; air = -10
        }
        // Loading a room cuts its tail: only when the room changes.
        if room != loadedRoom { reverb.loadFactoryPreset(room); loadedRoom = room }
        reverb.wetDryMix = Float(reverbMix * 100)
        let extra = echo * 35
        delay.delayTime = delayTime > 0 ? delayTime : 0.32
        delay.wetDryMix = Float(min(70, delayMix + extra))
        delay.feedback = Float(feedback > 0 ? feedback : 30)
        delay.bypass = delay.wetDryMix <= 0
        let phone = Float(max(0, min(1, telephone)))
        eq.bands[0].frequency = (preset == .radio ? 300 : 90) + phone * 360
        eq.bands[1].gain = presence + phone * 4
        eq.bands[2].gain = air
        eq.bands[2].bypass = air == 0 || phone > 0
        eq.bands[3].frequency = 16000 - phone * 12600
        eq.bands[3].bypass = phone == 0
        doublerUnit.wetDryMix = Float(doubler * 45)
        doublerUnit.bypass = doubler <= 0
        distortion.wetDryMix = Float(robot * 100)
        distortion.bypass = robot <= 0
    }

    /// A pure ring modulator: the other stages of Apple's distortion unit are turned off.
    private func setUpRobot() {
        let unit = distortion.audioUnit
        let params: [(AudioUnitParameterID, Float)] = [
            (kDistortionParam_DelayMix, 0), (kDistortionParam_DecimationMix, 0), (kDistortionParam_PolynomialMix, 0),
            (kDistortionParam_RingModFreq1, 55), (kDistortionParam_RingModFreq2, 110),
            (kDistortionParam_RingModBalance, 50), (kDistortionParam_RingModMix, 100), (kDistortionParam_SoftClipGain, -3),
        ]
        for (id, value) in params { AudioUnitSetParameter(unit, id, kAudioUnitScope_Global, 0, value, 0) }
    }

    public init() {
        reverb.loadFactoryPreset(.largeHall)
        reverb.wetDryMix = 35
        let low = eq.bands[0]
        low.filterType = .highPass
        low.frequency = 90
        low.bypass = false
        let presence = eq.bands[1]
        presence.filterType = .parametric
        presence.frequency = 3500
        presence.bandwidth = 1
        presence.gain = 2.5
        presence.bypass = false
        let air = eq.bands[2]
        air.filterType = .highShelf
        air.frequency = 9000
        air.bypass = true
        let cut = eq.bands[3]
        cut.filterType = .lowPass
        cut.frequency = 16000
        cut.bypass = true
        doublerUnit.delayTime = 0.028
        doublerUnit.feedback = 0
        doublerUnit.lowPassCutoff = 9000
        setUpRobot()
        AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.002, 0)
        applyPreset()
    }

    public func configure(inputUID: String?, outputUID: String?) {
        self.inputUID = inputUID
        self.outputUID = outputUID
        if isRunning { stop(); try? start(macMic: usesMacMic) }
    }

    /// Starts the mic chain. With `macMic` false only the phones feed it, and the Mac's input stays closed.
    public func start(macMic: Bool = true) throws {
        guard !isRunning else { return }
        do {
            try startOnce(macMic: macMic)
        } catch {
            // A device switched under us can leave the engine half set up: start over on a fresh one.
            if let aggregate { AudioDevices.destroyAggregate(aggregate) }
            aggregate = nil
            rebuildEngine()
            try startOnce(macMic: macMic)
        }
    }

    private func startOnce(macMic: Bool) throws {
        if !macMic, inputTouched { rebuildEngine() }
        usesMacMic = macMic
        if !macMic { return try startPhonesOnly() }
        inputTouched = true
        // On macOS one engine drives one device: a chosen mic and output are joined in a private aggregate.
        let inDev = AudioDevices.device(uid: inputUID)
        let outDev = AudioDevices.device(uid: outputUID)
        let defaultIn = AudioDevices.defaultDevice(input: true).flatMap { id in AudioDevices.all().first { $0.id == id } }
        deviceName = (inDev ?? defaultIn)?.name
        if inDev != nil || outDev != nil {
            let i = inDev ?? defaultIn
            let o = outDev ?? AudioDevices.defaultDevice(input: false).flatMap { id in AudioDevices.all().first { $0.id == id } }
            if let i, let o, let unit = engine.outputNode.audioUnit {
                if i.id == o.id {
                    AudioDevices.assign(o.id, to: unit)
                } else if let agg = AudioDevices.makeAggregate(inputUID: i.uid, outputUID: o.uid) {
                    aggregate = agg
                    AudioDevices.assign(agg, to: unit)
                }
            }
        }
        // Build the chain on the mic's real hardware format. The node's own output format can still hold
        // an older device's rate (44.1 kHz vs 48 kHz), and a tap on it then fails with "format mismatch".
        let hw = engine.inputNode.inputFormat(forBus: 0)
        guard hw.channelCount > 0, hw.sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: hw.sampleRate, channels: hw.channelCount)
        else { throw SeparationError.badAudio("no microphone") }
        let input = engine.inputNode
        let mixer = engine.mainMixerNode
        channelCount = max(1, min(4, Int(format.channelCount)))
        // A pitch shifter cannot sit downstream of the live input, so pitch correction takes the same
        // tap-and-replay path as separate mic volumes (about 40 ms more latency).
        let split = (separateMics && format.channelCount > 1) || needsTuner
        let tapBlock = Self.tap(meter, pitch: livePitch, channels: Array(zip(channelMeters, channelPitch)), sampleRate: format.sampleRate, ring: split ? ring : nil, gains: mixGains, dry: phones.dry)
        let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)!
        if split, splitSource == nil {
            splitSource = AVAudioSourceNode(format: mono, renderBlock: Self.render(ring))
        }
        let source = split ? splitSource : nil
        let phoneFormat = AVAudioFormat(standardFormatWithSampleRate: PhoneMicReceiver.sampleRate, channels: 1)!
        if phoneSource == nil { phoneSource = AVAudioSourceNode(format: phoneFormat, renderBlock: Self.render(phones)) }
        let phoneNode = phoneSource
        if let p = phoneNode, p.engine == nil { engine.attach(p) }
        let useTuner = split
        let eq = self.eq, reverb = self.reverb, engine = self.engine, inMixer = self.inputMixer, attach = !configured
        let delay = self.delay, limiter = self.limiter, tuner = self.tuner, distortion = self.distortion, doubler = self.doublerUnit
        tuner.bypass = !needsTuner
        let volume = inputVolume
        let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2)!
        try objc {
            if attach {
                engine.attach(inMixer)
                engine.attach(eq)
                engine.attach(tuner)
                engine.attach(delay)
                engine.attach(reverb)
                engine.attach(limiter)
                engine.attach(distortion)
                engine.attach(doubler)
            }
            if let source {
                if source.engine == nil { engine.attach(source) }
                engine.disconnectNodeOutput(input)
                engine.connect(source, to: inMixer, format: mono)
            } else {
                if let s = self.splitSource, s.engine != nil { engine.disconnectNodeOutput(s) }
                engine.connect(input, to: inMixer, format: format)
            }
            if let ps = phoneNode {
                engine.disconnectNodeOutput(ps)
                engine.connect(ps, to: inMixer, format: phoneFormat)
            }
            if useTuner {
                engine.connect(inMixer, to: tuner, format: stereo)
                engine.connect(tuner, to: eq, format: stereo)
            } else {
                engine.disconnectNodeOutput(tuner)
                engine.connect(inMixer, to: eq, format: stereo)
            }
            engine.connect(eq, to: distortion, format: stereo)
            engine.connect(distortion, to: doubler, format: stereo)
            engine.connect(doubler, to: delay, format: stereo)
            engine.connect(delay, to: reverb, format: stereo)
            engine.connect(reverb, to: limiter, format: stereo)
            engine.connect(limiter, to: mixer, format: stereo)
            input.volume = volume
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: tapBlock)
        }
        configured = true
        tunerOn = useTuner
        applyGain()
        shrinkIOBuffer()
        try objc { engine.prepare() }
        do {
            try engine.start()
        } catch {
            if let aggregate { AudioDevices.destroyAggregate(aggregate) }
            aggregate = nil
            throw error
        }
        isRunning = true
        startedAt = .now
    }

    /// A fresh engine that has never opened the Mac's input (an engine keeps its input once touched).
    private func rebuildEngine() {
        let nodes: [AVAudioNode?] = [inputMixer, eq, tuner, distortion, doublerUnit, delay, reverb, limiter, splitSource, phoneSource]
        let old = engine
        try? objc {
            old.stop()
            if self.inputTouched { old.inputNode.removeTap(onBus: 0) }
            for n in nodes.compactMap({ $0 }) where n.engine === old { old.detach(n) }
        }
        engine = AVAudioEngine()
        configured = false
        inputTouched = false
    }

    /// What the chain adds after a voice is mixed in: effects plus the output as macOS reports it.
    var chainLatency: TimeInterval {
        guard isRunning else { return 0 }
        var nodes: [AVAudioNode] = [inputMixer, eq, distortion, doublerUnit, delay, reverb, limiter]
        if tunerOn { nodes.append(tuner) }
        return nodes.reduce(0) { $0 + max(0, $1.latency) } + max(0, engine.outputNode.presentationLatency)
    }

    var outputDevice: AudioDevice? {
        let all = AudioDevices.all()
        if let uid = outputUID, let d = all.first(where: { $0.uid == uid }) { return d }
        return AudioDevices.defaultDevice(input: false).flatMap { id in all.first { $0.id == id } }
    }

    /// 128 frames (under 3 ms at 48 kHz) instead of the default 512, so the voice leaves the speakers sooner.
    private func shrinkIOBuffer() {
        if let unit = engine.outputNode.audioUnit { AudioDevices.setBufferSize(unit: unit, frames: 128) }
        if usesMacMic, let unit = engine.inputNode.audioUnit { AudioDevices.setBufferSize(unit: unit, frames: 128) }
    }

    private func startPhonesOnly() throws {
        if let o = AudioDevices.device(uid: outputUID), let unit = engine.outputNode.audioUnit { AudioDevices.assign(o.id, to: unit) }
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let stereo = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 48000, channels: 2)!
        let phoneFormat = AVAudioFormat(standardFormatWithSampleRate: PhoneMicReceiver.sampleRate, channels: 1)!
        if phoneSource == nil { phoneSource = AVAudioSourceNode(format: phoneFormat, renderBlock: Self.render(phones)) }
        guard let ps = phoneSource else { return }
        channelCount = 0
        deviceName = nil
        let engine = self.engine, inMixer = self.inputMixer, eq = self.eq, delay = self.delay, reverb = self.reverb
        let limiter = self.limiter, tuner = self.tuner, attach = !configured
        let distortion = self.distortion, doubler = self.doublerUnit, useTuner = needsTuner
        tuner.bypass = !useTuner
        try objc {
            if attach {
                for n in [inMixer, eq, tuner, distortion, doubler, delay, reverb, limiter] as [AVAudioNode] { engine.attach(n) }
            }
            if ps.engine == nil { engine.attach(ps) }
            engine.disconnectNodeOutput(ps)
            engine.connect(ps, to: inMixer, format: phoneFormat)
            if useTuner {
                engine.connect(inMixer, to: tuner, format: stereo)
                engine.connect(tuner, to: eq, format: stereo)
            } else {
                engine.disconnectNodeOutput(tuner)
                engine.connect(inMixer, to: eq, format: stereo)
            }
            engine.connect(eq, to: distortion, format: stereo)
            engine.connect(distortion, to: doubler, format: stereo)
            engine.connect(doubler, to: delay, format: stereo)
            engine.connect(delay, to: reverb, format: stereo)
            engine.connect(reverb, to: limiter, format: stereo)
            engine.connect(limiter, to: engine.mainMixerNode, format: stereo)
        }
        configured = true
        tunerOn = useTuner
        applyGain()
        shrinkIOBuffer()
        try objc { engine.prepare() }
        try engine.start()
        isRunning = true
        startedAt = .now
    }

    public func stop() {
        guard isRunning else { return }
        if usesMacMic { engine.inputNode.removeTap(onBus: 0) }
        engine.stop()
        isRunning = false
        meter.value = 0
        meter.reset()
        if let aggregate { AudioDevices.destroyAggregate(aggregate) }
        aggregate = nil
    }

    nonisolated static func tap(_ meter: LevelMeter, pitch: LivePitch, channels: [(LevelMeter, LivePitch)], sampleRate: Double, ring: MonoRing?, gains: MixGains, dry: DryTaps) -> AVAudioNodeTapBlock {
        { @Sendable buf, _ in
            guard let data = buf.floatChannelData else { return }
            let n = Int(buf.frameLength)
            let count = min(channels.count, Int(buf.format.channelCount))
            var loudest: Float = 0
            var loudestChannel = 0
            for c in 0..<count {
                let ch = data[c]
                var peak: Float = 0
                for i in 0..<n { peak = max(peak, abs(ch[i])) }
                channels[c].0.value = peak
                if count > 1 { channels[c].1.process(ch, count: n, sampleRate: buf.format.sampleRate) }
                if peak > loudest { loudest = peak; loudestChannel = c }
            }
            meter.value = loudest
            pitch.process(data[loudestChannel], count: n, sampleRate: buf.format.sampleRate)
            if dry.active {
                for c in 0..<count { dry.feed("input-\(c)", data[c], n, buf.format.sampleRate) }
                dry.feed("input-any", data[loudestChannel], n, buf.format.sampleRate)
            }
            if let ring {
                let g = gains.glide()
                var mixed = [Float](repeating: 0, count: n)
                for c in 0..<count {
                    let ch = data[c], k = c < g.count ? g[c] : (from: 1, to: 1)
                    let step = (k.to - k.from) / Float(max(1, n))
                    for i in 0..<n { mixed[i] += ch[i] * (k.from + step * Float(i)) }
                }
                ring.write(mixed)
            }
        }
    }

    nonisolated static func render(_ phones: PhoneMicReceiver) -> AVAudioSourceNodeRenderBlock {
        { _, _, frames, list -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(list)
            guard let out = abl.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            phones.render(into: out, count: Int(frames))
            return noErr
        }
    }

    nonisolated static func render(_ ring: MonoRing) -> AVAudioSourceNodeRenderBlock {
        { _, _, frames, list -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(list)
            guard let out = abl.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            ring.read(into: out, count: Int(frames))
            return noErr
        }
    }
}

public final class MixGains: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Float] = [1, 1, 1, 1]
    public var values: [Float] {
        get { lock.withLock { _values } }
        set { lock.withLock { _values = newValue } }
    }

    private var reached: [Float] = [1, 1, 1, 1]
    /// Volumes for the next buffer: from where the last one ended to the wanted ones, so a change never clicks.
    func glide() -> [(from: Float, to: Float)] {
        lock.withLock {
            defer { reached = _values }
            return _values.enumerated().map { (reached.indices.contains($0.offset) ? reached[$0.offset] : $0.element, $0.element) }
        }
    }
}

/// Hands the mixed mics from the input tap to the playback graph, with a small cushion.
/// With `window` set, it also measures the smallest backlog left after each read over that many samples
/// and skips whatever stays above `cushion`, so a Wi-Fi burst or clock drift never leaves the voice late.
final class MonoRing: @unchecked Sendable {
    private let lock = NSLock()
    private var buf = [Float](repeating: 0, count: 1 << 15)
    private var readPos = 0
    private var available = 0
    private let cushion: Int
    private let ceiling: Int
    private let window: Int
    private var lowWater = Int.max
    private var sinceCheck = 0
    private var fill: Double = 0

    /// Samples waiting on average, which is how late the ring keeps the audio.
    var averageQueued: Double { lock.withLock { fill } }

    /// Keeps about `cushion` samples queued and drops the oldest audio once more than `ceiling` pile up.
    init(cushion: Int = 1536, ceiling: Int = 4608, window: Int = 0) {
        self.cushion = cushion
        self.ceiling = ceiling
        self.window = window
    }

    func write(_ s: [Float]) {
        lock.withLock {
            for x in s {
                buf[(readPos + available) % buf.count] = x
                if available < buf.count { available += 1 } else { readPos = (readPos + 1) % buf.count }
            }
            if available > ceiling { skip(available - cushion) }
        }
    }

    func read(into out: UnsafeMutablePointer<Float>, count: Int) {
        lock.withLock {
            let n = min(count, available)
            for i in 0..<n { out[i] = buf[(readPos + i) % buf.count] }
            for i in n..<count { out[i] = 0 }
            readPos = (readPos + n) % buf.count
            available -= n
            fill += (Double(available) - fill) * 0.02
            guard window > 0 else { return }
            lowWater = min(lowWater, available)
            sinceCheck += count
            if sinceCheck >= window {
                if lowWater > cushion { skip(lowWater - cushion) }
                lowWater = Int.max
                sinceCheck = 0
            }
        }
    }

    /// Drops `n` of the oldest samples, crossfading over the cut so it does not click.
    private func skip(_ n: Int) {
        let fade = min(32, available - n)
        let size = buf.count
        for i in 0..<max(0, fade) {
            let t = Float(i + 1) / Float(fade + 1)
            let a = buf[(readPos + i) % size], b = buf[(readPos + n + i) % size]
            buf[(readPos + n + i) % size] = a * (1 - t) + b * t
        }
        readPos = (readPos + n) % size
        available -= n
    }
}

final class LevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Float = 0
    private var _peak: Float = 0
    var value: Float {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue; _peak = max(_peak, newValue) } }
    }
    var peak: Float { lock.withLock { _peak } }
    func reset() { lock.withLock { _peak = 0 } }
}
#endif
