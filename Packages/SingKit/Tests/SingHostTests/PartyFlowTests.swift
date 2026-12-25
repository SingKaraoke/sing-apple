import AVFoundation
import Foundation
import Testing
@testable import SingHost
@testable import SingCore

/// A whole evening without the app, the speakers or the network: silent songs and ticks made by hand.
@MainActor
func makePartyHost(songs count: Int = 3) async throws -> HostController {
    let paths = SingPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("sing-party-\(UUID().uuidString)"))
    let host = try HostController(paths: paths, modelURL: paths.models.appendingPathComponent("none.mlmodelc"), port: 50900, advertise: false)
    var s = host.settings
    s.playback.micEnabled = false; s.playback.countdownBetweenSongs = false; s.playback.normalizeLoudness = false
    s.services.lrclibEnabled = false; s.services.neteaseEnabled = false; s.services.kugouEnabled = false; s.services.qqEnabled = false
    s.services.catalogSearchEnabled = false; s.services.aiAlignmentEnabled = false; s.system.musicBrainz = false
    host.settings = s
    host.antraDownloads.enabled = false
    let dir = paths.root.appendingPathComponent("in")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for i in 0..<count {
        let f = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let file = try AVAudioFile(forWriting: dir.appendingPathComponent("song\(i).wav"), settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 44100 * AVAudioFrameCount(20 + i))!
        b.frameLength = b.frameCapacity
        for c in 0..<2 { for k in 0..<Int(b.frameLength) { b.floatChannelData![c][k] = k % 1000 == i ? 0.0001 : 0 } }
        try file.write(from: b)
    }
    await host.importFiles([dir])
    host.mode = .karaoke
    return host
}

@MainActor
func eventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
    let end = Date.now.addingTimeInterval(seconds)
    while Date.now < end { if condition() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return condition()
}

@MainActor @Suite(.serialized)
struct PartyFlowTests {
    func entry(_ s: SongSummary) -> QueueEntry { QueueEntry(song: s, singers: []) }

    @Test func preparingResumesAfterTheLastSong() async throws {
        let h = try await makePartyHost()
        h.nowPlaying = NowPlaying(entry: entry(h.songs[0]), state: .playing)
        await h.tick()
        #expect(h.separation.gate.holdAll)
        h.nowPlaying = NowPlaying(state: .idle)
        await h.tick()
        #expect(!h.separation.gate.holdAll)
        #expect(!h.separation.gate.holdBackground)
    }

    @Test func aFailedSongIsSkipped() async throws {
        let h = try await makePartyHost()
        // With the model installed, a song that could not be prepared has nothing to play.
        try FileManager.default.createDirectory(at: h.paths.models.appendingPathComponent("htdemucs.mlmodelc"), withIntermediateDirectories: true)
        h.queue = QueueModel(entries: [entry(h.songs[1])])
        h.nowPlaying = NowPlaying(entry: entry(h.songs[0]), state: .preparing)
        h.separationProgress(h.songs[0].id, 0, .failed)
        #expect(await eventually { h.nowPlaying.entry?.song.id != h.songs[0].id && h.queue.entries.count <= 1 })
        #expect(h.lastError != nil)
        h.stopPlayback()
    }

    @Test func withoutTheModelTheOriginalIsPlayed() async throws {
        let h = try await makePartyHost()
        h.nowPlaying = NowPlaying(entry: entry(h.songs[0]), state: .preparing)
        h.separationProgress(h.songs[0].id, 0, .failed)
        try await Task.sleep(for: .milliseconds(200))
        #expect(h.nowPlaying.entry?.song.id == h.songs[0].id && h.lastError == nil)
    }

    @Test func aFailedSongThatIsNotOnStageChangesNothing() async throws {
        let h = try await makePartyHost()
        h.nowPlaying = NowPlaying(entry: entry(h.songs[0]), state: .preparing)
        h.separationProgress(h.songs[1].id, 0, .failed)
        try await Task.sleep(for: .milliseconds(200))
        #expect(h.nowPlaying.entry?.song.id == h.songs[0].id)
    }

    @Test func fastSkipsKeepOnlyTheLastSong() async throws {
        let h = try await makePartyHost()
        h.queue = QueueModel(entries: h.songs.map(entry))
        async let a: Void = h.playNext()
        async let b: Void = h.playNext()
        _ = await (a, b)
        // Both skips count, and the song on stage is the second one, whatever finished loading first.
        #expect(h.queue.entries.count == 1 || h.nowPlaying.state == .idle)
        if let on = h.nowPlaying.entry { #expect(on.song.id == h.songs[1].id) }
        h.stopPlayback()
    }

    @Test func theScreenStaysOnForAQuizNightAndSleepsAfterTheParty() async throws {
        let h = try await makePartyHost()
        h.mode = .quiz
        h.lastActivity = .now
        await h.tick()
        #expect(h.sleepAssertion != 0)
        h.lastActivity = .now.addingTimeInterval(-3600)
        await h.tick()
        #expect(h.sleepAssertion == 0)
        h.mode = .karaoke
        await h.startSession()
        await h.tick()
        #expect(h.sleepAssertion != 0)
        await h.endSession()
        await h.tick()
        #expect(h.sleepAssertion == 0)
    }

    @Test func upkeepRunsWhenNothingPlays() async throws {
        let h = try await makePartyHost()
        UserDefaults.standard.removeObject(forKey: "lastMaintenance")
        defer { UserDefaults.standard.removeObject(forKey: "lastMaintenance") }
        h.settings.system.maintenanceHour = Calendar.current.component(.hour, from: .now)
        h.nowPlaying = NowPlaying(entry: entry(h.songs[0]), state: .playing)
        await h.maintenanceIfDue()
        #expect(UserDefaults.standard.object(forKey: "lastMaintenance") == nil)
        h.nowPlaying = NowPlaying(state: .idle)
        h.lastStorageCheck = .distantPast
        await h.tick()
        #expect(await eventually { UserDefaults.standard.object(forKey: "lastMaintenance") != nil })
    }

    @Test func gateLetsAQueuedSongPassALibrarySong() async throws {
        let g = SeparationGate()
        g.holdBackground = true
        g.urgentWaiting = true
        #expect(!g.proceed(done: 0.2))
        #expect(g.proceed(done: 0.9))
        g.currentUrgent = true
        #expect(g.proceed(done: 0.2))
    }
}

extension PartyFlowTests {
    @Test func aSecondPauseRightAfterDoesNotResume() async throws {
        let h = try await makePartyHost()
        h.nowPlaying = NowPlaying(entry: entry(h.songs[0]), state: .playing)
        h.pauseFromPad()
        #expect(h.nowPlaying.state == .paused)
        h.pauseFromPad()
        #expect(h.nowPlaying.state == .paused)
        h.nowPlaying.state = .playing
        h.play()
        #expect(h.nowPlaying.state == .playing)
        h.stopPlayback()
    }
}

extension PartyFlowTests {
    @Test func aRequestWaitsWhenTheSingerIsAtTheLimit() async throws {
        let h = try await makePartyHost()
        h.mode = .quiz // Nothing plays: the queue only fills.
        let a = try await h.addSinger(name: "A", emoji: nil, padID: nil)
        h.settings.queue.maxQueuedPerSinger = 1
        try await h.enqueue(songID: h.songs[0].id, singerIDs: [a.id], playNext: false, by: nil)
        let wanted = h.songs[1]
        h.addRequest(CatalogTrack(id: "x", title: wanted.title, artist: wanted.artist, album: nil, durationMs: 1000, artworkURL: nil, isrc: nil, sources: [], year: nil), singerIDs: [a.id])
        await h.fulfillRequests()
        #expect(h.requests.count == 1)
        h.queue = QueueModel()
        await h.fulfillRequests()
        #expect(h.requests.isEmpty)
        #expect(h.queue.entries.map(\.song.id) == [wanted.id])
    }
}

extension PartyFlowTests {
    @Test func aReadySongGoesFirstAndTheOtherKeepsItsPlace() async throws {
        let h = try await makePartyHost()
        // A separation model exists as far as the host knows, so songs that are not ready must wait.
        try FileManager.default.createDirectory(at: h.paths.models.appendingPathComponent("htdemucs.mlmodelc"), withIntermediateDirectories: true)
        try await h.library.update(h.songs[1].id) { $0.readiness = .ready }
        await h.reloadLibrary()
        let slow = try #require(h.songs.first { $0.readiness != .ready }), ready = try #require(h.songs.first { $0.readiness == .ready })
        h.queue = QueueModel(entries: [entry(slow), entry(ready)])
        #expect(h.takeNext()?.song.id == ready.id)
        #expect(h.queue.entries.map(\.song.id) == [slow.id])
        #expect(h.takeNext()?.song.id == slow.id)
        h.settings.queue.readyFirst = false
        h.queue = QueueModel(entries: [entry(slow), entry(ready)])
        #expect(h.takeNext()?.song.id == slow.id)
    }

    @Test func aSongCanBeCorrectedAndRemoved() async throws {
        let h = try await makePartyHost()
        h.mode = .quiz
        let id = h.songs[0].id
        try await h.enqueue(songID: id, singerIDs: [], playNext: false, by: nil)
        try await h.editSong(id, SongInfo(title: "  La Bohème ", artist: "Charles Aznavour", year: 1965), by: "test")
        #expect(h.queue.entries.first?.song.title == "La Bohème")
        #expect(await h.searchLibrary("boheme") == [id])
        await #expect(throws: ErrorBody.self) { try await h.editSong(id, SongInfo(title: " ", artist: "x"), by: "test") }
        let file = URL(fileURLWithPath: try #require(await h.library.song(id)).filePath)
        try await h.removeSong(id, by: "test")
        #expect(h.queue.entries.isEmpty)
        #expect(h.songs.count == 2)
        #expect(FileManager.default.fileExists(atPath: file.path))
        // The watched folder leaves it out; someone adding it by hand gets it back.
        await h.importFiles([file], automatic: true)
        #expect(h.songs.count == 2)
        await h.importFiles([file])
        #expect(h.songs.count == 3)
        #expect(await h.removedSongs().isEmpty)
    }

    @Test func theSoundCheckListensAndAnswers() async throws {
        let h = try await makePartyHost(songs: 1)
        let r = try await h.soundCheck(listenFor: 0.2)
        #expect(r.mics.isEmpty)
        #expect(h.soundCheckStep == nil)
        h.nowPlaying = NowPlaying(entry: entry(h.songs[0]), state: .playing)
        await #expect(throws: ErrorBody.self) { try await h.soundCheck(listenFor: 0.1) }
    }

    @Test func onlyAHostEndsTheParty() async throws {
        let h = try await makePartyHost(songs: 1)
        await h.startSession()
        await #expect(throws: QueueError.self) { try await h.handle(.endParty, from: PadIdentity(padID: "g", name: "G", role: .guest)) }
        #expect(h.session != nil)
        try await h.handle(.endParty, from: PadIdentity(padID: "h", name: "H", role: .host))
        #expect(h.session == nil)
    }
}

extension PartyFlowTests {
    @Test func aRequestIsQueuedOnceEvenWhenCheckedTwiceAtOnce() async throws {
        let h = try await makePartyHost()
        h.mode = .quiz
        let wanted = h.songs[1]
        h.addRequest(CatalogTrack(id: "x", title: wanted.title, artist: wanted.artist, album: nil, durationMs: 1000, artworkURL: nil, isrc: nil, sources: [], year: nil), singerIDs: [])
        async let a: Void = h.fulfillRequests()
        async let b: Void = h.fulfillRequests()
        _ = await (a, b)
        #expect(h.queue.entries.count == 1)
        #expect(h.requests.isEmpty)
    }

    @Test func quizAndStraightBackLeavesTheSongWaiting() async throws {
        let h = try await makePartyHost()
        h.settings.quiz.switchAfterSong = false
        let e = entry(h.songs[0])
        h.nowPlaying = NowPlaying(entry: e, state: .preparing)
        h.setMode(.quiz)
        h.setMode(.karaoke)
        #expect(await eventually { h.nowPlaying.state == .idle && h.queue.entries.map(\.id) == [e.id] })
    }
}
