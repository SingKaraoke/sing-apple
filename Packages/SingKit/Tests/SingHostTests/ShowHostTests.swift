import AVFoundation
import Foundation
import Testing
@testable import SingCore
@testable import SingHost

/// Ready songs of 130 s with their stems, lyrics and melody, without the model, the speakers or the network.
@MainActor
func makeShowHost(songs count: Int = 6, stems: Bool = true) async throws -> HostController {
    let paths = SingPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("sing-show-\(UUID().uuidString)"))
    let host = try HostController(paths: paths, modelURL: paths.models.appendingPathComponent("none.mlmodelc"), port: 50950, advertise: false)
    var s = host.settings
    s.playback.micEnabled = false; s.playback.normalizeLoudness = false; s.playback.resultsMusic = false
    s.services.lrclibEnabled = false; s.services.neteaseEnabled = false; s.services.kugouEnabled = false; s.services.qqEnabled = false
    s.services.catalogSearchEnabled = false; s.services.aiAlignmentEnabled = false; s.system.musicBrainz = false
    s.show.joinSeconds = 0; s.show.titleSeconds = 0.1; s.show.resultSeconds = 0.1; s.show.singToDouble = false
    host.settings = s
    host.antraDownloads.enabled = false
    let dir = paths.root.appendingPathComponent("in")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let rate = 8000.0
    let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    for i in 0..<count {
        let file = try AVAudioFile(forWriting: dir.appendingPathComponent("Chanson \(i).wav"), settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(rate) * 130)!
        b.frameLength = b.frameCapacity
        for c in 0..<2 { for k in 0..<Int(b.frameLength) { b.floatChannelData![c][k] = k % (500 + i) == 0 ? 0.0004 : 0 } }
        try file.write(from: b)
    }
    await host.importFiles([dir])
    for song in host.songs {
        let r = try #require(await host.library.song(song.id))
        try FileManager.default.createDirectory(at: paths.songCache(r.audioHash), withIntermediateDirectories: true)
        for url in [paths.vocals(r.audioHash), paths.instrumental(r.audioHash)] { try FileManager.default.copyItem(at: URL(fileURLWithPath: r.filePath), to: url) }
        if stems {
            for url in paths.gameStemFiles(r.audioHash) { try FileManager.default.copyItem(at: URL(fileURLWithPath: r.filePath), to: url) }
            try JSONEncoder().encode(GameStemInfo(start: 20)).write(to: paths.gameStemInfo(r.audioHash))
        }
        var t = 8.0
        let lines = (0..<28).map { k -> LyricLine in
            let words = ["mot\(k)", "lumière\(song.id)", "pendant", "quelque\(k)", "temps"]
            defer { t += k == 9 ? 10 : 4 }
            return LyricLine(id: k, start: t, end: t + 3, segments: WordTimingEstimator.segments(words: words, start: t, end: t + 3))
        }
        let l = Lyrics(kind: .word, source: .manual, language: "fr", lines: lines)
        try JSONEncoder().encode(l).write(to: paths.lyrics(r.audioHash))
        try JSONEncoder().encode(PitchTrack(version: 3, notes: lines.map { PitchNote(start: $0.start, end: $0.end, midi: 60) })).write(to: paths.pitch(r.audioHash))
        try await host.library.update(song.id) { $0.readiness = .ready; $0.lyricsKind = .word }
    }
    await host.reloadLibrary()
    host.mode = .karaoke
    return host
}

private func player(_ i: Int, team: String? = nil) -> ShowPlayer { ShowPlayer(id: "p\(i)", name: "P\(i)", colorHex: "#FFB547", padID: "pad\(i)", teamID: team) }
private func pad(_ i: Int) -> PadIdentity { PadIdentity(padID: "pad\(i)", name: "Pad \(i)", role: .host) }

@MainActor @Suite(.serialized)
struct ShowHostTests {
    /// Devices streaming as mics, without any network.
    func phones(_ h: HostController, _ n: Int) {
        for i in 0..<n {
            _ = h.mic.phones.issueKey(for: "pad\(i)", name: "Pad \(i)")
            h.mic.phones.device("pad\(i)")?.lastPacket = .distantFuture
        }
    }

    func relayHost(_ n: Int, elimination: Bool = false) async throws -> HostController {
        let h = try await makeShowHost(songs: 1)
        phones(h, n)
        h.mode = .show
        h.settings.show.relayMaxLines = 1
        var g = ShowGame(setup: ShowSetup(kind: .relay, players: (0..<n).map { player($0) }, elimination: elimination, seed: 3), settings: h.showRules(ShowSetup(kind: .relay, players: [], elimination: elimination)))
        g.startSegment(ShowSegment(id: "s1", kind: .relay))
        g.setPhase(.singing)
        h.show = g
        h.refreshShowMics()
        #expect(await h.showLoad(h.songs[0], players: g.state.players))
        #expect(h.showPrepareRelay())
        return h
    }

    /// Walks through the song by hand; `sing` says which players are heard in tune.
    func walk(_ h: HostController, to end: Double = 130, sing: (String) -> Bool, each: (Double) -> Void = { _ in }) {
        h.showSinging = true
        h.showRelayStep(at: -.infinity)
        var t = 0.0
        while t < end, h.show?.relay?.over == false {
            for (id, s) in h.showSources { h.showKeepers[s, default: ScoreKeeper()].add(time: t, sungMidi: sing(id) ? 60 : nil, level: 0.4) }
            h.showRelayStep(at: t)
            each(t)
            t += 0.033
        }
    }

    @Test func onlyTheSingerIsHeard() async throws {
        let h = try await relayHost(3)
        h.settings.playback.micSourceGains = ["phone-pad0": 0.7, "phone-pad1": 1.3]
        h.settings.playback.mutedMicSources = ["phone-pad2"]
        let before = h.settings
        var heard: Set<String> = [], opened = 0
        walk(h, sing: { _ in true }) { t in
            let r = h.show!.relay!
            for turn in r.turns {
                let s = "phone-pad" + turn.playerIDs[0].dropFirst(), start = Double(turn.startMs) / 1000, end = Double(turn.endMs) / 1000
                // Open from 300 ms before the line to 300 ms after it.
                if t > start - 0.26, t < end + 0.26 { #expect(h.micGate?.contains(s) == true, "open at \(t)"); opened += 1 }
            }
            let gate = h.micGate ?? []
            #expect(gate.count <= 1, "one voice at a time: lines here are a second apart")
            for id in ["phone-pad0", "phone-pad1", "phone-pad2"] where !gate.contains(id) { #expect(h.sourceGain(id) == 0) }
            if let g = gate.first { heard.insert(g); #expect(h.sourceGain(g) == ["phone-pad0": 0.7, "phone-pad1": 1.3, "phone-pad2": 0][g]) }
        }
        #expect(heard.count == 3 && opened > 100)
        #expect(h.show?.relay?.lives == 3 && h.show!.relay!.bestChain > 10)
        // Everything is as it was chosen, once the show leaves the stage.
        h.setMode(.karaoke)
        #expect(h.micGate == nil && h.settings.playback == before.playback)
        #expect(h.sourceGain("phone-pad0") == 0.7 && h.sourceGain("phone-pad1") == 1.3 && h.sourceGain("phone-pad2") == 0)
        #expect(h.nowPlaying.state == .idle && h.queue.entries.isEmpty, "the show's song never lands in the queue")
        #expect(h.showSuspended != nil)
    }

    @Test func silenceCostsLives() async throws {
        let h = try await relayHost(2)
        walk(h, sing: { _ in false })
        #expect(h.show?.relay?.lives == 0 && h.show?.relay?.results.count == 3)
    }

    @Test func thePhoneThatLeavesIsReplaced() async throws {
        let h = try await relayHost(3)
        walk(h, sing: { _ in true }) { t in
            if t > 20 { h.mic.phones.device("pad1")?.lastPacket = .distantPast }
            if t > 26, let c = h.show?.relay?.current { #expect(c.playerIDs != ["p1"], "at \(t)") }
        }
        #expect(h.show?.relay?.over == true)
    }

    @Test func eliminationEndsInADuel() async throws {
        let h = try await relayHost(4, elimination: true)
        #expect(h.show?.relay?.elimination == true)
        walk(h, sing: { $0 != "p2" })
        let r = try #require(h.show?.relay)
        #expect(r.out.first == "p2" && r.alive.count == 2 && r.turns.last?.kind == "duel")
    }

    @Test func gainsGlideWithoutClicks() {
        let r = PhoneMicReceiver()
        _ = r.issueKey(for: "a", name: "A")
        let out = UnsafeMutablePointer<Float>.allocate(capacity: 480)
        defer { out.deallocate() }
        var samples: [Float] = []
        func render(_ g: Float) {
            r.setGains(["a": g])
            r.device("a")!.ring.write([Float](repeating: 0.5, count: 240))
            r.render(into: out, count: 240)
            samples += (0..<240).map { out[$0] }
        }
        for g in [1, 1, 0, 0, 0, 1, 1, 1] as [Float] { render(g) }
        let jumps = zip(samples, samples.dropFirst()).map { abs($0 - $1) }
        #expect(jumps.max()! < 0.01)
        #expect(samples[1000] == 0 && samples.last == 0.5)
        let m = MixGains()
        _ = m.glide()
        m.values = [0, 1, 1, 1]
        #expect(m.glide()[0] == (1, 0) && m.glide()[0] == (0, 0))
    }

    @Test func aBattleNeedsMicsOfTheirOwn() async throws {
        let h = try await makeShowHost(songs: 1)
        phones(h, 3)
        h.mode = .show
        let teams = Array(ShowTeam.presets.prefix(2))
        var players = [player(0, team: "t1"), player(1, team: "t2"), player(2, team: "t2"), player(3, team: "t1")]
        players[2].padID = "pad1"
        var g = ShowGame(setup: ShowSetup(kind: .battle, players: players, teams: teams), settings: h.settings.show)
        g.startSegment(ShowSegment(id: "s1", kind: .battle))
        h.show = g
        h.refreshShowMics()
        #expect(h.show?.state.micless == ["p3"] && h.show?.state.sharedMic == true)
        #expect(await h.showLoad(h.songs[0], players: g.state.players))
        #expect(h.showPrepareBattle())
        #expect(h.show?.state.battle?.silent == ["p2", "p3"], "two players cannot share a mic and sing together")
        #expect(h.micGate == ["phone-pad0", "phone-pad1"])
        for t in stride(from: 0.0, to: 130, by: 0.033) {
            h.liveBattle?.meters["p0"]?.add(time: t, sung: 60, track: h.pitchTrack, lyrics: h.lyrics, tolerance: 1)
            h.liveBattle?.meters["p1"]?.add(time: t, sung: 65, track: h.pitchTrack, lyrics: h.lyrics, tolerance: 1)
        }
        await h.showCloseBattle()
        #expect(h.show?.state.teamRanking.first?.id == "t1" && h.show!.state.teamRanking[0].points > 9_000)
        #expect(h.micGate == nil && h.liveBattle == nil)
        // One team only is heard: no battle.
        h.mic.phones.revoke("pad1")
        h.refreshShowMics()
        #expect(!h.showPrepareBattle())
    }

    @Test func nothingLeaksWhileAQuestionIsOpen() async throws {
        let h = try await makeShowHost(songs: 6)
        h.mode = .show
        let before = try SingProtocol.encoder().encode(h.liveStateSnapshot)
        #expect(!before.isEmpty)
        let id = h.songs[0].id
        #expect(await h.lyrics(songID: id, translateTo: nil) != nil)
        h.settings.show.blindAnswer = .buzzer
        var g = ShowGame(setup: ShowSetup(kind: .blind, players: [player(0), player(1)]), settings: h.settings.show)
        var rng = SeededRandom(seed: 2)
        g.blind = BlindEngine(questions: BlindPlanner.plan(await h.showBlindPool(), settings: g.settings, count: 4, used: [], rng: &rng), players: ["p0", "p1"], settings: g.settings)
        g.setPhase(.question)
        h.show = g
        #expect(await h.lyrics(songID: id, translateTo: nil) == nil)
        #expect(await h.displayPitch(songID: id) == nil)
        #expect(await h.artwork(songID: id) == nil)
        var kinds: Set<BlindKind> = []
        while let q = h.show?.blind?.question {
            kinds.insert(q.kind)
            let live = h.liveStateSnapshot
            #expect(live.nowPlaying.entry == nil && live.queue.isEmpty && live.show?.song == nil)
            var text = String(decoding: try SingProtocol.encoder().encode(live), as: UTF8.self)
            if q.kind == .missingWords { text = text.replacingOccurrences(of: "\(q.song.title) · ", with: ""); #expect(!text.contains(q.answer)) }
            #expect(!text.contains(q.song.title))
            h.show?.blind?.reveal()
            h.show?.setPhase(.reveal)
            #expect(await h.lyrics(songID: id, translateTo: nil) != nil)
            h.show?.setPhase(.question)
            if h.show?.blind?.next() != true { break }
        }
        #expect(!kinds.isEmpty)
    }

    @Test func aGameSurvivesALeaveAndARestart() async throws {
        let h = try await makeShowHost(songs: 6)
        h.mode = .show
        let teams = Array(ShowTeam.presets.prefix(2))
        var g = ShowGame(setup: ShowSetup(kind: .evening, players: [player(0), player(1)], teams: teams, seed: 5), settings: h.settings.show)
        g.evening = EveningEngine(segments: [.init(id: "s1", kind: .blind), .init(id: "s2", kind: .relay)], teams: teams, settings: g.settings)
        g.evening?.close(ranking: ShowTeams.rank([("t1", "", "", 3), ("t2", "", "", 1)]))
        g.setPhase(.scoreboard)
        h.show = g
        h.setMode(.karaoke)
        #expect(h.show == nil && h.liveStateSnapshot.showResumable == true && h.liveStateSnapshot.show == nil)
        try await Task.sleep(for: .milliseconds(200))
        let again = try HostController(paths: h.paths, modelURL: h.paths.models.appendingPathComponent("none.mlmodelc"), port: 50951, advertise: false)
        await again.loadShowMemory()
        #expect(again.showSuspended?.evening?.points == ["t1": 10, "t2": 6])
        #expect(again.showSuspended?.evening?.index == 1)
    }

    @Test func joiningAndAnswering() async throws {
        let h = try await makeShowHost(songs: 6)
        h.mode = .show
        var g = ShowGame(setup: ShowSetup(kind: .blind, players: [ShowPlayer(id: "p0", name: "Léa", colorHex: "#FFB547", singerID: 1)]), settings: h.settings.show)
        var rng = SeededRandom(seed: 2)
        g.blind = BlindEngine(questions: BlindPlanner.plan(await h.showBlindPool(), settings: g.settings, count: 4, used: [], rng: &rng), players: ["p0"], settings: g.settings)
        g.setPhase(.question)
        h.show = g
        let guest = PadIdentity(padID: "web", name: "Web", role: .guest)
        try await h.handle(.showJoin(.init(name: "Tom")), from: guest)
        let tom = try #require(h.show?.state.players.last)
        #expect(tom.name == "Tom" && tom.padID == "web" && !SingerColors.isPinkOrBlue(tom.colorHex) && tom.colorHex != "#FFB547")
        // A phone answers for itself, never for someone else.
        try await h.handle(.showAnswer(.init(choice: 0, playerID: "p0")), from: guest)
        #expect(h.show?.blind?.state(elapsed: 0)?.answered == [])
        try await h.handle(.showAnswer(.init(choice: 0, index: 3)), from: guest)
        #expect(h.show?.blind?.state(elapsed: 0)?.answered == [], "a late tap for another question")
        try await h.handle(.showAnswer(.init(choice: 0, index: 0)), from: guest)
        #expect(h.show?.blind?.state(elapsed: 0)?.answered == [tom.id])
        await #expect(throws: ErrorBody.self) { try await h.handle(.showControl(.skip), from: guest) }
        await #expect(throws: ErrorBody.self) { try await h.handle(.showJudge(right: true), from: guest) }
    }

    @Test func startsAreRefusedWithAReason() async throws {
        let h = try await makeShowHost(songs: 2, stems: false)
        for s in [ShowSetup(kind: .relay, players: []), ShowSetup(kind: .relay, players: [player(0)]), ShowSetup(kind: .relay, players: [player(0), player(1)], elimination: true),
                  ShowSetup(kind: .evening, players: [player(0), player(1)]), ShowSetup(kind: .blind, players: [player(0)], blindKinds: [.intro])] {
            await #expect(throws: ErrorBody.self) { try await h.showStart(s, pad: nil) }
        }
        #expect(h.mode == .karaoke && h.show == nil)
    }
}

/// Whole games on the real clock and the Mac's default output, silent songs only.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SING_LIVE"] != nil))
struct ShowLiveTests {
    @Test(.timeLimit(.minutes(2))) func aBlindTestPlaysToTheEnd() async throws {
        let h = try await makeShowHost(songs: 6)
        h.settings.show.answerSeconds = 5
        h.settings.show.layerSeconds = 2
        h.connectedPads = [pad(0), pad(1)]
        try await h.showStart(ShowSetup(kind: .blind, players: [player(0), player(1)], questions: 3, seed: 4), pad: nil)
        var played: Set<Int> = [], moved = 0.0
        #expect(await eventually(60) {
            guard let g = h.show else { return false }
            if g.state.phase == .question, let q = g.blind?.question, h.showElapsed > 1, let i = g.blind?.index {
                moved = max(moved, h.deck.position - q.from)
                if played.insert(i).inserted {
                    Task { try? await h.handle(.showAnswer(.init(choice: q.correct)), from: pad(0)); try? await h.handle(.showAnswer(.init(choice: (q.correct + 1) % 4)), from: pad(1)) }
                }
            }
            if g.state.phase == .reveal { h.showControl(.next) }
            return g.over
        })
        #expect(played == [0, 1, 2] && moved > 0.5, "the music really moved: \(moved)")
        #expect(h.show?.state.ranking.first?.id == "p0" && h.show!.state.ranking[0].points > 2000 && h.show!.state.ranking[1].points == 0)
        #expect(h.lastError == nil)
        h.setMode(.karaoke)
    }

    @Test(.timeLimit(.minutes(2))) func aBuzzStopsTheMusic() async throws {
        let h = try await makeShowHost(songs: 6)
        h.settings.show.buzzSeconds = 3
        h.connectedPads = [pad(0), pad(1)]
        try await h.showStart(ShowSetup(kind: .blind, players: [player(0), player(1)], blindKinds: [.helium], questions: 1, answer: .buzzer, seed: 4), pad: nil)
        #expect(await eventually(20) { h.show?.state.phase == .question && h.deck.isPlaying && h.showElapsed > 1 })
        try await h.handle(.showBuzz(.init(at: Date.now.timeIntervalSince1970 * 1000)), from: pad(0))
        #expect(!h.deck.isPlaying && h.deck.paused)
        let at = h.deck.position
        #expect(await eventually(2) { h.show?.state.phase == .buzzed })
        let wrong = (h.show!.blind!.question!.correct + 1) % 4
        try await h.handle(.showAnswer(.init(choice: wrong)), from: pad(0))
        #expect(h.show?.state.phase == .question && h.deck.isPlaying && abs(h.deck.position - at) < 0.5)
        h.showControl(.pause)
        let paused = h.showElapsed
        try await Task.sleep(for: .milliseconds(600))
        #expect(abs(h.showElapsed - paused) < 0.1 && !h.deck.isPlaying)
        h.showControl(.resume)
        #expect(h.deck.isPlaying)
        try await h.handle(.showBuzz(.init()), from: pad(1))
        #expect(await eventually(2) { h.show?.state.phase == .buzzed })
        try await h.handle(.showAnswer(.init(choice: h.show!.blind!.question!.correct)), from: pad(1))
        #expect(await eventually(3) { h.show?.state.phase == .reveal })
        #expect(h.show?.state.ranking.first?.id == "p1")
        h.showControl(.end)
        #expect(h.show?.over == true && !h.deck.isPlaying)
        h.setMode(.karaoke)
    }

    @Test(.timeLimit(.minutes(3))) func anEveningGoesThroughItsSegments() async throws {
        let h = try await makeShowHost(songs: 6)
        h.settings.show.eveningQuestions = 1
        h.settings.show.answerSeconds = 5
        ShowHostTests().phones(h, 4)
        h.connectedPads = (0..<4).map(pad)
        let teams = Array(ShowTeam.presets.prefix(2))
        try await h.showStart(ShowSetup(kind: .evening, players: (0..<4).map { player($0) }, teams: teams, minutes: 30, seed: 4), pad: nil)
        #expect(await eventually(5) { h.show?.evening != nil })
        let plan = h.show!.evening!.segments.map(\.kind)
        #expect(plan.last == .battle && plan.filter { $0 == .solo }.count == 2, "\(plan)")
        var seen: [ShowPhase] = [], sang = Set<ShowSegmentKind>()
        #expect(await eventually(120) {
            guard let g = h.show else { return false }
            if seen.last != g.state.phase { seen.append(g.state.phase) }
            if g.state.phase == .singing, h.playback.position > 1 { sang.insert(g.state.segment); h.showControl(.skip) }
            if g.state.phase == .question { h.showControl(.skip) }
            if [.reveal, .title, .results, .ceremony, .scoreboard].contains(g.state.phase) { h.showControl(.next) }
            return g.over
        })
        #expect(sang.isSuperset(of: [.solo, .battle]))
        #expect(seen.contains(.countdown) && seen.contains(.ceremony) && seen.last == .gameOver)
        #expect(h.show?.evening?.over == true && h.micGate == nil && h.nowPlaying.state == .idle && h.queue.entries.isEmpty)
        #expect(h.lastError == nil)
        h.setMode(.karaoke)
    }

    @Test(.timeLimit(.minutes(1))) func theQuizTakesASegmentAndGivesTheRoomBack() async throws {
        let h = try await makeShowHost(songs: 6)
        h.settings.show.resultSeconds = 2
        h.connectedPads = [pad(0), pad(1)]
        let mine = QuizEngine(setup: QuizSetup(format: .match, players: [QuizPlayer(id: "a", name: "A", colorHex: "#FFB547"), QuizPlayer(id: "b", name: "B", colorHex: "#7BE07B")]), settings: h.settings.quiz)
        h.quizSuspended = mine
        try await h.showStart(ShowSetup(kind: .evening, players: [player(0), player(1)], teams: Array(ShowTeam.presets.prefix(2)), seed: 4), pad: nil)
        #expect(await eventually(5) { h.show?.state.phase == .scoreboard && h.show?.evening != nil })
        let first = h.show!.evening!.segments[0].id
        h.showEdit(.init(action: "replace", segmentID: first, kind: .ensemble))
        #expect(await eventually(10) { h.mode == .quiz && h.quiz != nil })
        #expect(h.liveStateSnapshot.mode == .quiz && h.liveStateSnapshot.show?.kind == .evening && h.quiz?.format == .ensemble)
        // A skipped round is played again on another song: the quiz goes on, and so does the evening behind it.
        #expect(await eventually(20) { h.quiz?.roundRunning == true })
        let round = h.quiz?.state.round, song = h.quiz?.state.song?.id
        try await h.handle(.quizControl(.skip), from: pad(0))
        #expect(await eventually(20) { h.quiz?.roundRunning == true && h.quiz?.state.song?.id != song })
        #expect(h.mode == .quiz && h.quiz?.state.round == round && h.quiz?.state.phase != .gameOver && h.show?.evening?.index == 0)
        h.setMode(.show)
        #expect(await eventually(12) { h.mode == .show && h.show?.evening?.index == 1 })
        #expect(h.quiz == nil && h.quizSuspended?.state.gameID == mine.state.gameID, "a quiz set aside before the evening is still there")
        h.setMode(.karaoke)
        #expect(h.show == nil && h.showSuspended?.evening?.index == 1)
    }

    /// A show, then the karaoke as always, then a battle queued like any song.
    @Test(.timeLimit(.minutes(1))) func theKaraokeIsAsItWasAfterAShow() async throws {
        let h = try await makeShowHost(songs: 3)
        h.settings.playback.countdownBetweenSongs = false
        ShowHostTests().phones(h, 2)
        h.connectedPads = [pad(0), pad(1)]
        try await h.showStart(ShowSetup(kind: .relay, players: [player(0), player(1)], seed: 4), pad: nil)
        #expect(await eventually(12) { h.show?.state.phase == .singing && h.playback.position > 0.5 })
        #expect(h.micGate != nil)
        h.setMode(.karaoke)
        #expect(h.micGate == nil && !h.playback.isPlaying && h.nowPlaying.state == .idle)

        let lea = try await h.addSinger(name: "Léa", emoji: nil, padID: nil), tom = try await h.addSinger(name: "Tom", emoji: nil, padID: nil)
        try await h.enqueue(songID: h.songs[0].id, singerIDs: [lea.id], playNext: false, by: nil)
        #expect(await eventually(5) { h.nowPlaying.state == .playing && h.playback.position > 0.5 })
        #expect(h.liveBattle == nil && !h.showSinging)
        h.seek(to: h.duration - 0.5)
        #expect(await eventually(5) { h.nowPlaying.state == .finished })
        #expect(h.lastResult?.songTitle == h.songs[0].title)
        h.stopPlayback()

        h.mic.phones.device("pad0")?.singerID = lea.id
        h.mic.phones.device("pad1")?.singerID = tom.id
        try await h.enqueue(songID: h.songs[1].id, singerIDs: [lea.id, tom.id], playNext: false, by: nil, liveBattle: true)
        #expect(await eventually(5) { h.nowPlaying.state == .playing && h.liveBattle != nil })
        #expect(h.nowPlaying.entry?.battle == nil && h.lyrics?.voices.isEmpty == true, "everyone sings every line")
        #expect(h.liveStateSnapshot.liveBattle?.ranking.count == 2)
        for t in stride(from: 0.0, to: 60, by: 0.033) { h.liveBattle?.meters["\(tom.id)"]?.add(time: t, sung: 60, track: h.pitchTrack, lyrics: h.lyrics, tolerance: 1) }
        h.seek(to: h.duration - 0.5)
        #expect(await eventually(5) { h.nowPlaying.state == .finished })
        #expect(h.lastResult?.title == "Tom wins the battle!" && h.lastResult?.perSinger?.first?.name == "Tom")
        #expect((30...60).contains(h.lastResult?.perSinger?.first?.count ?? 0) && h.liveBattle == nil)
        #expect(h.lastError == nil)
        h.stopPlayback()

        // The battle in turns keeps its parts, and never the live points.
        try await h.enqueue(songID: h.songs[2].id, singerIDs: [lea.id, tom.id], playNext: false, by: nil, battle: true)
        #expect(await eventually(5) { h.nowPlaying.state == .playing })
        #expect(h.lyrics?.voices.count == 2 && h.liveBattle == nil && h.nowPlaying.entry?.liveBattle == nil)
        h.stopPlayback()
    }

    /// "End" while a quiz song is introduced used to bring the round back a moment later.
    @Test(.timeLimit(.minutes(1))) func aQuizStoppedDuringTheIntroductionStaysStopped() async throws {
        let h = try await makeShowHost(songs: 6)
        h.connectedPads = [pad(0), pad(1)]
        try await h.quizStart(QuizSetup(format: .ensemble, players: [QuizPlayer(id: "a", name: "A", colorHex: "#FFB547", padID: "pad0"), QuizPlayer(id: "b", name: "B", colorHex: "#7BE07B", padID: "pad1")]), pad: nil)
        h.quizControl(.next)
        #expect(await eventually(15) { h.quiz?.state.phase == .songReveal })
        h.quizControl(.end)
        try await Task.sleep(for: .seconds(4))
        #expect(h.quiz?.state.phase == .gameOver && !h.playback.isPlaying)
        h.setMode(.karaoke)
    }

    /// Both ask for a battle: together wins, and the song is not cut into turns.
    @Test func aLiveBattleIsNeverCutIntoTurns() async throws {
        let h = try await makeShowHost(songs: 1)
        h.nowPlaying = NowPlaying(entry: QueueEntry(song: h.songs[0], singers: [Singer(id: 1, name: "A", colorHex: "#FFB547"), Singer(id: 2, name: "B", colorHex: "#7BE07B")]), state: .playing)
        let l = try #require(await h.lyrics(songID: h.songs[0].id, translateTo: nil))
        h.nowPlaying.entry?.liveBattle = true
        #expect(h.onStage(l).voices.isEmpty)
        h.nowPlaying.entry?.battle = true
        #expect(h.onStage(l).voices.count == 2)
        h.mode = .quiz
        try await h.enqueue(songID: h.songs[0].id, singerIDs: [(try await h.addSinger(name: "A", emoji: nil, padID: nil)).id, (try await h.addSinger(name: "B", emoji: nil, padID: nil)).id], playNext: false, by: nil, battle: true, liveBattle: true)
        #expect(h.queue.entries.last?.liveBattle == true && h.queue.entries.last?.battle == nil)
    }
}

/// A Mac without the app, for the simulators: SING_SERVE=<seconds> swift test --filter ShowServer, then pair on port 47820 with 246810.
/// Commands are read from <folder>/command, one per line: a client message in JSON, sent as the Mac.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["SING_SERVE"] != nil))
struct ShowServer {
    @Test func serve() async throws {
        let env = ProcessInfo.processInfo.environment
        let made = try await makeShowHost(songs: 8)
        let h = try HostController(paths: made.paths, modelURL: made.paths.models.appendingPathComponent("none.mlmodelc"), port: 47820, advertise: false)
        h.settings = made.settings
        h.settings.show.joinSeconds = 20; h.settings.show.titleSeconds = 4; h.settings.show.resultSeconds = 6
        h.hostCode = "246810"
        await h.reloadLibrary()
        h.antraDownloads.enabled = false
        for (n, e, c) in [("Léa", "🎤", "#FF8A3D"), ("Hugo", "🎸", "#7BE07B"), ("Inès", "🦊", "#FFC145"), ("Malik", "🕺", "#B28DFF")] { try await h.addSinger(name: n, emoji: e, colorHex: c, padID: nil) }
        h.startServer()
        h.mode = .karaoke
        let file = URL(fileURLWithPath: env["SING_COMMANDS"] ?? "/dev/null")
        let end = Date.now.addingTimeInterval(Double(env["SING_SERVE"]!) ?? 60)
        while Date.now < end {
            try await Task.sleep(for: .milliseconds(500))
            await h.tick()
            guard let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty else { continue }
            try? "".write(to: file, atomically: true, encoding: .utf8)
            for line in text.split(separator: "\n") {
                if let m = try? SingProtocol.decoder().decode(ClientMessage.self, from: Data(line.utf8)) { do { try await h.handle(m, from: PadIdentity(padID: "mac", name: "Mac", role: .host)) } catch { print("REFUSED", error) } } else { print("BAD", line) }
            }
            print("STATE", h.mode?.rawValue ?? "-", h.show?.state.segment.rawValue ?? "-", h.show?.state.phase.rawValue ?? "-", h.connectedPads.map(\.name), h.mic.phones.devices.map(\.name), h.lastError ?? "")
        }
    }
}
