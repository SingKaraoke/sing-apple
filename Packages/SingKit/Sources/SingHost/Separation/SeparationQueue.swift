import Foundation
import SingCore

/// Shared with the audio-safe progress callback: lets a running separation wait while someone sings.
final class SeparationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var _holdBackground = false
    private var _holdAll = false
    private var _currentUrgent = false
    private var _urgentWaiting = false
    var holdBackground: Bool {
        get { lock.withLock { _holdBackground } }
        set { lock.withLock { _holdBackground = newValue } }
    }
    var holdAll: Bool {
        get { lock.withLock { _holdAll } }
        set { lock.withLock { _holdAll = newValue } }
    }

    /// The song being separated is needed now; it can become so while it runs.
    var currentUrgent: Bool {
        get { lock.withLock { _currentUrgent } }
        set { lock.withLock { _currentUrgent = newValue } }
    }
    /// A queued song waits behind a library song.
    var urgentWaiting: Bool {
        get { lock.withLock { _urgentWaiting } }
        set { lock.withLock { _urgentWaiting = newValue } }
    }

    /// Asked by the running separation after each chunk: waits while it must, and returns false when it should
    /// step aside for a queued song. A library song that is well under way finishes instead.
    func proceed(done: Double) -> Bool {
        while true {
            let (all, background, urgent, waiting) = lock.withLock { (_holdAll, _holdBackground, _currentUrgent, _urgentWaiting) }
            if !all {
                if urgent { return true }
                if waiting { return done > 0.6 }
                if !background { return true }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    /// Blocks the worker thread (never the UI) for as long as this kind of work should wait.
    func waitIfNeeded(urgent: Bool) {
        while holdAll || (!urgent && holdBackground) { Thread.sleep(forTimeInterval: 0.25) }
    }
}

/// Reports progress at most twice a second, so the interface is not redrawn for every chunk.
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1.0
    private var lastAt = Date.distantPast
    func shouldSend(_ p: Double) -> Bool {
        lock.withLock {
            guard p - last >= 0.02 || Date.now.timeIntervalSince(lastAt) >= 0.5 || p >= 1 else { return false }
            last = p
            lastAt = .now
            return true
        }
    }
}

/// Serial background queue: songs in the play queue go first, the rest of the library after.
/// Work runs at background priority and on the CPU and Neural Engine only, leaving the GPU to the interface and the TV.
public actor SeparationQueue {
    public typealias ProgressHandler = @Sendable (SongID, Double, Readiness) -> Void

    let library: LibraryStore
    let paths: SingPaths
    let modelURL: URL
    var separator: DemucsSeparator?
    nonisolated let gate = SeparationGate()
    var urgent: [SongID] = []
    var background: [SongID] = []
    var running = false
    var current: SongID?
    var paused = false
    /// Queued songs still run; the rest of the library waits.
    var holdBackground = false
    var onProgress: ProgressHandler?
    /// Lyrics, AI timing, pitch and singer detection; a song is only Ready once this has run.
    var postProcess: (@Sendable (SongID) async -> Void)?

    public func setPostProcess(_ p: @escaping @Sendable (SongID) async -> Void) { postProcess = p }

    public init(library: LibraryStore, paths: SingPaths, modelURL: URL) {
        self.library = library
        self.paths = paths
        self.modelURL = modelURL
    }

    public func setProgressHandler(_ h: @escaping ProgressHandler) { onProgress = h }

    public func setPaused(_ p: Bool) {
        paused = p
        if !p { kick() }
    }

    public func setHoldBackground(_ h: Bool) {
        holdBackground = h
        gate.holdBackground = h
        if !h { kick() }
    }

    /// Pauses even songs in the queue, mid-way; used while singing when the next song is already ready.
    public func setHoldAll(_ h: Bool) {
        gate.holdAll = h
    }

    public var modelAvailable: Bool { FileManager.default.fileExists(atPath: modelURL.path) }

    public nonisolated func isReady(_ song: SongRecord) -> Bool {
        FileManager.default.fileExists(atPath: paths.vocals(song.audioHash).path)
            && FileManager.default.fileExists(atPath: paths.instrumental(song.audioHash).path)
    }

    public func prioritize(_ id: SongID) async {
        // A song that is already prepared never waits behind the one being separated.
        if id != current, let song = try? await library.song(id), song.readiness == .ready, isReady(song) {
            background.removeAll { $0 == id }
            onProgress?(id, 1, .ready)
            return
        }
        guard id != current else {
            gate.currentUrgent = true
            return
        }
        background.removeAll { $0 == id }
        urgent.removeAll { $0 == id }
        urgent.append(id)
        gate.urgentWaiting = true
        onProgress?(id, 0, .queuedForProcessing)
        kick()
    }

    public func enqueueBackground(_ ids: [SongID]) {
        for id in ids where id != current && !urgent.contains(id) && !background.contains(id) {
            background.append(id)
        }
        kick()
    }

    private func kick() {
        guard !running, !paused, !urgent.isEmpty || (!background.isEmpty && !holdBackground) else { return }
        running = true
        Task(priority: .background) { await self.loop() }
    }

    private func next() -> SongID? {
        if !urgent.isEmpty {
            let id = urgent.removeFirst()
            gate.currentUrgent = true
            gate.urgentWaiting = !urgent.isEmpty
            return id
        }
        if !background.isEmpty, !holdBackground { gate.currentUrgent = false; return background.removeFirst() }
        return nil
    }

    /// The song left the library: it is no longer worth preparing.
    public func forget(_ id: SongID) {
        urgent.removeAll { $0 == id }
        background.removeAll { $0 == id }
        gate.urgentWaiting = !urgent.isEmpty
    }

    /// Nothing is being separated or waiting to be.
    public var isIdle: Bool { !running && urgent.isEmpty && background.isEmpty }

    private func loop() async {
        while !paused, let id = next() {
            current = id
            await process(id)
            current = nil
        }
        running = false
    }

    /// Only one song is separated at a time, so the separator never runs twice at once.
    private struct Work: @unchecked Sendable { let separator: DemucsSeparator }
    private static let worker = DispatchQueue(label: "sing.separation", qos: .background)

    /// Minutes of work, or of waiting while someone sings, run on their own thread: on the actor they would
    /// hold up every question the host asks the queue, such as whether the next song is ready.
    private func offActor(_ body: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            Self.worker.async { done.resume(with: Result { try autoreleasepool { try body() } }) }
        }
    }

    private func process(_ id: SongID) async {
        guard let song = try? await library.song(id) else { onProgress?(id, 0, .failed); return }
        if isReady(song) {
            if song.readiness != .ready {
                onProgress?(id, 0.7, .processing)
                await postProcess?(id)
                try? await library.update(id) { $0.readiness = .ready }
            }
            onProgress?(id, 1, .ready)
            return
        }
        try? await library.update(id) { $0.readiness = .processing }
        onProgress?(id, 0, .processing)
        do {
            if separator == nil { separator = try DemucsSeparator(modelURL: modelURL, computeUnits: .cpuAndNeuralEngine) }
            guard let separator else { return }
            let handler = onProgress
            let gate = self.gate
            let throttle = ProgressThrottle()
            try await offActor { guard gate.proceed(done: 0) else { throw SeparationError.cancelled } }
            let paths = self.paths, work = Work(separator: separator)
            try await offActor {
                let audio = try StereoAudio.load(URL(fileURLWithPath: song.filePath))
                let vocals = try work.separator.separateVocals(audio) { p in
                    guard gate.proceed(done: p) else { return false }
                    if throttle.shouldSend(p) { handler?(id, p * 0.7, .processing) }
                    return true
                }
                let instrumental = StereoAudio(
                    left: zip(audio.left, vocals.left).map { $0 - $1 },
                    right: zip(audio.right, vocals.right).map { $0 - $1 },
                    sampleRate: audio.sampleRate
                )
                try FileManager.default.createDirectory(at: paths.songCache(song.audioHash), withIntermediateDirectories: true)
                try vocals.write(to: paths.vocals(song.audioHash))
                try instrumental.write(to: paths.instrumental(song.audioHash))
            }
            guard try await library.song(id) != nil else {
                // Removed while it was being prepared.
                try? FileManager.default.removeItem(at: paths.songCache(song.audioHash))
                onProgress?(id, 0, .new)
                return
            }
            onProgress?(id, 0.7, .processing)
            await postProcess?(id)
            try await library.update(id) { $0.readiness = .ready }
            onProgress?(id, 1, .ready)
        } catch SeparationError.cancelled {
            // It gave its place to a queued song and starts over right after.
            try? await library.update(id) { $0.readiness = .new }
            if !urgent.contains(id), !background.contains(id) { background.insert(id, at: 0) }
            onProgress?(id, 0, .new)
        } catch {
            try? await library.update(id) { $0.readiness = .failed }
            onProgress?(id, 0, .failed)
        }
    }
}
