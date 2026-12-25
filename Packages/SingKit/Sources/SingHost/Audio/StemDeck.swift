#if os(macOS)
import AVFoundation
import Foundation

/// Plays a passage of a song from its separate stems in step, each with its own volume, on the songs' output.
/// The last stem (the voice) can be pitched up. Used by the blind test, apart from the player of the songs.
@MainActor
final class StemDeck {
    private let engine: AVAudioEngine
    private let players = (0..<4).map { _ in AVAudioPlayerNode() }
    private let mixer = AVAudioMixerNode()
    private let pitch = AVAudioUnitTimePitch()
    private var files: [AVAudioFile] = []
    private var from: Double = 0
    private var until: Double = 0
    private var startedAt: Double = 0
    private var generation = 0
    private var fades: [Task<Void, Never>?] = Array(repeating: nil, count: 5)
    private(set) var isPlaying = false
    private(set) var paused = false

    var volume: Double = 1 { didSet { mixer.outputVolume = Float(volume) } }

    init(engine: AVAudioEngine) { self.engine = engine }

    /// `semitones`: for the last file only; nil leaves it as recorded.
    func load(_ urls: [URL], semitones: Int? = nil) throws {
        stop()
        files = try urls.prefix(4).map { try AVAudioFile(forReading: $0) }
        let engine = engine, players = players, mixer = mixer, pitch = pitch, files = files
        try objc {
            if mixer.engine == nil {
                engine.attach(mixer)
                engine.attach(pitch)
                for p in players { engine.attach(p) }
                engine.connect(mixer, to: engine.mainMixerNode, fromBus: 0, toBus: engine.mainMixerNode.nextAvailableInputBus, format: nil)
            }
            engine.disconnectNodeOutput(pitch)
            for p in players { engine.disconnectNodeOutput(p) }
            for (i, f) in files.enumerated() {
                if semitones != nil, i == files.count - 1 {
                    engine.connect(players[i], to: pitch, format: f.processingFormat)
                    engine.connect(pitch, to: mixer, fromBus: 0, toBus: i, format: f.processingFormat)
                } else {
                    engine.connect(players[i], to: mixer, fromBus: 0, toBus: i, format: f.processingFormat)
                }
            }
        }
        pitch.pitch = Float((semitones ?? 0) * 100)
        mixer.outputVolume = Float(volume)
        for i in files.indices { players[i].volume = 1 }
    }

    var duration: Double { files.first.map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0 }

    /// Where the passage is, in song time.
    var position: Double {
        guard isPlaying, let n = players.first, let t = n.lastRenderTime, let p = n.playerTime(forNodeTime: t) else { return startedAt }
        return min(until, startedAt + max(0, Double(p.sampleTime) / p.sampleRate))
    }

    func play(from: Double, until: Double) throws {
        guard !files.isEmpty else { return }
        halt()
        self.from = from
        self.until = min(until, duration)
        startedAt = max(0, from)
        paused = false
        guard self.until - startedAt > 0.02 else { return }
        if !engine.isRunning { try engine.start() }
        generation += 1
        let gen = generation
        for (i, f) in files.enumerated() {
            let rate = f.processingFormat.sampleRate
            let first = AVAudioFramePosition(startedAt * rate)
            let count = min(f.length - first, AVAudioFramePosition((self.until - startedAt) * rate))
            guard count > 0 else { continue }
            if i == 0 {
                players[i].scheduleSegment(f, startingFrame: first, frameCount: AVAudioFrameCount(count), at: nil, completionCallbackType: .dataPlayedBack, completionHandler: PlaybackEngine.completion { [weak self] in
                    guard let self, self.generation == gen else { return }
                    self.startedAt = self.until
                    self.isPlaying = false
                })
            } else {
                players[i].scheduleSegment(f, startingFrame: first, frameCount: AVAudioFrameCount(count), at: nil)
            }
        }
        let at = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.06))
        let on = players.prefix(files.count)
        try objc { for p in on { p.play(at: at) } }
        isPlaying = true
    }

    /// Volume of one stem, reached over `seconds` so nothing clicks.
    func setVolume(_ i: Int, _ v: Double, over seconds: Double = 0) {
        guard players.indices.contains(i) else { return }
        glide(i, node: players[i], to: Float(v), over: seconds)
    }

    private func glide(_ slot: Int, node: AVAudioPlayerNode, to v: Float, over seconds: Double) {
        fades[slot]?.cancel()
        guard seconds > 0 else { node.volume = v; return }
        let start = node.volume
        fades[slot] = Task {
            for k in 1...10 {
                try? await Task.sleep(for: .seconds(seconds / 10))
                guard !Task.isCancelled else { return }
                node.volume = start + (v - start) * Float(k) / 10
            }
        }
    }

    func pause() {
        guard isPlaying else { return }
        startedAt = position
        halt()
        paused = true
    }

    func resume() {
        guard paused else { return }
        let end = until, first = from
        try? play(from: startedAt, until: end)
        from = first
    }

    /// Dips to silence, then stops.
    func fadeOut(_ seconds: Double) async {
        guard isPlaying else { return }
        let full = Float(volume)
        for k in 1...12 {
            mixer.outputVolume = full * Float(12 - k) / 12
            try? await Task.sleep(for: .seconds(seconds / 12))
        }
        stop()
        mixer.outputVolume = full
    }

    private func halt() {
        generation += 1
        isPlaying = false
        for p in players where p.engine != nil { p.stop() }
    }

    func stop() {
        for t in fades { t?.cancel() }
        halt()
        paused = false
        startedAt = 0
    }
}
#endif
