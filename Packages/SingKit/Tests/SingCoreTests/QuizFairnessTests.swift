import Foundation
import Testing
@testable import SingCore

@Suite struct QuizFairnessTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let words = ["un", "deux", "trois", "quatre"]
    var two: [QuizPlayer] { [QuizPlayer(id: "a", name: "A", colorHex: "#7BE07B"), QuizPlayer(id: "b", name: "B", colorHex: "#FFC145")] }

    func engine(_ f: QuizFormat, _ change: (inout QuizSettings) -> Void = { _ in }) -> QuizEngine {
        var s = QuizSettings(); change(&s)
        return QuizEngine(setup: QuizSetup(format: f, players: two, seed: 1), settings: s, now: now)
    }
    func arm(_ e: inout QuizEngine, song: Int64? = nil) {
        if let song { e.revealSong(QuizSong(id: song, title: "S\(song)", artist: "X"), now: now) }
        e.beginRound(blank: plan(words), lyrics: quizLyrics((0..<30).map { "ligne \($0) a b c" }), language: "fr", now: now)
        e.stop(now: now)
        e.startAnswering(now: now)
    }
    func finish(_ e: inout QuizEngine, right: Bool) -> QuizNext {
        for id in e.state.currentPlayerIDs { e.guess(id, words: right ? words : []) }
        e.lockAll(now: now); e.reveal(now: now); e.outcome(now: now)
        return e.next(now: now)
    }

    @Test func aJokerOnlyHelpsWhoPlaysIt() {
        var e = engine(.ensemble)
        arm(&e)
        guard case .filled(let given)? = e.useJoker("a", .deuxMots, now: now) else { Issue.record("no joker"); return }
        _ = e.useJoker("a", .initiales, now: now)
        #expect(e.state.blank?.seen(by: "b").hints.isEmpty == true)
        #expect(e.state.blank?.seen(by: nil).hints.isEmpty == true)
        #expect(e.state.blank?.seen(by: "a").hints.count == 4)
        e.guess("b", words: [])
        // B can still play their own, whatever words it falls on.
        #expect(e.useJoker("b", .deuxMots, now: now) != nil)
        e.lockAll(now: now); e.reveal(now: now)
        #expect(e.state.verdicts?["a"]?.filter { $0 }.count == given.count)
        #expect(e.state.verdicts?["b"]?.filter { $0 }.count == 2)
    }

    @Test func thePauseStopsTheAnswerClock() {
        var e = engine(.ensemble) { $0.answerSeconds = 20 }
        arm(&e)
        e.pause(true, now: now.addingTimeInterval(5))
        #expect(e.state.timerEndsAt == nil)
        e.pause(true, now: now.addingTimeInterval(10))
        e.pause(false, now: now.addingTimeInterval(105))
        #expect(e.state.timerEndsAt == now.addingTimeInterval(120))
        e.lock("a", now: now.addingTimeInterval(110))
        #expect(e.state.guesses["a"]?.secondsToLock == 10)
    }

    @Test func hearingTheMusicAgainCostsNoTimeEvenWithAPauseInside() {
        var e = engine(.ensemble) { $0.answerSeconds = 20 }
        arm(&e)
        e.replayMusic(true, now: now.addingTimeInterval(5))
        e.pause(true, now: now.addingTimeInterval(8))
        e.pause(false, now: now.addingTimeInterval(30))
        #expect(e.state.timerEndsAt == nil)
        e.replayMusic(false, now: now.addingTimeInterval(40))
        #expect(e.state.timerEndsAt == now.addingTimeInterval(55))
    }

    /// Up to the shared song, both players at the same score.
    func atSharedSong() -> QuizEngine {
        var e = engine(.match) { $0.finale = true }
        for i in 0..<QuizEngine.themeTurns {
            e.showBoard((0..<5).map { QuizTheme(id: "t\(i)\($0)", name: "T", kind: "k", symbol: "s", count: 2, points: 10) }, now: now)
            _ = e.chooseTheme("t\(i)0")
            arm(&e, song: Int64(i + 1))
            _ = finish(&e, right: false)
        }
        return e
    }

    @Test func bothPlayersGetTheSameSharedSongAfterABreak() throws {
        var e = atSharedSong()
        #expect(e.stage == .common)
        // The first player has not started: nothing to keep.
        #expect(e.sharedSong == nil)
        e.setSegments([4, 4])
        arm(&e, song: 77)
        let first = e.state.currentPlayerIDs
        // One line right, so the second player has something to catch up on, then a miss.
        _ = finish(&e, right: true)
        arm(&e)
        let after = finish(&e, right: false)
        #expect(after == .nextBlank)
        #expect(e.state.currentPlayerIDs != first)
        e.suspend(now: now)
        var back = try JSONDecoder().decode(QuizEngine.self, from: JSONEncoder().encode(e))
        let next = back.resume(now: now)
        #expect(next == .newSong)
        #expect(back.sharedSong == 77)
    }

    @Test func skippingAFinaleStepChangesSong() {
        var e = atSharedSong()
        e.setSegments([4])
        arm(&e, song: 77)
        var next = finish(&e, right: false)
        if next == .nextBlank { arm(&e); next = finish(&e, right: true) }
        #expect(next == .songChoice)
        #expect(e.stage == .finale)
        arm(&e, song: 78)
        #expect(finish(&e, right: true) == .finaleOffer)
        _ = e.finaleChoice(play: true, now: now)
        arm(&e)
        #expect(e.skipRound(now: now) == .songChoice)
        #expect(e.state.finaleStep == 1)
        #expect(e.state.finaleSecured == 1000)
    }
}
