import Foundation
import GRDB
import Testing
@testable import SingHost
@testable import SingCore

@MainActor @Suite(.serialized)
struct ScoreFlowTests {
    func result(_ singers: [Singer], _ scores: [Int], details: Bool) -> PerformanceResult {
        var r = PerformanceResult(entryID: "e", songTitle: "t", artist: "a", singers: singers, total: scores.reduce(0, +) / scores.count, grade: "B", title: "", comment: "", categories: [], badges: [], leaderboard: [])
        if details {
            r.details = zip(singers, scores).map { SingerScore(id: "phone-\($0.id)", singerID: $0.id, name: "Tablet", total: $1, grade: "B", title: "", comment: "", categories: []) }
        } else {
            r.perSinger = zip(singers, scores).map { RankedName(name: $0.name, count: $1) }
        }
        return r
    }

    @Test func aBattleSavesEachSingersOwnScore() async throws {
        let h = try await makePartyHost()
        await h.startSession()
        let a = try await h.addSinger(name: "A", emoji: nil, padID: nil), b = try await h.addSinger(name: "B", emoji: nil, padID: nil)
        for details in [true, false] {
            let e = QueueEntry(song: h.songs[0], singers: [a, b])
            let r = result([a, b], [90, 40], details: details)
            let own = HostController.ownScores(e, r)
            #expect(own == [a.id: 90, b.id: 40])
            h.beginPlay(e)
            #expect(await eventually { h.currentPlay != nil })
            h.finishCurrentPlay(skipped: false, score: 65, own: own)
            try await Task.sleep(for: .milliseconds(300))
        }
        let board = try await h.leaderboard()
        #expect(board.map(\.name) == ["A", "B"])
        #expect(board.map(\.count) == [90, 40])
        let recap = await h.partyRecap(sessionID: h.session!.id)
        #expect(recap?.bestScore?.name == "A" && recap?.bestScore?.count == 90)
        #expect(try await h.stats.singerStats(b.id)?.year?.bestScore == 40)
    }

    @Test func aBattleGivesEachSingerTheirOwnLines() async throws {
        let h = try await makePartyHost()
        let a = try await h.addSinger(name: "A", emoji: nil, padID: nil), b = try await h.addSinger(name: "B", emoji: nil, padID: nil)
        let song = Lyrics(kind: .line, source: .manual, lines: (0..<6).map { i in
            LyricLine(id: i, start: Double(i) * 4, end: Double(i) * 4 + 3, segments: [LyricSegment(text: "ligne \(i)", start: Double(i) * 4, end: Double(i) * 4 + 3)])
        })
        var e = QueueEntry(song: h.songs[0], singers: [a, b])
        h.nowPlaying = NowPlaying(entry: e, state: .playing)
        #expect(!h.onStage(song).isDuet)
        e.battle = true
        h.nowPlaying = NowPlaying(entry: e, state: .playing)
        h.lyrics = h.onStage(song)
        // What the tablets fetch is what the TV shows.
        #expect(await h.lyrics(songID: e.song.id, translateTo: nil)?.voices.count == 2)
        #expect(h.part(of: 1, e) == "battle-2")
        #expect(h.voiceRanges("battle-2")?.map(\.0) == [4, 12, 20])
    }

    @Test func aSharedScoreStillCountsForEveryone() async throws {
        let h = try await makePartyHost()
        await h.startSession()
        let a = try await h.addSinger(name: "A", emoji: nil, padID: nil)
        h.beginPlay(QueueEntry(song: h.songs[0], singers: [a]))
        #expect(await eventually { h.currentPlay != nil })
        h.finishCurrentPlay(skipped: false, score: 77)
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await h.leaderboard().map(\.count) == [77])
    }

    @Test func theSingersKeyAppliesAndTheSongKeepsItsOwn() async throws {
        let h = try await makePartyHost()
        let a = try await h.addSinger(name: "A", emoji: nil, padID: nil)
        var p = SingerPrefs(); p.keyOffset = -3
        try await h.updateSingerPrefs(a.id, p, pad: nil)
        let first = QueueEntry(song: h.songs[0], singers: h.singers)
        func start(_ e: QueueEntry) {
            h.nowPlaying = NowPlaying(entry: e, state: .playing)
            h.nowPlaying.keyShift = h.songPrefs[e.song.id]?.keyShift ?? 0
            h.applySingerPrefs(e, songHasGuide: false)
        }
        start(first)
        #expect(h.nowPlaying.keyShift == -3)
        h.setTempo(1.1)
        // Changing the tempo must not turn the singer's key into the song's.
        #expect(h.songPrefs[h.songs[0].id]?.keyShift == 0)
        h.setKey(2)
        start(first)
        #expect(h.nowPlaying.keyShift == 2)
    }

    @Test func rewindingForgetsWhatIsSungAgainAndRangeIsTheRealVoice() {
        var k = ScoreKeeper()
        for i in 0..<100 { k.add(time: Double(i), sungMidi: 60, level: 0.5, shift: -4) }
        #expect(k.sungRange?.low == 56)
        k.rewind(to: 40)
        #expect(k.voicedCount == 40)
    }

    @Test func restartingStartsTheScoreOver() async throws {
        let h = try await makePartyHost()
        h.nowPlaying = NowPlaying(entry: QueueEntry(song: h.songs[0], singers: []), state: .playing)
        for i in 0..<50 { h.scoreKeeper.add(time: Double(i) / 30, sungMidi: 60, level: 0.5) }
        h.usedLoop = true
        h.restart()
        #expect(h.scoreKeeper.voicedCount == 0)
        #expect(!h.usedLoop)
        h.stopPlayback()
    }
}
