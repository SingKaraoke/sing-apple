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
    private var legacyRequest: SFSpeechAudioBufferRecognitionRequest?
    private var legacyTask: SFSpeechRecognitionTask?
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

    /// The recognizer that serves a language, best first.
    enum Engine: Sendable, Equatable {
        case transcriber(Locale)
        case dictation(Locale)
        /// The older on-device recognizer, for languages the new ones do not know.
        case legacy(Locale)

        var locale: Locale {
            switch self {
            case .transcriber(let l), .dictation(let l), .legacy(let l): l
            }
        }
    }

    /// The region asked for a bare language code; the system would otherwise pick any ("fr" gave Canadian French).
    static func preferredLocale(_ language: String) -> Locale {
        let code = String(language.prefix(2)).lowercased()
        let regions = ["fr": "fr_FR", "en": "en_US", "es": "es_ES", "de": "de_DE", "it": "it_IT", "pt": "pt_PT", "ja": "ja_JP", "zh": "zh_CN", "ko": "ko_KR", "nl": "nl_NL", "ru": "ru_RU"]
        return Locale(identifier: language.count > 2 ? language : regions[code] ?? code)
    }

    /// The recognizer for a song language, after downloading its model if needed; nil when nothing on this Mac knows it.
    static func prepare(language: String, progress: @escaping @Sendable (Double) -> Void) async -> Engine? {
        let wanted = preferredLocale(language)
        func install(_ modules: [any SpeechModule]) async -> Bool {
            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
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
                return true
            } catch {
                return false
            }
        }
        if SpeechTranscriber.isAvailable, let l = await SpeechTranscriber.supportedLocale(equivalentTo: wanted),
           await install([SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])]) {
            return .transcriber(l)
        }
        if let l = await DictationTranscriber.supportedLocale(equivalentTo: wanted),
           await install([DictationTranscriber(locale: l, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])]) {
            return .dictation(l)
        }
        if let r = SFSpeechRecognizer(locale: wanted), r.supportsOnDeviceRecognition {
            let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
            if status == .authorized { return .legacy(wanted) }
        }
        return nil
    }

    /// Readies the recognizer, biased towards the whole song's vocabulary (never the answer alone).
    func warmUp(engine: Engine, vocabulary: [String]) async throws {
        guard analyzer == nil, legacyTask == nil else { return }
        switch engine {
        case .transcriber(let locale):
            let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
            try await startAnalyzer(t, vocabulary: vocabulary, locale: locale) {
                for try await r in t.results { await self.heard(String(r.text.characters), final: r.isFinal) }
            }
        case .dictation(let locale):
            let t = DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
            try await startAnalyzer(t, vocabulary: vocabulary, locale: locale) {
                for try await r in t.results { await self.heard(String(r.text.characters), final: r.isFinal) }
            }
        case .legacy(let locale):
            guard let recognizer = SFSpeechRecognizer(locale: locale) else { throw SpeechAligner.AlignError.unsupportedLanguage(locale.identifier) }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.contextualStrings = Array(vocabulary.prefix(100))
            let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
            feeder = Feeder(target: format) { request.append($0) }
            legacyRequest = request
            // The old recognizer gives the whole phrase each time: it stands for what is heard now.
            legacyTask = recognizer.recognitionTask(with: request) { [weak self] result, _ in
                guard let result else { return }
                let text = result.bestTranscription.formattedString
                Task { @MainActor [weak self] in self?.heard(text, final: false) }
            }
        }
    }

    private func startAnalyzer(_ module: some SpeechModule, vocabulary: [String], locale: Locale, results: @escaping @Sendable () async throws -> Void) async throws {
        let analyzer = SpeechAnalyzer(modules: [module])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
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
        feeder = Feeder(target: format) { continuation.yield(AnalyzerInput(buffer: $0)) }
        resultsTask = Task { do { try await results() } catch {} }
    }

    private func heard(_ text: String, final: Bool) {
        let parts = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if final {
            finalized += parts
            volatile = []
        } else {
            volatile = parts
        }
        if listening { onWords?(words) }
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
        legacyRequest?.endAudio()
        legacyTask?.cancel()
        legacyRequest = nil
        legacyTask = nil
    }

    /// Converts mono float buffers from the audio threads to the recognizer's format.
    final class Feeder: @unchecked Sendable {
        let target: AVAudioFormat
        let output: (AVAudioPCMBuffer) -> Void
        private let lock = NSLock()
        private var converter: AVAudioConverter?
        private var sourceRate: Double = 0

        init(target: AVAudioFormat, output: @escaping (AVAudioPCMBuffer) -> Void) {
            self.target = target
            self.output = output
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
                if out.frameLength > 0 { output(out) }
            }
        }
    }
}
#endif
