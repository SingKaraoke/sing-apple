#if os(macOS)
import AVFoundation
import Foundation
import Speech

/// Streams one player's dry voice into Apple's on-device recognizer and reports the words heard so far.
/// The analyzer warms up before the music stops; audio only flows once `listen()` is called.
@MainActor
final class QuizListener {
    let playerID: String
    let sourceID: String
    private let taps: DryTaps
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var feeder: Feeder?
    private var finalized: [String] = []
    private var volatile: [String] = []
    private(set) var listening = false
    /// Called with every change of the words heard.
    var onWords: (([String]) -> Void)?

    init(playerID: String, sourceID: String, taps: DryTaps) {
        self.playerID = playerID
        self.sourceID = sourceID
        self.taps = taps
    }

    var words: [String] { finalized + volatile }

    /// The recognizer's locale for a song language, after downloading its model if needed; nil when unsupported.
    static func prepare(language: String, progress: @escaping @Sendable (Double) -> Void) async -> Locale? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { return nil }
        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
                let p = request.progress
                let watch = Task {
                    while !Task.isCancelled, !p.isFinished {
                        progress(p.fractionCompleted)
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                }
                try await request.downloadAndInstall()
                watch.cancel()
            }
            progress(1)
            return locale
        } catch {
            return nil
        }
    }

    /// Readies the analyzer, biased towards the whole song's vocabulary (never the answer alone).
    func warmUp(locale: Locale, vocabulary: [String]) async throws {
        guard analyzer == nil else { return }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechAligner.AlignError.unsupportedLanguage(locale.identifier)
        }
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(vocabulary.prefix(200))
            try? await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        self.continuation = continuation
        feeder = Feeder(target: format, continuation: continuation)
        resultsTask = Task { [weak self] in
            do {
                for try await r in transcriber.results {
                    let text = String(r.text.characters)
                    let parts = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    guard let self else { return }
                    if r.isFinal {
                        self.finalized += parts
                        self.volatile = []
                    } else {
                        self.volatile = parts
                    }
                    if self.listening { self.onWords?(self.words) }
                }
            } catch {}
        }
    }

    /// Opens the mic: from now on what the player sings is recognized.
    func listen() {
        guard let feeder else { return }
        finalized = []
        volatile = []
        listening = true
        taps.set(sourceID) { p, n, rate in feeder.push(p, count: n, rate: rate) }
    }

    /// Opens the mic again after a replay, keeping the words already heard.
    func resume() {
        guard let feeder else { return }
        listening = true
        taps.set(sourceID) { p, n, rate in feeder.push(p, count: n, rate: rate) }
    }

    /// Stops hearing without closing the analyzer, for a replay of the music.
    func mute() {
        listening = false
        taps.set(sourceID, nil)
    }

    func stop() {
        mute()
        continuation?.finish()
        continuation = nil
        resultsTask?.cancel()
        resultsTask = nil
        if let a = analyzer { Task { await a.cancelAndFinishNow() } }
        analyzer = nil
        feeder = nil
    }

    /// Converts mono float buffers from the audio threads to the analyzer's format.
    final class Feeder: @unchecked Sendable {
        let target: AVAudioFormat
        let continuation: AsyncStream<AnalyzerInput>.Continuation
        private let lock = NSLock()
        private var converter: AVAudioConverter?
        private var sourceRate: Double = 0

        init(target: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
            self.target = target
            self.continuation = continuation
        }

        func push(_ samples: UnsafePointer<Float>, count: Int, rate: Double) {
            lock.withLock {
                guard count > 0, let inFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
                      let input = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(count)) else { return }
                input.frameLength = AVAudioFrameCount(count)
                input.floatChannelData![0].update(from: samples, count: count)
                if converter == nil || sourceRate != rate {
                    converter = AVAudioConverter(from: inFormat, to: target)
                    sourceRate = rate
                }
                guard let converter else { return }
                let capacity = AVAudioFrameCount(Double(count) * target.sampleRate / rate + 64)
                guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
                var fed = false
                var error: NSError?
                converter.convert(to: out, error: &error) { _, status in
                    if fed { status.pointee = .noDataNow; return nil }
                    fed = true
                    status.pointee = .haveData
                    return input
                }
                if out.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: out)) }
            }
        }
    }
}
#endif
