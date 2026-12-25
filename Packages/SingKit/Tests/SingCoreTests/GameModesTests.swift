import Foundation
import Testing
@testable import SingCore

/// The rules that make each game fair and let it reach its end.
@Suite struct GameModesTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let words = ["un", "deux", "trois", "quatre"]

    func players(_ n: Int = 2) -> [QuizPlayer] {
        (0..<n).map { QuizPlayer(id: "p\($0)", name: "P\($0)", colorHex: QuizPlayer.palette[$0], singerIDs: [Int64($0 + 1)]) }
    }
    func engine(_ f: QuizFormat, _ n: Int = 2, champion: QuizChampion? = nil, banks: [String: Int] = [:], _ change: (inout QuizSettings) -> Void = { _ in }) -> QuizEngine {
        var s = QuizSettings(); change(&s)
        return QuizEngine(setup: QuizSetup(format: f, players: players(n), seed: 1), settings: s, champion: champion, banks: banks, now: now)
    }
    func arm(_ e: inout QuizEngine, _ w: [String]? = nil) {
        e.beginRound(blank: plan(w ?? words), lyrics: quizLyrics((0..<30).map { "ligne \($0) a b c" }), language: "fr", now: now)
        e.stop(now: now)
        e.startAnswering(now: now)
    }
    func play(_ e: inout QuizEngine, right: Bool) -> QuizNext {
        arm(&e)
        for id in e.state.currentPlayerIDs { e.guess(id, words: right ? words : []) }
        e.lockAll(now: now); e.reveal(now: now); e.outcome(now: now)
        return e.next(now: now)
    }

    @Test func duelGrowsOnlyWhenBothAreRightAndStopsGrowing() {
        var e = engine(.duel)
        #expect(e.duelBlanks == 2)
        _ = play(&e, right: false)
        #expect(e.duelBlanks == 1)
        _ = play(&e, right: false)
        #expect(e.state.duelWords == 3)
        for _ in 0..<12 { _ = play(&e, right: true); _ = play(&e, right: true) }
        #expect(e.state.duelWords == QuizEngine.duelMaxWords)
        _ = play(&e, right: false)
        #expect(play(&e, right: true) == .gameOver)
        #expect(e.state.winnerIDs == ["p1"])
    }

    @Test func aDuelWithoutTheHolderLeavesTheTitleAlone() {
        let holder = QuizChampion(playerID: "x", name: "Zoé", singerIDs: [9], streak: 4, bestStreak: 4, cagnotte: 5000)
        var e = engine(.duel, champion: holder)
        _ = play(&e, right: true); _ = play(&e, right: false)
        #expect(e.state.winnerIDs == ["p0"])
        #expect(e.state.champion == holder)
        #expect(e.state.title == "Vainqueur du duel")
    }

    @Test func aNewHolderShowsTheirOwnCagnotte() {
        let holder = QuizChampion(playerID: "x", name: "P1", singerIDs: [2], streak: 4, bestStreak: 4, cagnotte: 5000)
        var e = engine(.duel, champion: holder, banks: ["singers:1": 700, "singers:2": 5000])
        _ = play(&e, right: true); _ = play(&e, right: false)
        #expect(e.state.champion?.name == "P0")
        #expect(e.state.champion?.streak == 1)
        #expect(e.state.champion?.cagnotte == 700)
    }

    @Test func standingInForAnAbsentHolderDoesNotInheritTheStreak() {
        let holder = QuizChampion(playerID: "x", name: "Zoé", singerIDs: [9], streak: 4, bestStreak: 4)
        var e = engine(.match, champion: holder) { $0.finale = false }
        var next = QuizNext.board
        for i in 0..<QuizEngine.themeTurns {
            e.showBoard((0..<5).map { QuizTheme(id: "t\(i)\($0)", name: "T", kind: "k", symbol: "s", count: 2, points: 50) }, now: now)
            _ = e.chooseTheme("t\(i)0")
            next = play(&e, right: e.state.currentPlayerIDs == ["p0"])
        }
        e.setSegments([4])
        while next != .gameOver { next = play(&e, right: false) }
        #expect(e.state.winnerIDs == ["p0"])
        #expect(e.state.champion?.streak == 1)
        #expect(e.state.title == "Nouveau tenant du titre")
    }

    @Test func skippingASongDoesNotCostTheTurn() {
        var p = engine(.parcours, 1)
        p.showBoard([QuizTheme(id: "a", name: "A", kind: "k", symbol: "s", count: 2)], now: now)
        _ = p.chooseTheme("a")
        arm(&p)
        #expect(p.skipRound(now: now) == .board)
        #expect(p.state.levelIndex == 0)

        var m = engine(.match)
        let themes = QuizEngine.themeValues.map { QuizTheme(id: "t\($0)", name: "T", kind: "k", symbol: "s", count: 2, points: $0) }
        m.showBoard(themes, now: now)
        _ = m.chooseTheme("t50")
        arm(&m)
        let who = m.state.currentPlayerIDs
        #expect(m.skipRound(now: now) == .board)
        #expect(m.state.currentPlayerIDs == who)
        #expect(m.state.themes.count == 5)

        var party = engine(.ensemble)
        arm(&party)
        #expect(party.skipRound(now: now) == .newSong)
        #expect(party.state.round == 0)
    }

    @Test func aDroppedRoundGivesItsJokersBackAndAPlayedOneDoesNot() {
        var e = engine(.ensemble)
        arm(&e)
        _ = e.useJoker("p0", .initiales, now: now)
        #expect(e.state.jokersLeft["p0"]?.initiales == 0)
        e.replayRound(now: now)
        #expect(e.state.jokersLeft["p0"]?.initiales == 1)
        arm(&e)
        _ = e.useJoker("p0", .initiales, now: now)
        e.lockAll(now: now); e.reveal(now: now); e.outcome(now: now)
        _ = e.next(now: now)
        e.suspend(now: now)
        #expect(e.state.jokersLeft["p0"]?.initiales == 0)
    }

    @Test func aJokerWithNothingToGiveIsKept() {
        var e = engine(.ensemble)
        arm(&e, ["seul"])
        #expect(e.useJoker("p0", .deuxMots, now: now) == nil)
        #expect(e.state.jokersLeft["p0"]?.deuxMots == 1)
    }

    @Test func singingTheWholeLineAroundAGivenWordKeepsEveryWordInPlace() {
        var e = engine(.ensemble)
        arm(&e)
        _ = e.useJoker("p0", .deuxMots, now: now)
        e.transcript("p0", words: words)
        #expect(e.state.guesses["p0"]?.words == words)
        // Or only the missing ones.
        let given = Set(e.state.blank!.seen(by: "p0").hints.map(\.index))
        e.transcript("p0", words: words.indices.filter { !given.contains($0) }.map { words[$0] })
        #expect(e.state.guesses["p0"]?.words == words)
    }

    @Test func noSpeedBonusWhenTheClockLocksEveryone() {
        var e = engine(.ensemble)
        arm(&e)
        e.guess("p0", words: words); e.guess("p1", words: words)
        e.lockAll(now: now); e.reveal(now: now); e.outcome(now: now)
        #expect(e.state.scores["p0"] == e.state.scores["p1"])
    }

    @Test func aTieKeepsTheWinnerFirst() {
        var s = QuizState(format: .match, players: players(), levels: [])
        s.scores = ["p0": 30, "p1": 30]
        s.winnerIDs = ["p1"]
        #expect(s.ranking.map(\.id) == ["p1", "p0"])
    }

    @Test func twoPlayersNeverShareAnID() {
        let p = QuizPlayer(id: "same", name: "A", colorHex: "#FFB547")
        let e = QuizEngine(setup: QuizSetup(format: .match, players: [p, p]), settings: QuizSettings(), now: now)
        #expect(Set(e.state.players.map(\.id)).count == 2)
    }

    @Test func aBattleSharesTheLinesOut() {
        let l = quizLyrics((0..<7).map { "ligne \($0) a b c" }).battle(between: ["Ana", "Bob", "Cleo"])
        #expect(l.voices.count == 3)
        #expect(l.lines.map(\.agent) == [1, 2, 3, 1, 2, 3, 1].map { "battle-\($0)" })
        #expect(l.agents.map(\.name) == ["Ana", "Bob", "Cleo"])
        // A duet keeps its own two parts, in the order they are heard.
        var duet = quizLyrics(["a b", "c d", "e f"])
        duet.agents = [Agent(id: "v1"), Agent(id: "v2")]
        for (i, a) in ["v2", "v1", "v2"].enumerated() { duet.lines[i].agent = a }
        let b = duet.battle(between: ["Ana", "Bob"])
        #expect(b.lines.map(\.agent) == ["v2", "v1", "v2"])
        #expect(b.agents.first { $0.id == "v2" }?.name == "Ana")
    }

    @Test func aBackAndForthDuelNeverAsksTheSameLineTwice() {
        let l = quizLyrics((0..<40).map { $0 % 2 == 0 ? "toujours le même refrain ici" : "couplet \($0) avec des mots" })
        let all = QuizPlanner.blanks(in: l, duration: 400, counts: [4, 4, 4], leadIn: 20)
        #expect(Set(all.map { $0.words.joined(separator: " ") }).count == all.count)
        let more = QuizPlanner.blanks(in: l, duration: 400, counts: [4], leadIn: 20, played: all)
        #expect(more.first.map { m in all.allSatisfy { $0.words != m.words && $0.endTime < m.startTime } } != false)
    }
}
