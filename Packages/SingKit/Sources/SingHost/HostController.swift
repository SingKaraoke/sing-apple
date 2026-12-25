#if os(macOS)
import AppKit
import AVFoundation
import CryptoKit
import Foundation
import GRDB
import IOKit.pwr_mgt
import Observation
import SingCore

/// The Mac's brain: library, queue, playback, lyrics, pads and history, all on the main actor.
@MainActor
@Observable
public final class HostController: HostAPI {
    public let paths: SingPaths
    public let database: SingDatabase
    public let library: LibraryStore
    public let antraDownloads: AntraDownloadCoordinator
    public let lyricsService: LyricsService
    public let stats: StatsService
    let separation: SeparationQueue
    @ObservationIgnored let playback = PlaybackEngine()
    @ObservationIgnored let mic = MicEngine()
    @ObservationIgnored var server: SingServer?
    @ObservationIgnored let bonjour = BonjourAdvertiser()
    @ObservationIgnored var broadcastTask: Task<Void, Never>?
    @ObservationIgnored var tickTask: Task<Void, Never>?
    @ObservationIgnored var currentPlay: PlayRecord?
    @ObservationIgnored let requestedPort: Int
    @ObservationIgnored let advertise: Bool

    public private(set) var songs: [SongSummary] = []
    public private(set) var artworkFiles: [SongID: URL] = [:]
    public internal(set) var queue = QueueModel()
    public internal(set) var nowPlaying = NowPlaying() {
        didSet { if nowPlaying.state != oldValue.state { updateCue(from: oldValue.state) } }
    }
    public internal(set) var lyrics: Lyrics? {
        didSet { if lyrics != oldValue { refreshDisplayPitch() } }
    }
    public private(set) var pitchTrack: PitchTrack? {
        didSet { refreshDisplayPitch() }
    }
    /// The trend shown on the TV; scoring keeps the detailed melody.
    public private(set) var displayPitch: PitchTrack?
    @ObservationIgnored public private(set) var livePoints: [LivePitchPoint] = []
    @ObservationIgnored public private(set) var liveScore: Int?
    /// One live line per singer while several mics are on.
    @ObservationIgnored public internal(set) var liveVoices: [LiveVoice] = []
    @ObservationIgnored var voiceTracks: [String: VoiceTrack] = [:]
    @ObservationIgnored var partRangeCache: [String: [(Double, Double)]] = [:]
    @ObservationIgnored var scoreHits = 0
    @ObservationIgnored var scoreFrames = 0
    @ObservationIgnored var pitchTask: Task<Void, Never>?
    @ObservationIgnored var scoreKeeper = ScoreKeeper()
    public internal(set) var lastResult: PerformanceResult?
    public private(set) var singers: [Singer] = []
    public internal(set) var session: SessionInfo?
    public internal(set) var preparing: [SongID: Double] = [:]
    public internal(set) var connectedPads: [PadIdentity] = []
    public private(set) var importProgress: (done: Int, total: Int)?
    public internal(set) var lastError: String?
    public private(set) var countdownEnd: Date?
    public private(set) var serverRunning = false
    @ObservationIgnored var ownerPINHash: String?
    @ObservationIgnored var ownerTokens: [String: Date] = [:]
    @ObservationIgnored var pinAttempts: [String: AttemptGuard] = [:]
    @ObservationIgnored var pairGuard = AttemptGuard()
    @ObservationIgnored var evicted = Set<SongID>()
    @ObservationIgnored var lowDiskWarned = false
    @ObservationIgnored var processingStartedAt: Date?
    @ObservationIgnored var lastStorageCheck = Date.distantPast
    /// The last moment a song or a quiz game was on.
    @ObservationIgnored var lastActivity = Date.now
    /// Counts song changes: loading that finishes after another song was asked for is dropped.
    @ObservationIgnored var playGeneration = 0
    /// Set by the app: the TV window is on a screen.
    @ObservationIgnored public var tvVisible = false
    /// What people are asked to do during the sound check; nil when none runs.
    public internal(set) var soundCheckStep: SoundCheckStep?
    @ObservationIgnored var pausedAt: Date?
    /// How many songs away each queued entry was last told it is.
    @ObservationIgnored var toldUpcoming: [String: Int] = [:]
    /// The queue entry whose audio is loaded or being loaded, so two signals never start it twice.
    @ObservationIgnored var startingEntry: String?
    @ObservationIgnored var songPrefs: [SongID: SongPrefs] = [:]
    @ObservationIgnored var take: RecordingTake?
    public internal(set) var tonightBoard: [RankedName] = []
    public internal(set) var recap: PartyRecap? {
        didSet { if (recap == nil) != (oldValue == nil) { updateCue(from: nowPlaying.state) } }
    }
    public internal(set) var funFacts: [String] = []
    @ObservationIgnored var meterTask: Task<Void, Never>?
    @ObservationIgnored var channelKeepers = (0..<4).map { _ in ScoreKeeper() }
    /// One score per phone or tablet used as a mic, by pad id.
    @ObservationIgnored var phoneKeepers: [String: ScoreKeeper] = [:]
    @ObservationIgnored var usedLoop = false
    @ObservationIgnored var inMaintenance = false
    @ObservationIgnored var uploads: [PendingUpload] = []
    @ObservationIgnored var resumeAt: (SongID, Double)?
    @ObservationIgnored var padBattery: [String: Double] = [:]
    @ObservationIgnored var padLastActive: [String: Date] = [:]
    @ObservationIgnored var singerUnlocks: [SingerID: Set<String>] = [:]
    @ObservationIgnored var singerPinAttempts: [SingerID: AttemptGuard] = [:]
    @ObservationIgnored var sleepAssertion: IOPMAssertionID = 0
    public internal(set) var isReplaying = false
    /// Karaoke or the quiz; nil while every screen asks which one at launch.
    public internal(set) var mode: AppMode?
    /// The quiz game in progress, finished or suspended.
    public internal(set) var quiz: QuizEngine?
    @ObservationIgnored var quizTask: Task<Void, Never>?
    @ObservationIgnored var quizListeners: [String: QuizListener] = [:]
    @ObservationIgnored var quizPool: [QuizCandidate] = []
    @ObservationIgnored var quizThemeSongs: [String: [SongID]] = [:]
    @ObservationIgnored var quizBlanks: [QuizBlankPlan] = []
    @ObservationIgnored var quizBlankIndex = 0
    @ObservationIgnored var quizLyrics: Lyrics?
    @ObservationIgnored var quizSongRecord: SongRecord?
    @ObservationIgnored var quizLocale: Locale?
    /// The recognizer engine ready for `quizLocale`, and the preparation of the song's language under way.
    @ObservationIgnored var quizRecognizer: QuizListener.Engine?
    @ObservationIgnored var quizRecognitionLanguage: String?
    @ObservationIgnored var quizRecognitionTask: Task<Void, Never>?
    /// The song's language for the judge, found from its lyrics when the quiz starts it.
    @ObservationIgnored var quizSongLanguage: String?
    /// Finale: the step the first planned blank of the song is for.
    @ObservationIgnored var quizBlankBase = 0
    /// Cagnottes between games, by player key.
    @ObservationIgnored var quizBanks: [String: Int] = [:]
    @ObservationIgnored var quizGameRow: Int64?
    @ObservationIgnored var quizOwnsPlayback = false
    @ObservationIgnored var quizSwitchPending = false
    @ObservationIgnored var quizLastTranscript: [String: Date] = [:]
    @ObservationIgnored var quizLastStateSend = Date.distantPast
    @ObservationIgnored var quizSkipWait: (() -> Void)?
    @ObservationIgnored var quizReplayPending = false
    @ObservationIgnored var quizPausedAt: Double?
    /// Players being listened to when the game was paused.
    @ObservationIgnored var quizPausedListening: Set<String> = []
    /// Players whose mic was on when the music before the blank started again.
    @ObservationIgnored var quizReplayListening: Set<String> = []
    /// A game left when switching back to karaoke, picked up by "Reprendre la partie".
    public internal(set) var quizSuspended: QuizEngine?
    @ObservationIgnored var quizChampion: QuizChampion?
    /// "Le Grand Show" in progress, and one set aside.
    public internal(set) var show: ShowGame?
    public internal(set) var showSuspended: ShowGame?
    @ObservationIgnored var showTask: Task<Void, Never>?
    @ObservationIgnored var showSkipWait: (() -> Void)?
    /// The show plays the song in `nowPlaying`: its end belongs to the show.
    @ObservationIgnored var showSinging = false
    @ObservationIgnored var showSongOver = false
    /// The evening handed the room to "La Suite !" for a segment.
    @ObservationIgnored var showHostsQuiz = false
    /// Time counted for the blind test question, pauses and buzzes left out.
    @ObservationIgnored var showElapsed = 0.0
    @ObservationIgnored var showOpenedAt = Date.distantPast
    @ObservationIgnored var showPausedAt: Date?
    /// Songs of tonight's blind tests, never asked twice.
    @ObservationIgnored var showNight = ShowNight()
    @ObservationIgnored var showDeck: StemDeck?
    @ObservationIgnored var showRecognizer: (language: String, engine: QuizListener.Engine?)?
    @ObservationIgnored var showListener: QuizListener?
    @ObservationIgnored var showSingAnswer: Bool?
    /// Mic of each player, while a singing game is on.
    @ObservationIgnored var showSources: [String: String] = [:]
    @ObservationIgnored var showKeepers: [String: ScoreKeeper] = [:]
    /// Only these mics are heard; nil leaves them all to their own volume. The chosen volumes and mutes are never touched.
    @ObservationIgnored var micGate: Set<String>? { didSet { if micGate != oldValue { applySourceGains() } } }
    @ObservationIgnored var liveBattle: LiveBattle?
    @ObservationIgnored var showBuzzTask: Task<Void, Never>?
    /// Missing words: the voice is silent over the hidden line.
    @ObservationIgnored var showMuted = false
    /// "Replay" keeps the song.
    @ObservationIgnored var showSameSong: SongID?
    /// Mode asked for while a karaoke song finishes.
    @ObservationIgnored var pendingMode: AppMode = .quiz
    @ObservationIgnored var howlSince: Date?
    @ObservationIgnored var howlMidi: Float?
    @ObservationIgnored var duckUntil: Date?
    public internal(set) var processingHeld = false
    public internal(set) var restUntil: Date?
    public var hostCode: String
    public var guestCode: String
    public var settings: SingSettings {
        didSet {
            guard settings != oldValue else { return }
            if settings.network.bonjourName != oldValue.network.bonjourName { readvertise() }
            applySettings(from: oldValue)
            schedulePersistSettings()
            scheduleBroadcast()
        }
    }
    public var outputDeviceUID: String? {
        didSet { UserDefaults.standard.set(outputDeviceUID, forKey: "outputDeviceUID"); playback.setOutputDevice(uid: outputDeviceUID); mic.configure(inputUID: inputDeviceUID, outputUID: outputDeviceUID) }
    }
    /// Headphones or a second output that plays the song (with some guide vocal) for the singer only.
    public var monitorDeviceUID: String? = UserDefaults.standard.string(forKey: "monitorDeviceUID") {
        didSet {
            UserDefaults.standard.set(monitorDeviceUID, forKey: "monitorDeviceUID")
            configureMonitor()
        }
    }

    func configureMonitor() {
        guard let uid = monitorDeviceUID, uid != outputDeviceUID else { playback.mirror = nil; return }
        let m = PlaybackEngine()
        m.setOutputDevice(uid: uid)
        m.volume = 1
        playback.mirror = m
    }

    public var inputDeviceUID: String? {
        didSet { UserDefaults.standard.set(inputDeviceUID, forKey: "inputDeviceUID"); mic.configure(inputUID: inputDeviceUID, outputUID: outputDeviceUID) }
    }
    public var lyricOffset: Double = UserDefaults.standard.double(forKey: "lyricOffset") {
        didSet { UserDefaults.standard.set(lyricOffset, forKey: "lyricOffset") }
    }

    public var micLevel: Float { mic.level }
    public var micRunning: Bool { mic.isRunning }
    public var serverName: String { Host.current().localizedName ?? "Sing! Mac" }
    public var port: Int { server?.port ?? requestedPort }

    public init(paths: SingPaths = .default, modelURL: URL? = nil, port: Int = SingProtocol.defaultPort, advertise: Bool = true) throws {
        self.paths = paths
        self.advertise = advertise
        try paths.ensure()
        Self.installBundledModels(into: paths.models)
        database = try SingDatabase.open(at: paths.database)
        library = LibraryStore(db: database, paths: paths)
        antraDownloads = AntraDownloadCoordinator(paths: paths)
        stats = StatsService(db: database)
        let model = modelURL ?? Self.locateModel(paths: paths)
        separation = SeparationQueue(library: library, paths: paths, modelURL: model)
        let stored = try? database.writer.read { try SettingRecord.fetchOne($0, key: "settings") }
        let initial = stored.flatMap { try? SingProtocol.decoder().decode(SingSettings.self, from: Data($0.json.utf8)) } ?? SingSettings()
        settings = initial
        self.requestedPort = port == SingProtocol.defaultPort ? initial.network.port : port
        let code = UserDefaults.standard.string(forKey: "hostCode") ?? Self.newCode()
        hostCode = code
        guestCode = Self.newCode()
        outputDeviceUID = UserDefaults.standard.string(forKey: "outputDeviceUID")
        inputDeviceUID = UserDefaults.standard.string(forKey: "inputDeviceUID")
        let settingsBox = SettingsBox(initial.services)
        servicesBox = settingsBox
        lyricsService = LyricsService(library: library, paths: paths, services: { settingsBox.value })
        UserDefaults.standard.set(code, forKey: "hostCode")
        playback.onFinished = { [weak self] in self?.songFinished(skipped: false) }
        applySettings()
        playback.setOutputDevice(uid: outputDeviceUID)
        configureMonitor()
        mic.configure(inputUID: inputDeviceUID, outputUID: outputDeviceUID)
    }

    @ObservationIgnored let servicesBox: SettingsBox

    final class SettingsBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: ServiceSettings
        init(_ v: ServiceSettings) { _value = v }
        var value: ServiceSettings {
            get { lock.withLock { _value } }
            set { lock.withLock { _value = newValue } }
        }
    }

    /// A DMG build carries the Core ML models; the first launch copies them where the host looks for them.
    static func installBundledModels(into dir: URL) {
        for name in ["htdemucs", "crepe_full", "ecapa"] {
            let dest = dir.appendingPathComponent("\(name).mlmodelc")
            guard !FileManager.default.fileExists(atPath: dest.path),
                  let src = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else { continue }
            try? FileManager.default.copyItem(at: src, to: dest)
        }
    }

    static func newCode() -> String { String(format: "%06d", Int.random(in: 0..<1_000_000)) }

    static func locateModel(paths: SingPaths) -> URL {
        let candidates = [
            paths.models.appendingPathComponent("htdemucs.mlmodelc"),
            paths.models.appendingPathComponent("htdemucs.mlpackage"),
            Bundle.main.url(forResource: "htdemucs", withExtension: "mlmodelc"),
        ].compactMap { $0 }
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) } ?? candidates[0]
    }

    public var modelAvailable: Bool { FileManager.default.fileExists(atPath: Self.locateModel(paths: paths).path) }

    public func clearError() { lastError = nil }
    public func report(_ error: Error) { lastError = (error as? ErrorBody)?.message ?? error.localizedDescription }

    // MARK: Lifecycle

    public func start() async {
        await separation.setProgressHandler { [weak self] id, p, r in
            Task { @MainActor in self?.separationProgress(id, p, r) }
        }
        await separation.setPostProcess { [weak self] id in await self?.postProcess(id) }
        await reloadLibrary()
        await reloadSingers()
        await loadRequests()
        antraDownloads.watchFolderProvider = { [weak self] in self?.watchFolder }
        antraDownloads.onDownloaded = { [weak self] url in
            guard let self else { return }
            if self.watchFolder == url.deletingLastPathComponent() { self.knownWatchFiles.insert(url.path) }
            await self.importFiles([url])
        }
        antraDownloads.start()
        await loadOwnerPIN()
        await loadEvicted()
        await loadSongPrefs()
        await recolorSingers()
        removeStaleTakes()
        await loadUploads()
        if !UserDefaults.standard.bool(forKey: "standalone-v1") {
            UserDefaults.standard.set(true, forKey: "standalone-v1")
            var s = settings
            s.services.singAPIEnabled = false
            s.services.uploadsEnabled = false
            if !s.services.providerOrder.contains("Sing") { s.services.providerOrder.insert("Sing", at: 0) }
            settings = s
        }
        Self.installCrashLogging()
        playback.onConfigurationChange = { [weak self] in self?.outputChanged() }
        await restoreQueue()
        startServer()
        startWatching()
        // The first backup and storage check wait a minute, away from the launch.
        lastStorageCheck = .now.addingTimeInterval(-240)
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await self?.tick()
            }
        }
        let pending = songs.filter { $0.readiness != .ready && $0.readiness != .missingFile && !evicted.contains($0.id) }.map(\.id)
        let env = ProcessInfo.processInfo.environment
        if modelAvailable, env["SING_NO_SEP"] == nil { await separation.enqueueBackground(pending) }
        Task { await upgradeLyricsInBackground() }
        if settings.playback.micEnabled, env["SING_NO_MIC"] == nil { await startMic() }
        await restoreResumePoint()
        await loadQuizMemory()
        await loadShowMemory()
        mode = settings.system.askModeAtLaunch ? nil : (AppMode(rawValue: settings.system.lastMode) ?? .karaoke)
        if env["SING_NO_MIC"] == nil { playOpeningJingle() }
        Task { await checkMissingFiles() }
    }

    func startServer() {
        let server = SingServer(api: self, port: requestedPort)
        self.server = server
        Task {
            do {
                try await server.start()
                serverRunning = true
                if advertise { bonjour.start(name: advertisedName, port: server.port) }
            } catch {
                serverRunning = false
                lastError = "Pads cannot connect: port \(server.port) is busy (\(error.localizedDescription))."
            }
        }
    }

    /// Opens the web remote on any phone; the iPad and Android apps read the same link to pair.
    public var joinURL: String {
        "http://\(Self.localAddress() ?? "localhost"):\(port)/join?code=\(guestCode)"
    }

    public var hostJoinURL: String {
        "sing://\(Self.localAddress() ?? "localhost"):\(port)?code=\(hostCode)&name=\(serverName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")"
    }

    private static var knownAddress: (value: String?, at: Date) = (nil, .distantPast)

    /// The Mac's address, looked up at most every ten seconds: every state sent to a screen carries it.
    static func localAddress() -> String? {
        if Date.now.timeIntervalSince(knownAddress.at) > 10 { knownAddress = (localIPv4(), .now) }
        return knownAddress.value
    }

    nonisolated static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var best: String?
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = p.pointee
            guard ifa.ifa_addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(ifa.ifa_addr, socklen_t(ifa.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if name == "en0" { return ip }
            best = best ?? ip
        }
        return best
    }

    // MARK: Library

    public func reloadLibrary() async {
        let counts = (try? await library.playCounts()) ?? [:]
        let all = (try? await library.all()) ?? []
        let progress = preparing, paths = self.paths
        let (list, art) = await Task.detached(priority: .userInitiated) {
            (all.map { $0.summary(playCount: counts[$0.id ?? 0] ?? 0, progress: progress[$0.id ?? 0]) },
             Dictionary(uniqueKeysWithValues: all.compactMap { r in r.hasArtwork ? (r.id ?? 0, paths.artwork(r.audioHash)) : nil }))
        }.value
        if list != songs { songs = list }
        if art != artworkFiles { artworkFiles = art }
    }

    /// `automatic`: found in the watched folder, so songs removed on purpose stay out. Adding one by hand brings it back.
    public func importFiles(_ urls: [URL], automatic: Bool = false) async {
        importProgress = (0, 0)
        let result = await library.importFiles(urls, except: automatic ? await removedSongs() : []) { done, total in
            Task { @MainActor in self.importProgress = (done, total) }
        }
        importProgress = nil
        if !automatic { await forgetRemovals() }
        await reloadLibrary()
        if !result.failed.isEmpty { lastError = "Could not import: \(result.failed.joined(separator: ", "))" }
        if modelAvailable {
            await separation.enqueueBackground(songs.filter { $0.readiness != .ready }.map(\.id))
        }
        await fulfillRequests()
        scheduleBroadcast()
    }

    // MARK: Watch folder

    /// Audio files dropped in this folder are imported automatically (MAC-LIB-03).
    public var watchFolder: URL? {
        get { UserDefaults.standard.url(forKey: "watchFolder") }
        set { UserDefaults.standard.set(newValue, forKey: "watchFolder"); startWatching() }
    }
    @ObservationIgnored var watchTask: Task<Void, Never>?
    @ObservationIgnored var knownWatchFiles = Set<String>()

    func startWatching() {
        watchTask?.cancel()
        guard let folder = watchFolder else { return }
        knownWatchFiles = []
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                let known = self.knownWatchFiles
                let settled = await Task.detached(priority: .utility) {
                    LibraryStore.audioFiles(in: [folder]).filter { url in
                        guard !known.contains(url.path) else { return false }
                        let m = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                        return Date.now.timeIntervalSince(m) > 3
                    }
                }.value
                guard !settled.isEmpty else { continue }
                for f in settled { self.knownWatchFiles.insert(f.path) }
                await self.importFiles(settled, automatic: true)
            }
        }
    }

    /// A requested song that arrives in the library is queued for the people who asked for it.
    func fulfillRequests() async {
        for r in requests {
            let key = normalizeForMatch(r.track.title) + "|" + normalizeForMatch(Self.firstArtist(r.track.artist))
            guard let song = songs.first(where: { normalizeForMatch($0.title) + "|" + normalizeForMatch(Self.firstArtist($0.artist)) == key || ($0.isrc != nil && $0.isrc == r.track.isrc) }) else { continue }
            // Taken out first, so two checks at the same time never queue it twice.
            guard let place = requests.firstIndex(where: { $0.id == r.id }) else { continue }
            requests.remove(at: place)
            do {
                try await enqueue(songID: song.id, singerIDs: r.singers.map(\.id), playNext: false, by: nil)
            } catch {
                // The singer's queue is full: the request waits for the next import or for the next song.
                requests.insert(r, at: min(place, requests.count))
                continue
            }
            saveRequests()
            Task { await server?.broadcast(.toast(.init(message: "\(song.title) is now in the library and queued"))) }
        }
    }

    func separationProgress(_ id: SongID, _ p: Double, _ r: Readiness) {
        if r == .ready || r == .failed || r == .new {
            preparing[id] = nil
        } else {
            preparing[id] = p
            if processingStartedAt == nil { processingStartedAt = .now }
        }
        if let i = songs.firstIndex(where: { $0.id == id }) {
            songs[i].readiness = r
            songs[i].progress = preparing[id]
        }
        Task { await server?.broadcast(.progress(.init(songID: id, progress: p, readiness: r))) }
        if r == .ready || r == .failed || r == .new { scheduleBroadcast() }
        if r == .ready, nowPlaying.state == .preparing, nowPlaying.entry?.song.id == id {
            Task { await startPrepared() }
        }
        // Without its stems a song may still be sung over the original recording: it is only skipped when it cannot.
        if r == .failed, nowPlaying.state == .preparing, let entry = nowPlaying.entry, entry.song.id == id, !canStart(entry) {
            skipUnplayable(entry, "\(entry.song.title) could not be prepared, so it was skipped")
        }
    }

    /// The room never waits on a song that cannot start: say so and go on.
    func skipUnplayable(_ entry: QueueEntry, _ message: String) {
        lastError = message
        Task {
            await server?.broadcast(.toast(.init(message: message)))
            guard nowPlaying.entry?.id == entry.id, nowPlaying.state == .preparing else { return }
            await playNext()
        }
    }

    /// Everything after separation, in order: lyrics (with AI timing and singer detection), then pitch.
    func postProcess(_ id: SongID) async {
        separationProgress(id, 0.75, .processing)
        await refreshLyrics(id)
        await considerUpload(id)
        separationProgress(id, 0.88, .processing)
        if let record = try? await library.song(id) {
            let track = await loadPitch(record)
            if nowPlaying.entry?.song.id == id { pitchTrack = track }
        }
        separationProgress(id, 0.98, .processing)
    }

    /// Resolves lyrics again (providers, then on-device alignment) and swaps them in if the song is on.
    public func refreshLyrics(_ id: SongID, force: Bool = false) async {
        guard let record = try? await library.song(id) else { return }
        if force { try? FileManager.default.removeItem(at: paths.lyrics(record.audioHash)); try? FileManager.default.removeItem(at: paths.songCache(record.audioHash).appendingPathComponent("align-failed")) }
        let before = lyricsService.cached(record)?.kind
        guard let l = await lyricsService.resolve(record, refresh: force) else { return }
        if force { try? FileManager.default.removeItem(at: paths.songCache(record.audioHash).appendingPathComponent("diarized")) }
        if force || before != l.kind { try? FileManager.default.removeItem(at: paths.pitch(record.audioHash)) }
        if nowPlaying.entry?.song.id == id { lyrics = onStage(l.shifted(by: Double(record.lyricOffsetMs) / 1000)) }
        if let i = songs.firstIndex(where: { $0.id == id }) {
            songs[i].lyricsKind = l.kind
            songs[i].isDuet = l.isDuet
        }
        scheduleBroadcast()
    }

    /// What the TV draws: one bar per syllable when the words are timed, the melody's trend otherwise.
    func refreshDisplayPitch() {
        displayPitch = pitchTrack.map { Self.display($0, lyrics: lyrics) }
    }

    nonisolated static func display(_ t: PitchTrack, lyrics: Lyrics?) -> PitchTrack {
        if let lyrics, lyrics.kind >= .word { return t.aligned(to: lyrics).trend() }
        return t.version >= 2 ? t.coarse(minPhrase: 0.12) : t.simplified()
    }

    @ObservationIgnored var pitchRefreshing: Set<String> = []
    @ObservationIgnored var pitchRefreshChain: Task<Void, Never>?

    /// Reference melody from the cache, or extracted now from the vocal stem. A melody made with an
    /// older method or other lyric timing is used as is and redone quietly in the background.
    func loadPitch(_ record: SongRecord, lyrics given: Lyrics? = nil) async -> PitchTrack? {
        let url = paths.pitch(record.audioHash)
        let crepe = paths.models.appendingPathComponent("crepe_full.mlmodelc")
        let hasCrepe = FileManager.default.fileExists(atPath: crepe.path)
        // The melody is cleaned with the words' timing as heard, so the song's lyric offset applies.
        let lyrics = given ?? lyricsService.cached(record).map { $0.shifted(by: Double(record.lyricOffsetMs) / 1000) }
        let cached = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(PitchTrack.self, from: $0) }
        if let t = cached, !hasCrepe || (t.version >= PitchTrack.currentVersion && t.lyricsKey == PitchTrack.lyricsKey(lyrics)) {
            return t
        }
        let vocals = paths.vocals(record.audioHash)
        guard FileManager.default.fileExists(atPath: vocals.path) else { return cached }
        let gate = separation.gate
        let extract: @Sendable (TaskPriority) async -> PitchTrack? = { priority in
            let track = await Task.detached(priority: priority) { () -> PitchTrack? in
                // Redoing an old melody waits like other background work while someone sings.
                if priority == .background { gate.waitIfNeeded(urgent: false) }
                if hasCrepe, let ex = try? CrepeExtractor(modelURL: crepe), let t = try? ex.extract(vocals: vocals, lyrics: lyrics) { return t }
                return try? MelodyExtractor.extract(vocals: vocals)
            }.value
            if let track, let d = try? JSONEncoder().encode(track) { try? d.write(to: url) }
            return track
        }
        guard let cached else { return await extract(.utility) }
        let hash = record.audioHash, id = record.id
        if !pitchRefreshing.contains(hash) {
            pitchRefreshing.insert(hash)
            // One at a time, after any earlier ones, so a library-wide upgrade never piles up.
            let previous = pitchRefreshChain
            pitchRefreshChain = Task { [weak self] in
                await previous?.value
                let fresh = await extract(.background)
                guard let self else { return }
                self.pitchRefreshing.remove(hash)
                if let fresh, self.nowPlaying.entry?.song.id == id { self.pitchTrack = fresh }
            }
        }
        return cached
    }

    func setPitchTrack(_ t: PitchTrack?) { pitchTrack = t }

    func resetLiveScore() {
        livePoints = []
        liveScore = nil
        scoreHits = 0
        scoreFrames = 0
        scoreKeeper = ScoreKeeper()
        channelKeepers = (0..<4).map { _ in ScoreKeeper() }
        phoneKeepers = [:]
        liveVoices = []
        voiceTracks = [:]
        partRangeCache = [:]
        pitchTask?.cancel()
        pitchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                self?.samplePitch()
            }
        }
    }

    func samplePitch() {
        guard nowPlaying.state == .playing else { return }
        checkLoop()
        let lag = micLag
        let t = lyricTime - lag
        livePoints.removeAll { $0.time < t - 6 || $0.time > t + 0.5 }
        guardFeedback()
        let cf = settings.playback.crossfadeSeconds
        playback.fade = cf > 0 ? max(0, min(1, min(playback.position / cf, (playback.duration - playback.position) / cf))) : 1
        let shift = Float(playback.keyShift)
        let sungNow = micGate == nil ? mic.livePitch.midi ?? phonePitch : showMidi
        scoreKeeper.add(time: t, sungMidi: sungNow.map { $0 - shift }, level: mic.level, shift: shift)
        if mic.channelCount > 1 {
            let levels = mic.channelLevels
            for c in 0..<mic.channelCount { channelKeepers[c].add(time: t, sungMidi: mic.channelPitch[c].midi.map { $0 - shift }, level: levels[c], shift: shift) }
        }
        let streaming = Set(mic.phones.activeDevices.map(\.padID))
        for d in mic.phones.devices {
            let on = streaming.contains(d.padID)
            phoneKeepers[d.padID, default: ScoreKeeper()].add(time: t, sungMidi: on ? d.pitch.midi.map { $0 - shift } : nil, level: on ? d.meter.value : 0, shift: shift)
        }
        sampleShow(at: t, shift: shift)
        correctPitch(target: pitchTrack?.target(at: t).map { $0 + shift })
        sampleVoices(at: t, shift: shift)
        guard let sung = sungNow.map({ $0 - shift }) else { return }
        // The live line is judged against the bars on screen, so "on target" means on the bar you see.
        let (folded, counts, hit) = judge(sung, at: t)
        livePoints.append(LivePitchPoint(time: t, midi: folded, onTarget: hit))
        if counts {
            scoreFrames += 1
            if hit { scoreHits += 1 }
            liveScore = Int((Double(scoreHits) / Double(max(scoreFrames, 1)) * 100).rounded())
        }
    }

    func upgradeLyricsInBackground() async {
        for s in songs where s.readiness == .ready {
            await refreshLyrics(s.id)
            if let r = try? await library.song(s.id) { _ = await loadPitch(r) }
        }
    }

    // MARK: Singers

    public func reloadSingers() async {
        singers = (try? await database.writer.read { try SingerRecord.order(Column("name")).fetchAll($0) })?.map(\.singer) ?? []
    }

    @discardableResult
    public func addSinger(name: String, emoji: String?, colorHex: String? = nil, padID: String?) async throws -> Singer {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ErrorBody(code: "name", message: "A name is needed") }
        if let existing = singers.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) { return existing }
        let color = colorHex.flatMap { $0.hasPrefix("#") && $0.count == 7 ? $0 : nil } ?? Singer.palette[singers.count % Singer.palette.count]
        let record = try await database.writer.write { db -> SingerRecord in
            var r = SingerRecord(name: trimmed, emoji: emoji, colorHex: color, createdByPad: padID)
            try r.insert(db)
            return r
        }
        await reloadSingers()
        scheduleBroadcast()
        return record.singer
    }

    // MARK: Queue

    public func enqueue(songID: SongID, singerIDs: [SingerID], playNext: Bool, by pad: String?, battle: Bool = false, liveBattle: Bool = false) async throws {
        guard let record = try await library.song(songID) else { throw QueueError.notFound }
        let chosen = singerIDs.compactMap { id in singers.first { $0.id == id } }
        var entry = QueueEntry(song: summary(record), singers: chosen, addedBy: pad)
        if liveBattle, chosen.count >= 2 { entry.liveBattle = true } else if battle, chosen.count >= 2 { entry.battle = true }
        try queue.add(entry, playNext: playNext, maxPerSinger: settings.queue.maxQueuedPerSinger, fairRotation: settings.queue.fairRotation)
        await logQueueEvent("added", songID: songID, singers: singerIDs, pad: pad)
        if evicted.remove(songID) != nil { saveEvicted() }
        await separation.prioritize(songID)
        persistQueue()
        scheduleBroadcast()
        notifyUpcoming()
        if nowPlaying.state == .idle || nowPlaying.state == .finished { await self.playNext() } else { await letReadySongPass() }
    }

    /// Whether this song can start now, without waiting for its preparation.
    func canStart(_ e: QueueEntry) -> Bool {
        settings.playback.playOriginalWhenNotReady || !modelAvailable || songs.first { $0.id == e.song.id }?.readiness == .ready
    }

    /// The stage waits on a song being prepared and a ready one has just been queued: it goes first.
    func letReadySongPass() async {
        guard settings.queue.readyFirst, nowPlaying.state == .preparing, let waiting = nowPlaying.entry, startingEntry != waiting.id,
              !canStart(waiting), queue.entries.contains(where: canStart) else { return }
        try? queue.add(waiting, playNext: true)
        await playNext()
    }

    /// The next song to sing: the first of the queue, or the first ready one while the first is being prepared.
    func takeNext() -> QueueEntry? {
        guard settings.queue.readyFirst, let first = queue.entries.first, !canStart(first), let ready = queue.entries.first(where: canStart),
              let entry = try? queue.remove(ready.id) else { return queue.popNext() }
        Task { await server?.broadcast(.toast(.init(message: "\(first.song.title) is still being prepared: \(entry.song.title) goes first"))) }
        return entry
    }

    public func removeFromQueue(_ id: String, by pad: PadIdentity?) throws {
        if let pad, pad.role != .host, !settings.privacy.guestsControlLive {
            guard settings.queue.guestsCanRemoveOwn, queue.entries.first(where: { $0.id == id })?.addedBy == pad.padID else { throw QueueError.notAllowed }
        }
        let removed = try queue.remove(id)
        Task { await logQueueEvent("removed", songID: removed.song.id, singers: removed.singers.map(\.id), pad: pad?.padID) }
        persistQueue()
        scheduleBroadcast()
    }

    public func moveInQueue(_ id: String, to index: Int) throws {
        try queue.move(id, to: index)
        persistQueue()
        scheduleBroadcast()
        notifyUpcoming()
    }

    func summary(_ r: SongRecord) -> SongSummary {
        songs.first { $0.id == r.id } ?? r.summary()
    }

    func persistQueue() {
        let entries = queue.entries
        Task {
            try? await database.writer.write { db in
                try QueueEntryRecord.deleteAll(db)
                for (i, e) in entries.enumerated() {
                    let ids = String(decoding: try JSONEncoder().encode(e.singers.map(\.id)), as: UTF8.self)
                    try QueueEntryRecord(id: e.id, position: i, songId: e.song.id, singerIds: ids, addedBy: e.addedBy, addedAt: e.addedAt).insert(db)
                }
            }
        }
    }

    func restoreQueue() async {
        let rows = (try? await database.writer.read { try QueueEntryRecord.order(Column("position")).fetchAll($0) }) ?? []
        var model = QueueModel()
        for r in rows {
            guard let song = songs.first(where: { $0.id == r.songId }) else { continue }
            let ids = (try? JSONDecoder().decode([Int64].self, from: Data(r.singerIds.utf8))) ?? []
            try? model.add(QueueEntry(id: r.id, song: song, singers: singers.filter { ids.contains($0.id) }, addedBy: r.addedBy, addedAt: r.addedAt))
        }
        queue = model
    }

    func logQueueEvent(_ type: String, songID: SongID, singers: [SingerID], pad: String?) async {
        let ids = String(decoding: (try? JSONEncoder().encode(singers)) ?? Data(), as: UTF8.self)
        let sessionID = session?.id
        try? await database.writer.write { db in
            var e = QueueEventRecord(sessionId: sessionID, type: type, songId: songID, singerIds: ids, padId: pad)
            try e.insert(db)
        }
    }

    /// Says "you're up soon" once for each place gained, not at every change of the queue.
    func notifyUpcoming() {
        let near = queue.entries.prefix(3)
        toldUpcoming = toldUpcoming.filter { told in near.contains { $0.id == told.key } }
        for (i, e) in near.enumerated() {
            if let told = toldUpcoming[e.id], told <= i + 1 { continue }
            toldUpcoming[e.id] = i + 1
            for s in e.singers {
                Task { await server?.broadcast(.youreUp(.init(songsAway: i + 1, entryID: e.id, singerID: s.id))) }
            }
        }
    }

    // MARK: Sessions

    public func startSession(name: String? = nil) async {
        guard session == nil else { return }
        let r = try? await database.writer.write { db -> SessionRecord in
            var s = SessionRecord(name: name)
            try s.insert(db)
            return s
        }
        if let r, let id = r.id { session = SessionInfo(id: id, name: r.name, startedAt: r.startedAt, playCount: 0) }
        scheduleBroadcast()
    }

    public func endSession() async {
        guard let s = session else { return }
        try? await database.writer.write { db in
            try db.execute(sql: "UPDATE session SET endedAt = ? WHERE id = ?", arguments: [Date.now, s.id])
        }
        session = nil
        tonightBoard = []
        recap = await partyRecap(sessionID: s.id)
        scheduleBroadcast()
        Task {
            if let url = await buildReel(sessionID: s.id), self.recap != nil {
                self.recap?.reelURL = url
                self.scheduleBroadcast()
            }
        }
        let shown = recap
        Task {
            try? await Task.sleep(for: .seconds(90))
            if self.recap == shown { self.recap = nil; self.scheduleBroadcast() }
        }
    }

    // MARK: Playback

    public func playNext() async {
        // The karaoke waits while the quiz or the show has the room.
        guard mode != .quiz, mode != .show else { return }
        playGeneration += 1
        let generation = playGeneration
        startingEntry = nil
        discardTake()
        isReplaying = false
        finishCurrentPlay(skipped: nowPlaying.state == .playing || nowPlaying.state == .paused)
        playback.stop()
        lyrics = nil
        pitchTrack = nil
        if queue.entries.isEmpty, nowPlaying.entry != nil {
            _ = await autoFillIfNeeded()
            guard generation == playGeneration else { return }
        }
        guard let entry = takeNext() else {
            nowPlaying = NowPlaying(state: .idle, guideVocal: settings.playback.defaultGuideVocal)
            persistQueue()
            scheduleBroadcast()
            return
        }
        persistQueue()
        notifyUpcoming()
        // A place just freed up: requests that had to wait may fit now.
        if !requests.isEmpty { Task { await fulfillRequests() } }
        recap = nil
        nowPlaying = NowPlaying(entry: entry, state: .preparing, positionMs: 0, positionAt: .now, guideVocal: settings.playback.defaultGuideVocal)
        scheduleBroadcast()
        if session == nil { await startSession() }
        guard let record = try? await library.song(entry.song.id) else {
            if generation == playGeneration { skipUnplayable(entry, "\(entry.song.title) is no longer in the library, so it was skipped") }
            return
        }
        async let lyr = lyricsService.resolve(record)
        let stems = await separation.isReady(record)
        let ready = record.readiness == .ready && stems
        let found = await lyr.map { $0.shifted(by: Double(record.lyricOffsetMs) / 1000).romanized() }
        // Someone asked for another song meanwhile, or this one has already started.
        guard generation == playGeneration, startingEntry != entry.id else { return }
        lyrics = found.map(onStage)
        nowPlaying.lyricOffsetMs = record.lyricOffsetMs
        if ready || settings.playback.playOriginalWhenNotReady || !modelAvailable {
            await startPrepared()
        } else {
            await separation.prioritize(entry.song.id)
        }
    }

    func startPrepared() async {
        guard nowPlaying.state == .preparing, let entry = nowPlaying.entry, startingEntry != entry.id else { return }
        startingEntry = entry.id
        let generation = playGeneration
        guard let record = try? await library.song(entry.song.id) else {
            if generation == playGeneration { skipUnplayable(entry, "\(entry.song.title) is no longer in the library, so it was skipped") }
            return
        }
        let ready = await separation.isReady(record)
        guard generation == playGeneration else { return }
        do {
            if ready {
                try playback.load(instrumental: paths.instrumental(record.audioHash), vocals: paths.vocals(record.audioHash))
            } else {
                try playback.load(instrumental: URL(fileURLWithPath: record.filePath), vocals: nil)
            }
        } catch {
            lastError = "Could not play \(record.title): \(error.localizedDescription)"
            await playNext()
            return
        }
        if lyrics == nil {
            let found = await lyricsService.resolve(record)?.shifted(by: Double(record.lyricOffsetMs) / 1000).romanized()
            guard generation == playGeneration else { return }
            lyrics = found.map(onStage)
            nowPlaying.lyricOffsetMs = record.lyricOffsetMs
        }
        let melody = await loadPitch(record, lyrics: lyrics)
        guard generation == playGeneration else { return }
        pitchTrack = melody
        resetLiveScore()
        tvTranslation = nil
        Task { await refreshTVTranslation() }
        playback.guideVocal = record.defaultGuideVocal ?? settings.playback.defaultGuideVocal
        nowPlaying.guideVocal = playback.guideVocal
        let prefs = songPrefs[record.id ?? 0] ?? SongPrefs()
        playback.keyShift = prefs.keyShift
        playback.tempo = prefs.tempo
        nowPlaying.keyShift = prefs.keyShift
        nowPlaying.tempo = prefs.tempo
        applySingerPrefs(entry, songHasGuide: record.defaultGuideVocal != nil)
        usedLoop = false
        let gain = settings.playback.normalizeLoudness ? await loudnessGain(record, stems: ready) : 1
        guard generation == playGeneration else { return }
        playback.normalization = gain
        if settings.playback.countdownBetweenSongs {
            nowPlaying.state = .countdown
            countdownEnd = .now.addingTimeInterval(3)
            scheduleBroadcast()
            try? await Task.sleep(for: .seconds(3))
            countdownEnd = nil
            guard generation == playGeneration, nowPlaying.state == .countdown else { return }
        }
        do {
            let resume = resumeAt.flatMap { $0.0 == entry.song.id ? $0.1 : nil }
            resumeAt = nil
            try playback.play(from: resume ?? 0)
            nowPlaying.state = .playing
            nowPlaying.positionMs = Int((resume ?? 0) * 1000)
            nowPlaying.positionAt = .now
            beginPlay(entry)
            startTake(entry)
            startMeters()
            startQueuedBattle(entry)
        } catch {
            // The song goes back on top of the queue, ready to be started again once the sound is back.
            lastError = "Audio output error: \(error.localizedDescription)"
            try? queue.add(entry, playNext: true)
            persistQueue()
            startingEntry = nil
            nowPlaying = NowPlaying(state: .idle, guideVocal: settings.playback.defaultGuideVocal)
        }
        scheduleBroadcast()
    }

    public func togglePause() {
        switch nowPlaying.state {
        case .playing:
            playback.pause()
            nowPlaying.state = .paused
        case .paused:
            try? playback.play()
            nowPlaying.state = .playing
        case .idle, .finished:
            Task { await playNext() }
            return
        default: return
        }
        syncPosition()
        scheduleBroadcast()
    }

    /// Starts, resumes or carries on: never pauses, so two people pressing play do not cancel each other.
    public func play() {
        guard nowPlaying.state != .playing else { return }
        togglePause()
    }

    /// Apps before 0.6.2 also send "pause" to resume. A second press right behind a pause is another person's, not a resume.
    func pauseFromPad() {
        if nowPlaying.state == .playing { pausedAt = .now }
        else if nowPlaying.state == .paused, let at = pausedAt, Date.now.timeIntervalSince(at) < 1.5 { return }
        togglePause()
    }

    public func restart() {
        guard let entry = nowPlaying.entry, [.playing, .paused, .finished].contains(nowPlaying.state) else { return }
        let again = nowPlaying.state == .finished
        discardTake()
        try? playback.play(from: 0)
        nowPlaying.state = .playing
        if !isReplaying {
            // A fresh performance: its own score, its own recording and, after the results, its own line in the history.
            usedLoop = nowPlaying.loopStartMs != nil
            resetLiveScore()
            if again { lastResult = nil; beginPlay(entry) }
            startTake(entry)
            startMeters()
            startQueuedBattle(entry)
        }
        syncPosition()
        scheduleBroadcast()
    }

    public func seek(to seconds: Double) {
        if seconds < playback.position {
            scoreKeeper.rewind(to: seconds)
            for i in channelKeepers.indices { channelKeepers[i].rewind(to: seconds) }
            for id in phoneKeepers.keys { phoneKeepers[id]?.rewind(to: seconds) }
        }
        try? playback.seek(to: seconds)
        syncPosition()
        scheduleBroadcast()
    }

    public func stopPlayback() {
        playGeneration += 1
        startingEntry = nil
        clearResumePoint()
        discardTake()
        isReplaying = false
        finishCurrentPlay(skipped: true)
        playback.stop()
        nowPlaying = NowPlaying(state: .idle, guideVocal: settings.playback.defaultGuideVocal)
        lyrics = nil
        scheduleBroadcast()
    }

    public func setKey(_ semitones: Int) {
        let k = max(-6, min(6, semitones))
        playback.keyShift = k
        nowPlaying.keyShift = k
        rememberSongPrefs(key: k)
        scheduleBroadcast()
    }

    public func setTempo(_ t: Double) {
        let v = (max(0.75, min(1.25, t)) * 20).rounded() / 20
        if nowPlaying.state == .playing { syncPosition() }
        playback.tempo = v
        nowPlaying.tempo = v
        rememberSongPrefs(tempo: v)
        scheduleBroadcast()
    }

    public func setGuideVocal(_ v: Double) {
        let clamped = max(0, min(1, v))
        playback.guideVocal = clamped
        nowPlaying.guideVocal = clamped
        // The level stays for the next songs until someone changes it again.
        // Saved once the slider rests, so dragging it does not rebuild the mic effects on every step.
        guideSaveTask?.cancel()
        guideSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled, self.settings.playback.defaultGuideVocal != clamped else { return }
            self.settings.playback.defaultGuideVocal = clamped
        }
        scheduleBroadcast()
    }

    @ObservationIgnored var guideSaveTask: Task<Void, Never>?

    func songFinished(skipped: Bool) {
        if quizOwnsPlayback { quizSongEnded(); return }
        if showSinging { showSongOver = true; return }
        if isReplaying { replayFinished(); return }
        let entry = nowPlaying.entry
        let scored = scoreKeeper.result(track: pitchTrack, upTo: playback.duration, tolerance: scoreTolerance)
        nowPlaying.state = .finished
        pitchTask?.cancel()
        // What the room sees is also what is saved, before a singer's wish to hide it.
        var shown = scored?.total
        var own: [SingerID: Int] = [:]
        if let entry {
            let cats = scored?.categories ?? []
            let total = scored?.total
            var badges: [String] = []
            if let best = cats.max(by: { $0.value < $1.value }), best.value >= 85 { badges.append("\(best.name) \(best.value)") }
            if (cats.first { $0.name == "Coverage" }?.value ?? 0) >= 95 { badges.append("Every note sung") }
            lastResult = PerformanceResult(
                entryID: entry.id, songTitle: entry.song.title, artist: entry.song.artist, singers: entry.singers,
                total: total, grade: total.map(ScoreKeeper.grade), title: total == nil ? "Bravo!" : ScoreKeeper.title(for: cats),
                comment: total == nil ? "No singing was picked up by the mic, but what a performance." : Self.comment(total!, cats),
                categories: cats, badges: badges, leaderboard: []
            )
            Task { await learnRange(entry.singers) }
            lastResult?.perSinger = micScores(entry) ?? duetScores(entry)
            let details = singerScores(entry)
            if !details.isEmpty {
                lastResult?.details = details
                if details.count >= 2 {
                    lastResult?.perSinger = details.map { RankedName(name: $0.name, count: $0.total, colorHex: $0.colorHex) }
                    let average = details.map(\.total).reduce(0, +) / details.count
                    lastResult?.total = average
                    lastResult?.grade = ScoreKeeper.grade(average)
                } else if entry.singers.count == 1, let solo = details.first, solo.singerID == entry.singers[0].id {
                    // Alone with their own mic: that mic heard them better than the one in the room.
                    lastResult?.total = solo.total
                    lastResult?.grade = solo.grade
                    lastResult?.title = solo.title
                    lastResult?.comment = solo.comment
                    lastResult?.categories = solo.categories
                }
            }
            if entry.battle == true, let parts = lastResult?.perSinger {
                // Whoever never sang is on the board too, with nothing.
                let silent = entry.singers.filter { s in !parts.contains { $0.name == s.name } }
                lastResult?.perSinger = parts + silent.map { RankedName(name: $0.name, count: 0, colorHex: $0.colorHex) }
            }
            shown = lastResult?.total
            own = Self.ownScores(entry, lastResult)
            if entry.battle == true, let parts = lastResult?.perSinger, let win = parts.max(by: { $0.count < $1.count }) {
                let tie = parts.filter { $0.count == win.count }.count > 1
                lastResult?.title = tie ? "It's a tie!" : "\(win.name) wins the battle!"
            }
            if entry.liveBattle == true { applyQueuedBattle() }
            if usedLoop {
                lastResult?.comment = "Practice run: not saved to the stats."
            }
            let hidden = entry.singers.contains { s in singers.first { $0.id == s.id }?.prefs?.hideScore == true }
            if hidden || settings.tv.justForFun {
                lastResult?.total = nil
                lastResult?.grade = nil
                lastResult?.categories = []
                lastResult?.perSinger = nil
                lastResult?.details = nil
                lastResult?.title = "Bravo!"
            } else {
                commentWithAI(entryID: entry.id)
            }
            measureApplause(entryID: entry.id)
        }
        if usedLoop { discardTake() }
        finishTake(playID: currentPlay?.id, score: scored?.total)
        finishCurrentPlay(skipped: skipped, score: usedLoop ? nil : shown.map(Double.init), own: usedLoop ? [:] : own)
        usedLoop = false
        scheduleBroadcast()
        quizSwitchAfterSongIfPending()
        let hold = max(7, settings.tv.resultSeconds)
        let id = entry?.id
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if let board = try? await self.leaderboard(), self.lastResult?.entryID == id {
                self.lastResult?.leaderboard = board
                self.tonightBoard = board
                if let sid = self.session?.id, let r = await self.partyRecap(sessionID: sid) {
                    self.funFacts = ["\(r.songs) song\(r.songs == 1 ? "" : "s") and \(r.minutes) minutes of singing tonight"] + r.highlights
                }
                self.scheduleBroadcast()
            }
        }
        if settings.playback.autoAdvance {
            Task {
                try? await Task.sleep(for: .seconds(hold))
                if self.nowPlaying.state == .finished, self.nowPlaying.entry?.id == id { await self.playNext() }
            }
        }
    }

    /// Each queued singer's own score, when the song gave one.
    static func ownScores(_ entry: QueueEntry, _ r: PerformanceResult?) -> [SingerID: Int] {
        var out: [SingerID: Int] = [:]
        for s in entry.singers {
            if let d = r?.details?.first(where: { $0.singerID == s.id }) { out[s.id] = d.total }
            else if let p = r?.perSinger?.first(where: { $0.name == s.name }) { out[s.id] = p.count }
        }
        return out
    }

    static func comment(_ total: Int, _ cats: [ScoreCategory]) -> String {
        let worst = cats.min { $0.value < $1.value }
        switch total {
        case 90...: return "Huge. The room is still clapping."
        case 75..<90: return worst.map { "Great run. Only \($0.name.lowercased()) kept it from the top." } ?? "Great run."
        case 55..<75: return worst.map { "Nice one. Next time, watch the \($0.name.lowercased())." } ?? "Nice one."
        default: return "Brave choice. Try it again with a little guide vocal."
        }
    }

    func leaderboard() async throws -> [RankedName] {
        let sid = session?.id
        return try await database.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT si.name name, si.colorHex color, MAX(COALESCE(ps.score, p.score)) best FROM play p
                JOIN playSinger ps ON ps.playId = p.id JOIN singer si ON si.id = ps.singerId
                WHERE p.score IS NOT NULL AND (? IS NULL OR p.sessionId = ?) AND COALESCE(si.prefs, '') NOT LIKE '%"hideFromLeaderboard":true%'
                GROUP BY si.id ORDER BY best DESC LIMIT 5
                """, arguments: [sid, sid]).map { RankedName(name: $0["name"], count: Int(($0["best"] as Double?) ?? 0), colorHex: $0["color"]) }
        }
    }

    /// Time to show lyrics at: what is heard right now, after output latency and the user's offset.
    public var lyricTime: TimeInterval {
        playback.smoothPosition - playback.outputLatency + lyricOffset
    }

    public var duration: TimeInterval { playback.duration }
    /// Where the song is, without the lyric offsets.
    public var position: TimeInterval { playback.position }

    func syncPosition() {
        nowPlaying.positionMs = Int(playback.position * 1000)
        nowPlaying.positionAt = .now
    }

    @ObservationIgnored var lastMicState: MicStatus.State?
    @ObservationIgnored var lastResumeSave = Date.distantPast

    func tick() async {
        let status = micStatus
        if status.state != lastMicState || status.message != micStateText {
            lastMicState = status.state
            micStateText = status.message
            scheduleBroadcast()
        }
        if showRunning { lastActivity = .now }
        if let pads = await server?.connectedPads(), pads.map(\.padID) != connectedPads.map(\.padID) { connectedPads = pads }
        if preparing.isEmpty { processingStartedAt = nil }
        updateProcessingHold()
        updateKeepAwake()
        if Date.now.timeIntervalSince(lastStorageCheck) > 300 {
            lastStorageCheck = .now
            dailyBackup()
            Task { await maintenanceIfDue() }
            Task { await processUploads() }
            Task { await enforceStorageLimits() }
        }
        guard nowPlaying.state == .playing else { return }
        let resumable = mode != .show
        let idx = lyrics?.lineIndex(at: lyricTime)
        let line = idx.flatMap { lyrics?.lines[$0].text }
        let next = idx.map { $0 + 1 }.flatMap { i in (lyrics?.lines.indices.contains(i) ?? false) ? lyrics?.lines[i].text : nil }
            ?? (idx == nil ? lyrics?.lines.first?.text : nil)
        if line != nowPlaying.currentLine || next != nowPlaying.nextLine {
            nowPlaying.currentLine = line
            nowPlaying.nextLine = next
        }
        // Sent from here, not written to `nowPlaying`: every window showing the song would redraw each second.
        await server?.broadcast(.position(.init(positionMs: Int(playback.position * 1000), at: .now, lineIndex: idx)))
        if resumable, Date.now.timeIntervalSince(lastResumeSave) >= 5 {
            lastResumeSave = .now
            saveResumePoint()
        }
    }

    // MARK: History

    func beginPlay(_ entry: QueueEntry) {
        guard settings.privacy.keepHistory else { return }
        let sessionID = session?.id
        let guide = playback.guideVocal
        let singerIDs = entry.singers.map(\.id)
        Task {
            let rec = try? await database.writer.write { db -> PlayRecord in
                var p = PlayRecord(songId: entry.song.id, sessionId: sessionID, guideVocal: guide)
                try p.insert(db)
                for s in singerIDs { try PlaySingerRecord(playId: p.id!, singerId: s).insert(db) }
                try db.execute(sql: "UPDATE song SET lastPlayedAt = ? WHERE id = ?", arguments: [Date.now, entry.song.id])
                return p
            }
            self.currentPlay = rec
            if var s = self.session { s.playCount += 1; self.session = s }
        }
    }

    func finishCurrentPlay(skipped: Bool, score: Double? = nil, own: [SingerID: Int] = [:]) {
        guard var play = currentPlay else { return }
        play.score = score
        play.keyShift = playback.keyShift
        play.tempo = playback.tempo
        currentPlay = nil
        let duration = max(playback.duration, 1)
        play.endedAt = .now
        play.percentCompleted = min(1, playback.position / duration)
        play.skipped = skipped && play.percentCompleted < 0.5
        let final = play
        Task {
            try? await database.writer.write { db in
                try final.update(db)
                for (singer, points) in own {
                    try db.execute(sql: "UPDATE playSinger SET score = ? WHERE playId = ? AND singerId = ?", arguments: [points, final.id, singer])
                }
            }
            await reloadLibrary()
        }
    }

    // MARK: Settings

    public private(set) var micPermission: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)

    public func startMic() async {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        micPermission = AVCaptureDevice.authorizationStatus(for: .audio)
        guard micPermission == .authorized else {
            lastError = "Sing! cannot use the microphone. Allow it in System Settings, Privacy & Security, Microphone."
            return
        }
        do {
            try mic.start()
            micStartedAt = .now
            micError = nil
            applySourceGains()
        } catch {
            micError = error.localizedDescription
            lastError = "Microphone: \(error.localizedDescription)"
            // Phones used as mics go through the same chain: without the Mac's mic they must still be heard.
            if mic.phones.hasDevices { try? mic.start(macMic: false) }
        }
        scheduleBroadcast()
    }

    @ObservationIgnored var micStartedAt: Date?
    public private(set) var micStateText: String?
    @ObservationIgnored var micError: String?

    @ObservationIgnored private var permissionReadAt = Date.distantPast

    /// Asking macOS takes tens of milliseconds, long enough to drop a frame: it is asked aside, every few seconds.
    private func refreshPermission() {
        guard Date.now.timeIntervalSince(permissionReadAt) > 4 else { return }
        permissionReadAt = .now
        Task.detached(priority: .utility) { [weak self] in
            let now = AVCaptureDevice.authorizationStatus(for: .audio)
            await self?.permissionRead(now)
        }
    }

    private func permissionRead(_ p: AVAuthorizationStatus) {
        if p != micPermission { micPermission = p; scheduleBroadcast() }
    }

    public var micStatus: MicStatus {
        refreshPermission()
        let perm = micPermission
        if !settings.playback.micEnabled {
            return MicStatus(state: .off, message: mic.phones.hasDevices ? "The Mac's mic is off. Phones used as mics still work." : nil)
        }
        if perm == .notDetermined { return MicStatus(state: .needsPermission, message: "Sing! is waiting for microphone permission.") }
        if perm == .denied || perm == .restricted {
            return MicStatus(state: .denied, message: "Microphone access is off for Sing!. Turn it on in System Settings, Privacy & Security, Microphone.")
        }
        if let micError { return MicStatus(state: .failed, deviceName: mic.deviceName, message: micError) }
        guard mic.isRunning else { return MicStatus(state: .failed, deviceName: mic.deviceName, message: "The microphone is not running.") }
        if let t = mic.startedAt ?? micStartedAt, Date.now.timeIntervalSince(t) > 3, mic.peakSinceStart == 0 {
            return MicStatus(state: .silent, deviceName: mic.deviceName, message: "macOS is sending silence: the permission for this build of Sing! is stale. Click Reset microphone permission, then allow it again.")
        }
        return MicStatus(state: .running, deviceName: mic.deviceName, level: mic.level)
    }

    /// Clears the stale microphone permission (each local build has a new signature) and asks again.
    public func resetMicPermission() {
        mic.stop()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", "Microphone", Bundle.main.bundleIdentifier ?? "io.github.yohann69.sing.mac"]
        try? p.run()
        p.waitUntilExit()
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            await startMic()
        }
    }

    func applySettings(from old: SingSettings? = nil) {
        servicesBox.value = settings.services
        if old?.tv.showTranslation != settings.tv.showTranslation || old?.tv.translationLanguage != settings.tv.translationLanguage {
            Task { await refreshTVTranslation() }
        }
        if let old, old.playback == settings.playback { return }
        playback.volume = settings.playback.musicVolume
        mic.gain = settings.playback.micGain
        mic.reverbMix = settings.playback.micReverb
        mic.preset = MicPreset(rawValue: settings.playback.micPreset) ?? .hall
        mic.separateMics = settings.playback.separateMics || showSplitsInputs
        applySourceGains()
        mic.correctionStrength = settings.playback.pitchCorrection
        mic.autoTune = settings.playback.autoTune
        mic.voicePitch = settings.playback.voicePitch
        mic.doubler = settings.playback.doubler
        mic.telephone = settings.playback.telephone
        mic.robot = settings.playback.robot
        mic.echo = settings.playback.micEcho
        if server != nil { syncMicEngine() }
    }

    /// Runs the mic chain with the Mac's mic when it is on, with only the phones when it is off
    /// and a device is used as a mic, and not at all otherwise.
    func syncMicEngine() {
        if settings.playback.micEnabled {
            if mic.isRunning, !mic.usesMacMic, micError == nil || !mic.phones.hasDevices { mic.stop() }
            if !mic.isRunning { Task { await startMic() } }
        } else if mic.phones.hasDevices {
            if mic.isRunning, mic.usesMacMic { mic.stop() }
            if !mic.isRunning {
                do { try mic.start(macMic: false) } catch { lastError = "Phone mics: \(error.localizedDescription)" }
            }
        } else if mic.isRunning {
            mic.stop()
        }
    }

    @ObservationIgnored var settingsSaveTask: Task<Void, Never>?

    /// Saved once the change rests, so dragging a slider does not write to the disk on every step.
    func schedulePersistSettings() {
        settingsSaveTask?.cancel()
        settingsSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            self.settingsSaveTask = nil
            self.persistSettings()
        }
    }

    /// Writes a change still waiting to be saved: before quitting or copying the database.
    public func flushSettings() {
        guard settingsSaveTask != nil else { return }
        settingsSaveTask?.cancel()
        settingsSaveTask = nil
        guard let data = try? SingProtocol.encoder().encode(settings) else { return }
        try? database.writer.write { db in try SettingRecord(key: "settings", json: String(decoding: data, as: UTF8.self)).save(db) }
    }

    func persistSettings() {
        guard let data = try? SingProtocol.encoder().encode(settings) else { return }
        let json = String(decoding: data, as: UTF8.self)
        Task { try? await database.writer.write { db in try SettingRecord(key: "settings", json: json).save(db) } }
    }

    // MARK: Broadcast

    public var liveStateSnapshot: LiveState {
        var np = nowPlaying
        if np.state == .playing { np.positionMs = Int(playback.position * 1000); np.positionAt = .now }
        var state = LiveState(
            nowPlaying: np,
            queue: queue.withEstimates(remainingCurrent: max(0, playback.duration - playback.position)),
            settings: settings, singers: singers, session: session, preparing: preparing, requests: requests, mic: micStatus,
            result: nowPlaying.state == .finished ? lastResult : nil
        )
        state.leaderboard = tonightBoard.isEmpty ? nil : tonightBoard
        state.recap = recap
        state.joinURL = joinURL
        state.funFacts = funFacts.isEmpty ? nil : funFacts
        state.micSources = micSources
        state.mode = mode
        state.quiz = quizStateForScreens
        state.quizResumable = quizSuspended != nil
        state.show = showStateForScreens
        state.showResumable = showSuspended != nil
        state.liveBattle = mode == .show ? nil : liveBattle?.scores
        return state
    }

    func scheduleBroadcast() {
        broadcastTask?.cancel()
        broadcastTask = Task {
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let server, await server.hasClients else { return }
            await server.broadcast(.state(liveStateSnapshot))
        }
    }

    // MARK: Pads

    public func regenerateGuestCode() { guestCode = Self.newCode() }

    public func revokeAllPads() async {
        try? await database.writer.write { db in try db.execute(sql: "UPDATE pad SET revoked = 1") }
        for pad in await server?.connectedPads() ?? [] {
            mic.phones.revoke(pad.padID)
            await server?.disconnect(padID: pad.padID)
        }
        connectedPads = []
        scheduleBroadcast()
    }

    static func hashToken(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: HostAPI

    public func serverInfo() async -> ServerInfo {
        var info = ServerInfo(name: serverName, appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1", livePort: port + 1)
        info.time = .now
        let apk = paths.root.appendingPathComponent("Sing.apk")
        info.apkVersion = await Task.detached { ApkVersion.of(apk) }.value
        info.time = .now
        return info
    }

    public func pair(_ request: PairRequest) async throws -> PairResponse {
        guard request.protocolVersion >= SingProtocol.minimumSupportedVersion else {
            throw ErrorBody(code: "version", message: "Update the Sing! app on this device to connect to this Mac.")
        }
        try checkPairAttempt()
        let role: PadRole
        if request.code == hostCode { role = .host } else if request.code == guestCode { role = settings.privacy.appsJoinAsHost && request.deviceModel != "web" ? .host : .guest } else {
            pairFailed()
            throw ErrorBody(code: "code", message: "That code is not right. Check the code on the TV or the Mac.")
        }
        pairSucceeded()
        if let device = request.deviceID, !device.isEmpty {
            // The same device pairing again takes the place of its earlier pairing.
            let old = (try? await database.writer.read { try String.fetchAll($0, sql: "SELECT id FROM pad WHERE deviceId = ? AND revoked = 0", arguments: [device]) }) ?? []
            for id in old {
                try? await database.writer.write { db in try db.execute(sql: "UPDATE pad SET revoked = 1 WHERE id = ?", arguments: [id]) }
                await server?.disconnect(padID: id)
            }
        }
        let maxPads = settings.network.maxPads
        if maxPads > 0, await activePadCount >= maxPads {
            throw ErrorBody(code: "full", message: "This Mac already has \(maxPads) devices paired. Ask the host to unpair one.")
        }
        let token = UUID().uuidString + UUID().uuidString
        let pad = PadRecord(id: UUID().uuidString, name: request.deviceName, model: request.deviceModel, tokenHash: Self.hashToken(token), role: role, pairedAt: .now, deviceId: request.deviceID)
        try await database.writer.write { db in try pad.insert(db) }
        return PairResponse(token: token, padID: pad.id, role: role, server: await serverInfo())
    }

    public func authenticate(token: String) async -> PadIdentity? {
        let hash = Self.hashToken(token)
        guard let pad = try? await database.writer.read({ try PadRecord.filter(Column("tokenHash") == hash && Column("revoked") == false).fetchOne($0) }) else { return nil }
        return PadIdentity(padID: pad.id, name: pad.name, role: pad.role)
    }

    /// The library alone, without waiting for the online catalogs.
    public func searchLibrary(_ q: String, limit: Int = 200) async -> [SongID] {
        ((try? await library.search(q, limit: limit)) ?? []).compactMap(\.id)
    }

    public func search(_ q: String, filters: SearchFilters) async throws -> SearchResponse {
        let found = try await library.search(q, filters: filters)
        let mapped = found.map { summary($0) }.filter { !familyHidden($0) }
        guard settings.services.catalogSearchEnabled, !filters.readyOnly, filters.favoritesOf == nil, !q.isEmpty else {
            return SearchResponse(songs: mapped, total: mapped.count)
        }
        let owned = Set(songs.map { normalizeForMatch($0.title) + "|" + normalizeForMatch(Self.firstArtist($0.artist)) })
        let isrcs = Set(songs.compactMap(\.isrc))
        let family = settings.privacy.familyMode
        let catalog = await CatalogSearch.search(q).filter { t in
            !(family && t.explicit == true) &&
            !(t.isrc.map(isrcs.contains) ?? false) && !owned.contains(normalizeForMatch(t.title) + "|" + normalizeForMatch(Self.firstArtist(t.artist)))
        }
        let normalizedQuery = Self.catalogMatchKey(q)
        if normalizedQuery.count >= 5,
           let exactIntent = catalog.first(where: { track in
               let title = Self.catalogMatchKey(track.title)
               return title.count >= 4 && (normalizedQuery.contains(title) || title.contains(normalizedQuery))
           }) {
            antraDownloads.enqueue(exactIntent)
        }
        return SearchResponse(songs: mapped, total: mapped.count, catalog: catalog)
    }

    public func browse(singer: SingerID?, only: ShelfKind? = nil, limit: Int = 20) async throws -> BrowseResponse {
        let since = session.map(\.startedAt) ?? Date.now.addingTimeInterval(-12 * 3600)
        var shelves: [Shelf] = []
        for kind in only.map({ [$0] }) ?? ShelfKind.allCases {
            let songs = try await library.shelf(kind, singer: singer, since: since, limit: limit).map { summary($0) }.filter { !familyHidden($0) }
            if !songs.isEmpty { shelves.append(Shelf(kind: kind, songs: songs)) }
        }
        guard only == nil else { return BrowseResponse(shelves: shelves) }
        let t = try await library.tiles()
        return BrowseResponse(shelves: shelves, genres: t.genres, decades: t.decades)
    }

    static func firstArtist(_ a: String) -> String {
        a.components(separatedBy: CharacterSet(charactersIn: ",&;")).first?.trimmingCharacters(in: .whitespaces) ?? a
    }

    static func catalogMatchKey(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    public private(set) var requests: [SongRequest] = []

    func loadRequests() async {
        let stored = try? await database.writer.read { try SettingRecord.fetchOne($0, key: "requests") }
        requests = stored.flatMap { try? SingProtocol.decoder().decode([SongRequest].self, from: Data($0.json.utf8)) } ?? []
    }

    func saveRequests() {
        guard let data = try? SingProtocol.encoder().encode(requests) else { return }
        let json = String(decoding: data, as: UTF8.self)
        Task { try? await database.writer.write { db in try SettingRecord(key: "requests", json: json).save(db) } }
        scheduleBroadcast()
    }

    public func addRequest(_ track: CatalogTrack, singerIDs: [SingerID]) {
        antraDownloads.enqueue(track, retryImported: true)
        if let i = requests.firstIndex(where: { $0.track.id == track.id }) {
            requests[i].votes += 1
            for s in singers where singerIDs.contains(s.id) && !requests[i].singers.contains(s) { requests[i].singers.append(s) }
        } else {
            requests.append(SongRequest(track: track, singers: singers.filter { singerIDs.contains($0.id) }))
        }
        saveRequests()
    }

    public func dismissRequest(_ id: String) {
        requests.removeAll { $0.id == id }
        saveRequests()
    }

    public func artwork(songID: SongID) async -> Data? {
        guard !showHidesSongs, let s = try? await library.song(songID), s.hasArtwork else { return nil }
        return try? Data(contentsOf: paths.artwork(s.audioHash))
    }

    public func lyrics(songID: SongID, translateTo: String?) async -> Lyrics? {
        guard !showHidesSongs, let s = try? await library.song(songID) else { return nil }
        var base: Lyrics? = nowPlaying.entry?.song.id == songID ? lyrics : nil
        if base == nil {
            base = await lyricsService.resolve(s)?.romanized()
            // Asked while the song on stage is still loading: the same lyrics the TV is about to show.
            if nowPlaying.entry?.song.id == songID { base = lyrics ?? base.map { onStage($0.shifted(by: Double(s.lyricOffsetMs) / 1000)) } }
        }
        guard let base, let lang = translateTo else { return base }
        return await translated(base, song: s, to: lang) ?? base
    }

    public func translationLanguages() async -> [TranslationLanguage] { await LyricsTranslator.languages() }

    /// A language pair macOS must download first; the Mac window asks the system to fetch it.
    public private(set) var pendingTranslationDownload: (source: String, target: String)?
    public private(set) var tvTranslation: Lyrics?

    func translated(_ l: Lyrics, song: SongRecord, to lang: String) async -> Lyrics? {
        let url = paths.songCache(song.audioHash).appendingPathComponent("translation-\(lang).json")
        if let d = try? Data(contentsOf: url), let cached = try? JSONDecoder().decode(Lyrics.self, from: d), cached.lines.count == l.lines.count {
            return Self.mergeTranslation(cached, into: l)
        }
        do {
            let out = try await LyricsTranslator.translate(l, to: lang)
            if let d = try? JSONEncoder().encode(out) { try? d.write(to: url) }
            return out
        } catch LyricsTranslator.Failure.needsDownload(let s, let t) {
            pendingTranslationDownload = (s, t)
            return nil
        } catch {
            return nil
        }
    }

    static func mergeTranslation(_ t: Lyrics, into l: Lyrics) -> Lyrics {
        var out = l
        for i in out.lines.indices where i < t.lines.count { out.lines[i].translation = t.lines[i].translation }
        return out
    }

    /// Called by the Mac window once macOS has downloaded the language pair.
    public func translationDownloadFinished() {
        pendingTranslationDownload = nil
        Task { await refreshTVTranslation() }
    }

    func refreshTVTranslation() async {
        guard settings.tv.showTranslation, let lang = settings.tv.translationLanguage, let l = lyrics,
              let id = nowPlaying.entry?.song.id, let s = try? await library.song(id) else {
            if tvTranslation != nil { tvTranslation = nil }
            return
        }
        let new = await translated(l, song: s, to: lang)
        guard nowPlaying.entry?.song.id == id else { return }
        if new != tvTranslation { tvTranslation = new }
    }

    public func singers() async -> [Singer] { singers }

    public func createSinger(name: String, emoji: String?, colorHex: String? = nil, guest: Bool, pad: PadIdentity) async throws -> Singer {
        let s = try await createSinger(name: name, emoji: emoji, colorHex: colorHex, pad: pad)
        if guest, var r = await singerRecord(s.id), !r.isGuest, r.createdByPad == pad.padID {
            r.isGuest = true
            let rec = r
            try? await database.writer.write { db in try rec.update(db) }
            await reloadSingers()
        }
        return singers.first { $0.id == s.id } ?? s
    }

    public func createSinger(name: String, emoji: String?, pad: PadIdentity) async throws -> Singer {
        try await createSinger(name: name, emoji: emoji, colorHex: nil, pad: pad)
    }

    public func createSinger(name: String, emoji: String?, colorHex: String?, pad: PadIdentity) async throws -> Singer {
        try requireGuestPermission(pad, settings.privacy.guestsCanCreateSingers || singers.contains { $0.name.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespaces)) == .orderedSame }, "Ask the host to add you as a singer.")
        return try await addSinger(name: name, emoji: emoji?.isEmpty == true ? nil : emoji, colorHex: colorHex, padID: pad.padID)
    }

    public func stats(_ period: StatsPeriod) async throws -> StatsResponse {
        try await stats.stats(period, sessionID: session?.id)
    }

    public func singerStats(_ id: SingerID) async throws -> SingerStats? {
        try await stats.singerStats(id)
    }

    public func suggestions(singerID: SingerID?) async throws -> [Suggestion] {
        let list = try await stats.suggestions(for: singerID)
        return list.map { s in Suggestion(song: songs.first { $0.id == s.song.id } ?? s.song, reason: s.reason) }
    }

    public func liveState() async -> LiveState { liveStateSnapshot }

    public func handle(_ message: ClientMessage, from pad: PadIdentity) async throws {
        let host = pad.role == .host
        let live = host || settings.privacy.guestsControlLive
        switch message {
        case .enqueue(let e):
            guard host || settings.queue.guestsCanQueue else { throw QueueError.notAllowed }
            for id in e.singerIDs where !(await mayActAs(id, pad: pad)) {
                throw ErrorBody(code: "pin", message: "\(singers.first { $0.id == id }?.name ?? "That singer") has a PIN. Enter it on this device first.")
            }
            try await enqueue(songID: e.songID, singerIDs: e.singerIDs, playNext: e.playNext && live, by: pad.padID, battle: e.battle ?? false, liveBattle: e.liveBattle ?? false)
        case .remove(let id):
            try removeFromQueue(id, by: pad)
        case .move(let m):
            guard live else { throw QueueError.notAllowed }
            try moveInQueue(m.entryID, to: m.toIndex)
        case .transport(let c):
            guard live else { throw QueueError.notAllowed }
            if mode == .show { showTransport(c); return }
            switch c {
            case .play: play()
            case .pause: pauseFromPad()
            case .skip: await playNext()
            case .restart: restart()
            case .stop: stopPlayback()
            }
        case .seek(let ms):
            guard live, mode != .show else { throw QueueError.notAllowed }
            seek(to: Double(ms) / 1000)
        case .setGuideVocal(let v):
            guard live else { throw QueueError.notAllowed }
            setGuideVocal(v)
        case .updateSettings(let s, let base):
            settings = try mergeSettings(base.map { settings.applying(s, from: $0) } ?? s, from: pad)
        case .request(let r):
            try requireGuestPermission(pad, settings.privacy.guestsCanRequest, "The host turned off song requests from guests.")
            addRequest(r.track, singerIDs: r.singerIDs)
        case .dismissRequest(let id):
            guard host else { throw QueueError.notAllowed }
            dismissRequest(id)
        case .setKey(let k):
            guard live else { throw QueueError.notAllowed }
            setKey(k)
        case .setTempo(let t):
            guard live else { throw QueueError.notAllowed }
            setTempo(t)
        case .setLyricOffset(let ms):
            guard live else { throw QueueError.notAllowed }
            setLyricOffset(ms)
        case .setLoop(let l):
            guard live else { throw QueueError.notAllowed }
            setLoop(start: l.startMs, end: l.endMs)
        case .setMicPreset(let p):
            guard live, MicPreset(rawValue: p) != nil else { throw QueueError.notAllowed }
            settings.playback.micPreset = p
        case .endParty:
            guard host else { throw QueueError.notAllowed }
            audit(pad.name, "ended the party")
            await endSession()
        case .deviceStatus(let b):
            recordStatus(pad, battery: b)
        case .ping, .auth:
            break
        case .setMode, .quizStart, .quizResume, .quizChooseTheme, .quizGuess, .quizEditWord, .quizResing, .quizLock, .quizJoker,
             .quizFinale, .quizOverride, .quizControl, .quizClaim, .quizVoice:
            try await handleQuiz(message, from: pad)
        case .showStart, .showResume, .showJoin, .showLeave, .showTeam, .showAnswer, .showBuzz, .showJudge, .showSing, .showControl, .showProgram:
            try await handleShow(message, from: pad)
        }
    }

    public func padConnected(_ pad: PadIdentity, connected: Bool) async {
        try? await database.writer.write { db in
            try db.execute(sql: "UPDATE pad SET lastSeenAt = ? WHERE id = ?", arguments: [Date.now, pad.padID])
        }
        if let pads = await server?.connectedPads(), pads.map(\.padID) != connectedPads.map(\.padID) { connectedPads = pads }
    }
}
#endif
