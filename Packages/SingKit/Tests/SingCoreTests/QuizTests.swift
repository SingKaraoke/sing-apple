import Foundation
import Testing
@testable import SingCore

// MARK: Helpers

/// A song with one line every 5 s, each word 0.4 s long.
func quizLyrics(_ texts: [String], start: Double = 2, step: Double = 5, language: String = "fr") -> Lyrics {
    var lines: [LyricLine] = []
    for (i, text) in texts.enumerated() {
        let t0 = start + Double(i) * step
        let words = text.split(separator: " ").map(String.init)
        let segs = words.enumerated().map { j, w in LyricSegment(text: w, start: t0 + Double(j) * 0.4, end: t0 + Double(j) * 0.4 + 0.35) }
        lines.append(LyricLine(id: i, start: t0, end: segs.last?.end ?? t0 + 1, segments: segs))
    }
    var l = Lyrics(kind: .word, source: .manual, language: language, lines: lines)
    l.language = language
    return l
}

func quizSong(_ id: SongID, plays: Int = 0, year: Int? = 1985, genre: String? = "Pop", language: String = "fr", lines: Int = 40, title: String? = nil, artist: String = "Artiste") -> QuizCandidate {
    let texts = (0..<lines).map { i in i % 4 == 3 ? "on chante tous ensemble ce soir" : "ligne numéro \(i) de la chanson ici" }
    let l = quizLyrics(texts, language: language)
    let s = SongSummary(id: id, title: title ?? "Chanson \(id)", artist: artist, durationMs: Int((Double(lines) * 5 + 10) * 1000), year: year, genre: genre, language: language,
                        readiness: .ready, lyricsKind: .word, playCount: plays)
    return QuizCandidate(song: s, lyrics: l)
}

/// `#expect` cannot hold a mutating call; this can.
func ck(_ condition: Bool, _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(condition, comment, sourceLocation: sourceLocation)
}

func players(_ n: Int) -> [QuizPlayer] {
    (0..<n).map { QuizPlayer(id: "p\($0)", name: ["Ana", "Bob", "Cléo", "Dan"][$0 % 4], colorHex: QuizPlayer.palette[$0], singerIDs: [Int64($0 + 1)]) }
}

func plan(_ words: [String], start: Double = 100) -> QuizBlankPlan {
    QuizBlankPlan(firstLine: 20, lastLine: 20, words: words, startTime: start, endTime: start + 2, playFrom: start - 40, repeated: false)
}

// MARK: Judge

@Suite struct QuizJudgeTests {
    func j(_ e: String, _ a: String, _ s: QuizStrictness = .fair, _ lang: String = "fr") -> [Bool] {
        QuizJudge.judge(expected: e.split(separator: " ").map(String.init), answered: a.split(separator: " ").map(String.init), strictness: s, language: lang)
    }

    /// Found on the tablet: "all zzz need" was all right for "all I need", "all I" sounding like "all".
    @Test func shortWordCannotHideInItsNeighbour() {
        #expect(j("all I need is a beauty", "all zzz need is a beauty", .fair, "en") == [true, false, true, true, true, true])
        #expect(j("all I need", "all need", .fair, "en") == [true, false, true])
    }

    @Test func exactAnswerIsRight() {
        #expect(j("je t'aime encore", "je t'aime encore") == [true, true, true])
    }

    @Test func caseAccentsAndPunctuationDoNotMatter() {
        #expect(j("Été, déjà!", "ete deja") == [true, true])
        #expect(j("L’amour", "l'amour") == [true])
    }

    @Test func elisionsAndApostrophesMatchSplitOrMerged() {
        #expect(j("j'ai", "j ai") == [true])
        #expect(j("aujourd'hui", "aujourd hui") == [true])
        #expect(j("aujourd'hui", "aujourdhui") == [true])
        #expect(j("c'est la vie", "c est la vie") == [true, true, true])
    }

    @Test func hyphensAreSpaces() {
        #expect(j("peut-être", "peut être") == [true])
        #expect(j("rock-n-roll", "rock n roll") == [true])
    }

    @Test func numbersInDigitsMatchWords() {
        #expect(j("deux mains", "2 mains") == [true, true])
        #expect(j("2 mains", "deux mains") == [true, true])
        #expect(j("vingt-et-un ans", "21 ans") == [true, true])
        #expect(j("seven days", "7 days", .fair, "en") == [true, true])
    }

    @Test func okayAndOk() {
        #expect(j("okay baby", "ok baby", .strict, "en") == [true, true])
    }

    @Test func frenchHomophonesNeedFairMode() {
        #expect(j("un verre de vin", "un vert de vingt") == [true, true, true, true])
        #expect(j("un verre", "un vert", .strict) == [true, false])
        #expect(j("ils chantent", "il chante") == [true, true])
        #expect(j("je chantais", "je chanter") == [true, true])
        #expect(j("le bateau", "le bato") == [true, true])
    }

    @Test func englishSoundAlikes() {
        #expect(j("I knew you were there", "I new you were their", .fair, "en") == [true, true, true, true, true])
        #expect(j("night", "knight", .fair, "en") == [true])
    }

    @Test func wrongWordsStayWrong() {
        #expect(j("je t'aime encore", "je te quitte encore") == [true, false, true])
        #expect(j("rouge", "bleu") == [false])
    }

    @Test func missingAndExtraWords() {
        #expect(j("on ira tous au paradis", "on ira au paradis") == [true, true, false, true, true])
        #expect(j("tous au paradis", "oui tous au paradis") == [true, true, true])
        #expect(j("un deux trois", "") == [false, false, false])
    }

    @Test func lenientAcceptsTyposAndPlurals() {
        #expect(j("lumière", "lumiere") == [true])
        #expect(j("dancing", "dancin", .fair, "en") == [false])
        #expect(j("dancing", "dancin", .lenient, "en") == [true])
        #expect(j("dreams", "dream", .lenient, "en") == [true])
        #expect(j("dreams", "dream", .strict, "en") == [false])
        #expect(j("chat", "chien", .lenient) == [false])
    }

    @Test func roundIsRightOnlyWhenEveryWordIs() {
        #expect(QuizJudge.allRight([true, true]))
        #expect(!QuizJudge.allRight([true, false]))
        #expect(!QuizJudge.allRight([]))
    }

    @Test func phoneticKeysGroupFrenchSounds() {
        let k = QuizJudge.frenchKey
        #expect(k("vert") == k("verre"))
        #expect(k("vers") == k("vert"))
        #expect(k("pharmacie") == k("farmacie"))
        #expect(k("eau") == k("o"))
        #expect(k("chanter") == k("chanté"))
        #expect(k("pain") == k("pin"))
    }
}

// MARK: Planner

@Suite struct QuizPlannerTests {
    @Test func onlyReadyWordSyncedLongSongsAreEligible() {
        var short = quizSong(1, lines: 10)
        short.song.durationMs = 60_000
        var notReady = quizSong(2)
        notReady.ready = false
        var lineOnly = quizSong(3)
        lineOnly.lyrics.kind = .line
        let ok = quizSong(4)
        let e = QuizPlanner.eligible([short, notReady, lineOnly, ok], settings: QuizSettings())
        #expect(e.map(\.song.id) == [4])
    }

    @Test func languageFilterAndRecentRepeats() {
        var s = QuizSettings()
        s.languages = ["en"]
        let pool = [quizSong(1, language: "fr"), quizSong(2, language: "en")]
        #expect(QuizPlanner.eligible(pool, settings: s).map(\.song.id) == [2])
        var recent = (1...8).map { quizSong(Int64($0)) }
        recent[0].lastQuizAt = .now.addingTimeInterval(-86400)
        #expect(!QuizPlanner.eligible(recent, settings: QuizSettings()).contains { $0.song.id == 1 })
        // A small pool keeps everything.
        let small = [recent[0], recent[1]]
        #expect(QuizPlanner.eligible(small, settings: QuizSettings()).count == 2)
    }

    @Test func blankRespectsEveryRule() {
        let c = quizSong(1)
        let duration = Double(c.song.durationMs) / 1000
        for seed in 1...30 {
            var rng = SeededRandom(seed: UInt64(seed))
            guard let b = QuizPlanner.blank(in: c.lyrics, duration: duration, words: 3...4, leadIn: 40, preferRepeated: nil, rng: &rng) else { Issue.record("no blank"); return }
            #expect((3...4).contains(b.words.count))
            #expect(b.startTime >= duration * 0.25)
            #expect(b.startTime >= 40)
            #expect(c.lyrics.lines.contains { $0.start == b.startTime })
            #expect(b.playFrom <= b.startTime - 30)
            #expect(c.lyrics.lines.contains { abs($0.start - 1 - b.playFrom) < 0.001 } || b.playFrom == 0)
        }
    }

    @Test func blankIsDeterministicForASeed() {
        let c = quizSong(1)
        var a = SeededRandom(seed: 42), b = SeededRandom(seed: 42)
        let x = QuizPlanner.blank(in: c.lyrics, duration: 210, words: 5...6, leadIn: 40, preferRepeated: nil, rng: &a)
        let y = QuizPlanner.blank(in: c.lyrics, duration: 210, words: 5...6, leadIn: 40, preferRepeated: nil, rng: &b)
        #expect(x == y)
        #expect(x != nil)
    }

    @Test func lowLevelsPreferTheChorusHighLevelsAvoidIt() {
        let c = quizSong(1)
        var rng = SeededRandom(seed: 3)
        let easy = QuizPlanner.blank(in: c.lyrics, duration: 210, words: 6...6, leadIn: 40, preferRepeated: true, rng: &rng)
        #expect(easy?.repeated == true)
        #expect(easy?.words.joined(separator: " ") == "on chante tous ensemble ce soir")
        let hard = QuizPlanner.blank(in: c.lyrics, duration: 210, words: 7...8, leadIn: 40, preferRepeated: false, rng: &rng)
        #expect(hard?.repeated == false)
    }

    @Test func blankSpansTwoLinesWhenOneIsTooShort() {
        let texts = (0..<30).map { $0 == 12 ? "tu sais" : ($0 == 13 ? "je reviendrai demain matin" : "oh oh oh yeah") }
        let l = quizLyrics(texts, start: 50, step: 2)
        var rng = SeededRandom(seed: 1)
        let b = QuizPlanner.blank(in: l, duration: 200, words: 5...6, leadIn: 40, preferRepeated: nil, rng: &rng)
        #expect(b?.words == ["tu", "sais", "je", "reviendrai", "demain", "matin"])
        #expect(b?.lastLine == 13)
    }

    @Test func adLibLinesAreSkipped() {
        let texts = (0..<30).map { $0 == 20 ? "elle danse dans la nuit" : "oh yeah la la na na" }
        var rng = SeededRandom(seed: 9)
        let b = QuizPlanner.blank(in: quizLyrics(texts), duration: 160, words: 3...5, leadIn: 40, preferRepeated: nil, rng: &rng)
        #expect(b?.words == ["elle", "danse", "dans", "la", "nuit"])
    }

    @Test func wordsCountAsWritten() {
        let texts = (0..<30).map { $0 == 15 ? "j'ai rêvé d'aujourd'hui, peut-être" : "oh yeah" }
        var rng = SeededRandom(seed: 1)
        let b = QuizPlanner.blank(in: quizLyrics(texts), duration: 160, words: 3...4, leadIn: 40, preferRepeated: nil, rng: &rng)
        #expect(b?.words == ["j'ai", "rêvé", "d'aujourd'hui", "peut-être"])
    }

    @Test func duelBlanksFollowEachOtherInTheSong() {
        let c = quizSong(1, lines: 60)
        let list = QuizPlanner.blanks(in: c.lyrics, duration: 310, counts: [3, 4, 5, 6], leadIn: 40)
        #expect(!list.isEmpty)
        for (a, b) in zip(list, list.dropFirst()) { #expect(b.startTime > a.endTime) }
        for (b, n) in zip(list, [3, 4, 5, 6]) { #expect(b.words.count == n) }
    }

    @Test func themesHaveTwoUnusedSongsAndDifferentKinds() {
        let pool = (1...12).map { quizSong(Int64($0), plays: $0 % 3, year: $0 < 6 ? 1985 : 1999, genre: $0 % 2 == 0 ? "Rock" : "Pop", artist: $0 < 5 ? "Goldman" : "Autre \($0)") }
        var rng = SeededRandom(seed: 7)
        let t = QuizPlanner.themes(pool, players: players(1), used: [], rng: &rng)
        #expect(t.count == 2)
        #expect(t[0].theme.kind != t[1].theme.kind)
        #expect(t.allSatisfy { $0.songIDs.count >= 2 })
        let all = QuizPlanner.allThemes(pool, players: players(1), used: [])
        #expect(all.contains { $0.theme.name == "Les années 80" })
        #expect(all.contains { $0.theme.kind == "artist" && $0.theme.name == "Goldman" })
        let used = Set((1...4).map(Int64.init))
        #expect(!QuizPlanner.allThemes(pool, players: players(1), used: used).contains { $0.theme.kind == "artist" })
    }

    @Test func themesAreDeterministic() {
        let pool = (1...12).map { quizSong(Int64($0), year: 1970 + $0 * 3) }
        var a = SeededRandom(seed: 11), b = SeededRandom(seed: 11)
        #expect(QuizPlanner.themes(pool, players: [], used: [], rng: &a).map(\.theme.id) == QuizPlanner.themes(pool, players: [], used: [], rng: &b).map(\.theme.id))
    }

    @Test func keywordThemesReadTitles() {
        let pool = [quizSong(1, title: "Love me tender"), quizSong(2, title: "L'amour toujours"), quizSong(3, title: "Rien")]
        let all = QuizPlanner.allThemes(pool, players: [], used: [])
        #expect(all.first { $0.theme.id == "kw-love" }?.songIDs.sorted() == [1, 2])
    }

    @Test func pickSongFavoursKnownSongsAtLowLevels() {
        let pool = [quizSong(1, plays: 50), quizSong(2, plays: 0)]
        var low = 0, high = 0
        var rng = SeededRandom(seed: 5)
        for _ in 0..<200 {
            if QuizPlanner.pickSong(from: [1, 2], pool: pool, level: 10, used: [], rng: &rng)?.song.id == 1 { low += 1 }
            if QuizPlanner.pickSong(from: [1, 2], pool: pool, level: 50, used: [], rng: &rng)?.song.id == 1 { high += 1 }
        }
        #expect(low > 150)
        #expect(high < 50)
    }

    @Test func wordRanges() {
        let s = QuizSettings()
        #expect(s.wordRange(level: 10) == 3...4)
        #expect(s.wordRange(level: 50) == 8...10)
        #expect(s.wordRange(level: nil) == 10...14)
        #expect(s.wordRange(level: 35) == 5...6)
    }

    @Test func masksKeepApostrophesAndHyphens() {
        #expect(QuizBlank.mask("j'ai") == "_'__")
        #expect(QuizBlank.mask("peut-être") == "____-____")
        #expect(QuizBlank.letters("aujourd'hui") == 10)
    }
}

// MARK: Engine

@Suite struct QuizEngineTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    func engine(_ format: QuizFormat, _ n: Int = 1, _ change: (inout QuizSettings) -> Void = { _ in }) -> QuizEngine {
        var s = QuizSettings()
        change(&s)
        return QuizEngine(setup: QuizSetup(format: format, players: players(n), seed: 1), settings: s, now: now)
    }

    /// Plays one round with these answers by player, through every phase.
    func round(_ e: inout QuizEngine, _ words: [String], answers: [String: String]) {
        if e.state.phase == .board, let t = e.state.themes.first { e.chooseTheme(t.id) }
        e.revealSong(QuizSong(id: Int64(e.state.round + 1), title: "T", artist: "A"), now: now)
        e.beginRound(blank: plan(words), lyrics: quizLyrics((0..<30).map { "ligne \($0) a b c" }), language: "fr", now: now)
        e.setPhase(.approach, now: now)
        e.stop(now: now)
        e.startAnswering(now: now)
        for (id, a) in answers {
            e.transcript(id, words: a.split(separator: " ").map(String.init))
            e.lock(id, now: now.addingTimeInterval(Double(a.count)))
        }
        e.beginSuspense(now: now)
        e.reveal(now: now)
        while !e.revealDone { e.revealNextWord() }
        e.outcome(now: now)
        e.playOut(now: now)
    }

    @Test func expectedWordsStayOffTheStateUntilTheReveal() throws {
        var e = engine(.ensemble)
        e.revealSong(QuizSong(id: 1, title: "T", artist: "A"), now: now)
        e.beginRound(blank: plan(["secret", "mots", "ici"]), lyrics: quizLyrics((0..<30).map { "ligne \($0)" }), language: "fr", now: now)
        let json = String(decoding: try SingProtocol.encoder().encode(e.state), as: UTF8.self)
        #expect(!json.contains("secret"))
        #expect(e.state.blank?.letterCounts == [6, 4, 3])
        #expect(e.state.lines?.allSatisfy { $0.id < 20 } == true)
        e.stop(now: now)
        e.lockAll(now: now)
        e.beginSuspense(now: now)
        e.reveal(now: now)
        #expect(e.state.expectedWords == ["secret", "mots", "ici"])
    }

    @Test func phasesRunInOrder() {
        var e = engine(.ensemble)
        #expect(e.state.phase == .intro)
        e.revealSong(QuizSong(id: 1, title: "T", artist: "A"), now: now)
        #expect(e.state.phase == .songReveal)
        e.beginRound(blank: plan(["a", "b", "c"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        #expect(e.state.phase == .playing)
        e.stop(now: now)
        #expect(e.state.phase == .stopped)
        e.startAnswering(now: now)
        #expect(e.state.phase == .answering)
        let r3 = e.lock("p0", now: now)
        #expect(r3)
        #expect(e.state.phase == .locked)
        e.beginSuspense(now: now)
        e.reveal(now: now)
        #expect(e.state.phase == .reveal)
        e.outcome(now: now)
        #expect(e.state.phase == .outcome)
    }

    @Test func transcriptFillsSlotsInOrderAndDropsExtras() {
        var e = engine(.ensemble)
        e.beginRound(blank: plan(["a", "b", "c"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        e.transcript("p0", words: ["Un,", "deux"])
        #expect(e.state.guesses["p0"]?.words == ["un", "deux", ""])
        e.transcript("p0", words: ["un", "deux", "trois", "quatre"])
        #expect(e.state.guesses["p0"]?.words == ["un", "deux", "trois"])
        e.transcript("p0", words: [])
        #expect(e.state.guesses["p0"]?.words == ["un", "deux", "trois"])
        e.editWord("p0", index: 1, text: "Dos")
        #expect(e.state.guesses["p0"]?.words == ["un", "dos", "trois"])
        e.resing("p0")
        #expect(e.state.guesses["p0"]?.words == ["", "", ""])
        e.lock("p0", now: now)
        e.transcript("p0", words: ["late"])
        #expect(e.state.guesses["p0"]?.words == ["", "", ""])
    }

    @Test func leavingAfterTheResultKeepsThePoints() {
        var e = engine(.ensemble)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        #expect(e.state.scores["p0"] == 15)
        let closed = e.closeShownRound(now: now)
        #expect(closed?.next == .newSong)
        e.suspend(now: now)
        #expect(e.state.scores["p0"] == 15)
        let r = e.resume(now: now)
        #expect(r == .newSong)
        #expect(e.state.round == 1)
    }

    @Test func leavingBeforeTheResultReplaysTheRound() {
        var e = engine(.ensemble)
        e.beginRound(blank: plan(["a", "b"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        ck(e.closeShownRound(now: now) == nil)
        e.suspend(now: now)
        _ = e.resume(now: now)
        #expect(e.state.round == 0)
        #expect(e.state.scores["p0", default: 0] == 0)
    }

    @Test func partialPointsWhenEnabled() {
        var e = engine(.ensemble) { $0.partialPoints = true }
        round(&e, ["un", "deux", "trois", "quatre"], answers: ["p0": "un deux trois cinq"])
        #expect(e.state.scores["p0"] == 8)
    }

    @Test func jokersFillWordsAndShowInitials() {
        var e = engine(.ensemble)
        e.beginRound(blank: plan(["un", "deux", "trois", "quatre"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        e.transcript("p0", words: ["un"])
        guard case .filled(let idx)? = e.useJoker("p0", .deuxMots, now: now) else { Issue.record("no fill"); return }
        #expect(idx.count == 2)
        #expect(e.state.jokersLeft["p0"]?.deuxMots == 0)
        for i in idx { #expect(e.state.guesses["p0"]?.words[i] == ["un", "deux", "trois", "quatre"][i]) }
        let r11 = e.useJoker("p0", .deuxMots, now: now)
        #expect(r11 == nil)
        let r12 = e.useJoker("p0", .initiales, now: now)
        #expect(r12 == .initials)
        #expect(e.state.blank?.hints.filter { $0.kind == "initial" }.count == 2)
        let r13 = e.useJoker("p0", .reecoute, now: now)
        #expect(r13 == .replay)
        #expect(e.state.jokersLeft["p0"] == QuizJokerCounts(deuxMots: 0, initiales: 0, reecoute: 0))
        // Hinted words cannot be edited and are right at the reveal.
        e.editWord("p0", index: idx[0], text: "faux")
        #expect(e.state.guesses["p0"]?.words[idx[0]] != "faux")
        e.lockAll(now: now)
        e.reveal(now: now)
        for i in idx { #expect(e.state.verdicts?["p0"]?[i] == true) }
    }

    @Test func practiceHasUnlimitedJokersAndNoPoints() {
        var e = engine(.entrainement)
        e.beginRound(blank: plan(["un", "deux", "trois"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        for _ in 0..<5 { #expect(e.useJoker("p0", .reecoute, now: now) == .replay) }
        e.lockAll(now: now)
        e.reveal(now: now)
        e.outcome(now: now)
        #expect(e.state.scores["p0"] == 0)
        let r14 = e.next(now: now)
        #expect(r14 == .newSong)
    }

    @Test func ensembleScoresEveryoneWithABonusForTheFirstRightLock() {
        var e = engine(.ensemble, 3) { $0.partyRounds = 2 }
        #expect(e.state.levels == [10, 30])
        #expect(e.state.currentPlayerIDs == ["p0", "p1", "p2"])
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c", "p1": "a  b c ", "p2": "x"])
        // p0 locked first (shorter answer text = earlier lock in the helper).
        #expect(e.state.scores["p0"] == 15)
        #expect(e.state.scores["p1"] == 10)
        #expect(e.state.scores["p2"] == 0)
        let r20 = e.next(now: now)
        #expect(r20 == .newSong)
        round(&e, ["a", "b", "c", "d", "e"], answers: ["p2": "a b c d e"])
        #expect(e.state.scores["p2"] == 35)
        let r21 = e.next(now: now)
        #expect(r21 == .gameOver)
        #expect(e.state.winnerIDs == ["p2"])
    }

    @Test func refereeFlipsAWordAndThePointsFollow() {
        var e = engine(.ensemble)
        round(&e, ["vert", "de", "rage"], answers: ["p0": "verre de race"])
        #expect(e.state.scores["p0"] == 0)
        let r22 = e.override("p0", index: 2, correct: true, now: now)
        #expect(r22)
        #expect(e.state.verdicts?["p0"] == [true, true, true])
        #expect(e.state.scores["p0"] == 15)
        let r23 = e.override("p0", index: 0, correct: false, now: now)
        #expect(r23)
        #expect(e.state.scores["p0"] == 0)
        #expect(e.state.event?.kind == "referee")
    }

    @Test func replayAndSkipUndoTheRound() {
        var e = engine(.ensemble)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        #expect(e.state.scores["p0"] == 15)
        e.replayRound(now: now)
        #expect(e.state.scores["p0"] == 0)
        #expect(e.state.phase == .songReveal)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        let r24 = e.skipRound(now: now)
        #expect(r24 == .newSong)
        #expect(e.state.scores["p0"] == 0)
    }

    @Test func suspendAndResumeKeepTheGame() throws {
        var e = engine(.ensemble)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        _ = e.next(now: now)
        e.revealSong(QuizSong(id: 9, title: "T", artist: "A"), now: now)
        e.suspend(now: now)
        #expect(e.state.phase == .suspended)
        #expect(e.state.suspended)
        // The suspended game survives a trip through JSON (it is saved in the database).
        let data = try JSONEncoder().encode(e)
        var back = try JSONDecoder().decode(QuizEngine.self, from: data)
        let r25 = back.resume(now: now)
        #expect(r25 == .newSong)
        #expect(!back.state.suspended)
        #expect(back.state.scores["p0"] == 15)
    }

    // MARK: Le Match

    func matchThemes() -> [QuizTheme] {
        QuizEngine.themeValues.map { QuizTheme(id: "t\($0)", name: "Thème \($0)", kind: "k", symbol: "s", count: 2, points: $0) }
    }

    /// A themes-round turn: the current player picks the theme worth `points`, keeps the first of two songs, answers.
    func pick(_ e: inout QuizEngine, _ points: Int, right: Bool) {
        if e.state.phase != .board { e.showBoard(e.state.themes.isEmpty ? matchThemes() : e.state.themes, now: now) }
        ck(e.chooseTheme("t\(points)"))
        e.offerSongs([QuizSong(id: Int64(100 + points), title: "A", artist: "X"), QuizSong(id: Int64(200 + points), title: "B", artist: "Y")], now: now)
        #expect(e.state.phase == .songChoice)
        ck(e.chooseSong(Int64(100 + points)) != nil)
        let n = QuizEngine.themeWords[points]!.lowerBound
        let words = (0..<n).map { "mot\($0)" }
        round(&e, words, answers: [e.state.currentPlayerIDs[0]: right ? words.joined(separator: " ") : "faux"])
    }

    /// One line of the shared song, sung by whoever's turn it is.
    func line(_ e: inout QuizEngine, _ words: [String], _ answer: String) -> QuizNext {
        round(&e, words, answers: [e.state.currentPlayerIDs[0]: answer])
        return e.next(now: now)
    }

    /// Themes round ending at holder 20, challenger 30: the holder sings the shared song first.
    func matchAtCommon(finale: Bool = true) -> QuizEngine {
        var e = engine(.match, 2) { $0.finale = finale }
        pick(&e, 20, right: true)
        _ = e.next(now: now)
        pick(&e, 30, right: true)
        _ = e.next(now: now)
        pick(&e, 40, right: false)
        _ = e.next(now: now)
        pick(&e, 50, right: false)
        ck(e.next(now: now) == .newSong)
        e.setSegments([4, 4, 4])
        return e
    }

    @Test func themesRoundAlternatesHolderFirstAndScoresAllOrNothing() {
        let holder = QuizChampion(playerID: "old", name: "Bob", singerIDs: [2], streak: 2, bestStreak: 2)
        var e = QuizEngine(setup: QuizSetup(format: .match, players: players(2), seed: 1), settings: QuizSettings(), champion: holder, now: now)
        // Bob holds the title from an earlier game: he picks first.
        #expect(e.state.holderID == "p1")
        #expect(e.state.currentPlayerIDs == ["p1"])
        #expect(e.state.jokersLeft["p1"]?.deuxMots == 0)
        pick(&e, 30, right: true)
        #expect(e.wordRange == 4...5 || e.state.phase == .playOut)
        #expect(e.state.scores["p1"] == 30)
        ck(e.next(now: now) == .board)
        #expect(e.state.themes.count == 4)
        #expect(!e.state.themes.contains { $0.points == 30 })
        #expect(e.state.currentPlayerIDs == ["p0"])
        pick(&e, 50, right: false)
        #expect(e.state.scores["p0"] == 0)
        ck(e.next(now: now) == .board)
        #expect(e.state.currentPlayerIDs == ["p1"])
        pick(&e, 10, right: true)
        _ = e.next(now: now)
        pick(&e, 20, right: true)
        #expect(e.state.scores["p0"] == 20)
        // Four songs played: the shared song, the player behind first, the other isolated.
        ck(e.next(now: now) == .newSong)
        #expect(e.state.stage == .common)
        #expect(e.state.phase == .roundIntro)
        #expect(e.state.turnOrder == ["p0", "p1"])
        #expect(e.state.currentPlayerIDs == ["p0"])
        #expect(e.state.isolatedIDs == ["p1"])
        #expect(e.state.themes.isEmpty)
    }

    @Test func themeWordCountsFollowThePoints() {
        #expect(QuizEngine.themeWords[10] == 2...2)
        #expect(QuizEngine.themeWords[20] == 3...3)
        #expect(QuizEngine.themeWords[30] == 4...5)
        #expect(QuizEngine.themeWords[40] == 6...7)
        #expect(QuizEngine.themeWords[50] == 8...9)
        var e = engine(.match, 2)
        e.showBoard(matchThemes(), now: now)
        e.chooseTheme("t40")
        #expect(e.roundLevel == 40)
        #expect(e.wordRange == 6...7)
        #expect(e.state.currentLevel == 40)
    }

    @Test func replaysPerSongResetEachThemeSong() {
        var e = engine(.match, 2) { $0.replaysPerSong = 2 }
        e.showBoard(matchThemes(), now: now)
        e.chooseTheme("t10")
        e.offerSongs([QuizSong(id: 1, title: "A", artist: "X"), QuizSong(id: 2, title: "B", artist: "Y")], now: now)
        e.revealSong(e.chooseSong(1)!, now: now)
        #expect(e.state.jokersLeft["p0"] == QuizJokerCounts(deuxMots: 0, initiales: 0, reecoute: 2))
        e.beginRound(blank: plan(["a", "b"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        ck(e.useJoker("p0", .reecoute, now: now) == .replay)
        ck(e.useJoker("p0", .initiales, now: now) == nil)
        #expect(e.state.jokersLeft["p0"]?.reecoute == 1)
    }

    @Test func tieAfterThemesSendsTheChallengerFirst() {
        var e = engine(.match, 2)
        pick(&e, 10, right: true)
        _ = e.next(now: now)
        pick(&e, 20, right: false)
        _ = e.next(now: now)
        pick(&e, 30, right: false)
        _ = e.next(now: now)
        pick(&e, 40, right: false)
        #expect(e.state.scores["p0"] == 10)
        _ = e.next(now: now)
        // 10 - 0: the challenger is behind, sings first.
        #expect(e.state.currentPlayerIDs == ["p1"])
        var t = engine(.match, 2)
        for (i, p) in [10, 20, 30, 40].enumerated() {
            pick(&t, p, right: false)
            _ = t.next(now: now)
            _ = i
        }
        #expect(t.state.turnOrder == ["p1", "p0"])
    }

    @Test func sharedSongStopsAtTheFirstWrongWordAndCountsConsecutiveWords() {
        var e = matchAtCommon()
        #expect(e.state.currentPlayerIDs == ["p0"])
        ck(line(&e, ["a", "b", "c", "d"], "a b c d") == .nextBlank)
        #expect(e.state.scores["p0"] == 24)
        #expect(e.state.segment == 1)
        // After the lead-in the lyrics are gone: only the slots are left.
        round(&e, ["e", "f", "g", "h"], answers: ["p0": "e f g h"])
        #expect(e.state.lines == [])
        ck(e.next(now: now) == .nextBlank)
        round(&e, ["i", "j", "k", "l"], answers: ["p0": "i j k x"])
        // The reveal stops on the wrong word and shows it.
        #expect(e.revealLimit == 4)
        #expect(e.state.revealedCount == 4)
        #expect(e.state.roundPoints?["p0"] == 3)
        #expect(e.state.scores["p0"] == 31)
        // The turn passes to the challenger, from the same start, the holder isolated now.
        ck(e.next(now: now) == .nextBlank)
        #expect(e.state.currentPlayerIDs == ["p1"])
        #expect(e.state.isolatedIDs == ["p0"])
        #expect(e.state.segment == 0)
        #expect(e.state.phase == .roundIntro)
    }

    @Test func bellRingsAsSoonAsTheSecondPlayerTakesTheLead() {
        var e = matchAtCommon()
        _ = line(&e, ["a", "b", "c", "d"], "a b c d")
        _ = line(&e, ["e", "f", "g", "h"], "e f g h")
        ck(line(&e, ["i", "j", "k", "l"], "i j k l") == .nextBlank)
        #expect(e.state.scores["p0"] == 32)
        // The challenger has 30 and needs 3 words to pass 32.
        round(&e, ["a", "b", "c", "d"], answers: ["p1": "a b c d"])
        #expect(e.state.bellRang == true)
        #expect(e.revealLimit == 3)
        #expect(e.state.revealedCount == 3)
        #expect(e.state.scores["p1"] == 33)
        ck(e.next(now: now) == .songChoice)
        #expect(e.state.winnerIDs == ["p1"])
        #expect(e.state.champion?.playerID == "p1")
        #expect(e.state.champion?.streak == 1)
        #expect(e.state.title == "Nouveau tenant du titre")
        #expect(e.state.holderID == "p1")
        #expect(e.state.stage == .finale)
        #expect(e.state.currentPlayerIDs == ["p1"])
        #expect(e.state.jokersLeft["p1"] == QuizJokerCounts(deuxMots: 0, initiales: 1, reecoute: 0))
    }

    @Test func aTieKeepsTheTitleWithTheHolder() {
        var e = matchAtCommon(finale: false)
        _ = line(&e, ["a", "b", "c", "d"], "a b c d")
        _ = line(&e, ["e", "f", "g", "h"], "e f g h")
        _ = line(&e, ["i", "j", "k", "l"], "i j k l")
        // 32 against 30: two right words then a wrong one ties the scores.
        round(&e, ["a", "b", "c", "d"], answers: ["p1": "a b x d"])
        #expect(e.state.bellRang != true)
        #expect(e.state.scores["p1"] == 32)
        ck(e.next(now: now) == .gameOver)
        #expect(e.state.winnerIDs == ["p0"])
        #expect(e.state.title == "Garde son titre")
        #expect(e.state.champion?.playerID == "p0")
    }

    @Test func holderStreakGrowsWhenTheTitleIsKept() {
        let holder = QuizChampion(playerID: "old", name: "Ana", singerIDs: [1], streak: 2, bestStreak: 2, cagnotte: 3000)
        var e = QuizEngine(setup: QuizSetup(format: .match, players: players(2), seed: 1), settings: { var s = QuizSettings(); s.finale = false; return s }(),
                           champion: holder, banks: ["singers:1": 3000], now: now)
        #expect(e.state.holderID == "p0")
        #expect(e.state.banks?["p0"] == 3000)
        for (p, right) in [(50, true), (10, false), (40, false), (20, false)] {
            pick(&e, p, right: right)
            _ = e.next(now: now)
        }
        e.setSegments([4, 4])
        // The challenger is behind and misses straight away; the holder is ahead: the bell, no singing needed.
        ck(line(&e, ["a", "b", "c", "d"], "x") == .gameOver)
        #expect(e.state.event?.kind == "bell")
        #expect(e.state.winnerIDs == ["p0"])
        #expect(e.state.champion?.streak == 3)
        #expect(e.state.champion?.bestStreak == 3)
        #expect(e.state.champion?.cagnotte == 3000)
    }

    /// Plays through to the finale, won by the challenger p1.
    func atFinale(_ change: (inout QuizSettings) -> Void = { _ in }) -> QuizEngine {
        var e = engine(.match, 2, change)
        pick(&e, 20, right: true); _ = e.next(now: now)
        pick(&e, 30, right: true); _ = e.next(now: now)
        pick(&e, 40, right: false); _ = e.next(now: now)
        pick(&e, 50, right: false); _ = e.next(now: now)
        e.setSegments([4, 4, 4])
        _ = line(&e, ["a", "b", "c", "d"], "x")
        #expect(e.state.currentPlayerIDs == ["p1"])
        ck(e.next(now: now) == .songChoice || e.state.stage == .finale)
        return e
    }

    func step(_ e: inout QuizEngine, right: Bool) -> QuizNext {
        if e.state.phase == .roundIntro {
            e.offerSongs([QuizSong(id: 900, title: "F", artist: "X"), QuizSong(id: 901, title: "G", artist: "Y")], now: now)
            _ = e.chooseSong(900)
        }
        let n = QuizEngine.stepWords(e.state.finaleStep ?? 0).lowerBound
        let words = (0..<n).map { "f\($0)" }
        round(&e, words, answers: ["p1": right ? words.joined(separator: " ") : "faux"])
        return e.next(now: now)
    }

    @Test func finaleStepsSecureTotalsAndStopKeepsThem() {
        var e = atFinale()
        #expect(e.state.stage == .finale)
        #expect(e.state.finaleValues == [1000, 2000, 5000, 10000, 20000])
        #expect(e.wordRange == 2...3)
        ck(step(&e, right: true) == .finaleOffer)
        #expect(e.state.finaleSecured == 1000)
        #expect(e.state.finaleStep == 1)
        #expect(e.wordRange == 3...5)
        ck(e.finaleChoice(play: true, now: now) == .nextBlank)
        ck(step(&e, right: true) == .finaleOffer)
        // Totals, not added: the second step secures 2 000, not 3 000.
        #expect(e.state.finaleSecured == 2000)
        ck(e.finaleChoice(play: false, now: now) == .gameOver)
        #expect(e.state.phase == .gameOver)
        #expect(e.state.finaleSecured == 2000)
        #expect(e.state.banks?["p1"] == 2000)
        #expect(e.state.champion?.cagnotte == 2000)
        // The match points are not touched by the finale.
        #expect(e.state.scores["p1"] == 30)
    }

    @Test func finaleErrorKeepsTheLastSecuredAmount() {
        var e = atFinale()
        _ = step(&e, right: true)
        _ = e.finaleChoice(play: true, now: now)
        _ = step(&e, right: true)
        _ = e.finaleChoice(play: true, now: now)
        #expect(e.wordRange == 6...8)
        ck(step(&e, right: false) == .gameOver)
        #expect(e.state.finaleSecured == 2000)
        #expect(e.state.banks?["p1"] == 2000)
    }

    @Test func finaleInitialsJokerOncePerFinale() {
        var e = atFinale()
        e.offerSongs([QuizSong(id: 900, title: "F", artist: "X")], now: now)
        e.revealSong(e.chooseSong(900)!, now: now)
        e.beginRound(blank: plan(["un", "deux"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        ck(e.useJoker("p1", .initiales, now: now) == .initials)
        ck(e.useJoker("p1", .initiales, now: now) == nil)
        ck(e.useJoker("p1", .deuxMots, now: now) == nil)
    }

    @Test func doubleOrNothingAfterTheLastStep() {
        func play(_ right: Bool, double: Bool = true) -> QuizEngine {
            var e = atFinale { $0.doubleOrNothing = double }
            for _ in 0..<4 {
                ck(step(&e, right: true) == .finaleOffer)
                _ = e.finaleChoice(play: true, now: now)
            }
            let last = step(&e, right: true)
            #expect(e.state.finaleSecured == 20000)
            if !double { #expect(last == .gameOver); return e }
            #expect(last == .finaleOffer)
            #expect(e.state.doubleOffered == true)
            #expect(e.state.finaleStake == 40000)
            #expect(e.wordRange == QuizEngine.doubleWords)
            _ = e.finaleChoice(play: true, now: now)
            ck(step(&e, right: right) == .gameOver)
            return e
        }
        #expect(play(true).state.finaleSecured == 40000)
        #expect(play(false).state.finaleSecured == 0)
        #expect(play(false).state.banks?["p1"] == 0)
        #expect(play(true, double: false).state.finaleSecured == 20000)
    }

    @Test func refereeRedoesAFinaleStep() {
        var e = atFinale()
        _ = step(&e, right: true)
        _ = e.finaleChoice(play: true, now: now)
        round(&e, ["un", "deux", "trois"], answers: ["p1": "un deux trucs"])
        #expect(e.state.finaleSecured == 1000)
        ck(e.override("p1", index: 2, correct: true, now: now))
        #expect(e.state.finaleSecured == 2000)
        ck(e.override("p1", index: 2, correct: false, now: now))
        #expect(e.state.finaleSecured == 1000)
    }

    @Test func resumingTheSharedSongStartsTheTurnAgain() throws {
        var e = matchAtCommon()
        _ = line(&e, ["a", "b", "c", "d"], "a b c d")
        #expect(e.state.scores["p0"] == 24)
        round(&e, ["e", "f", "g", "h"], answers: ["p0": "e f g h"])
        e.suspend(now: now)
        var back = try JSONDecoder().decode(QuizEngine.self, from: JSONEncoder().encode(e))
        ck(back.resume(now: now) == .newSong)
        #expect(back.state.segment == 0)
        #expect(back.state.scores["p0"] == 20)
    }

    @Test func oldFormatsAndPhasesDecode() throws {
        #expect(try JSONDecoder().decode(QuizFormat.self, from: Data(#""parcours""#.utf8)) == .parcours)
        #expect(try JSONDecoder().decode(QuizFormat.self, from: Data(#""duel""#.utf8)) == .duel)
        #expect(try JSONDecoder().decode(QuizPhase.self, from: Data(#""somethingNew""#.utf8)) == .intro)
    }

    // MARK: The last word (it used to vanish with the result)

    @Test func theLastRevealedWordStaysOnScreenBeforeTheResult() {
        let s = QuizEngine.revealSchedule(count: 4)
        #expect(s.beforeEach.count == 4)
        // The last word waits longer, then stays at least as long as a word takes.
        #expect(s.beforeEach.last! > s.beforeEach.first!)
        #expect(s.holdLast >= 1.2)
        var e = engine(.ensemble)
        e.beginRound(blank: plan(["a", "b", "c"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        e.transcript("p0", words: ["a", "b", "x"])
        e.lockAll(now: now)
        e.reveal(now: now)
        for _ in 0..<3 { e.revealNextWord() }
        // Every slot, the last one included, is turned with its verdict and the expected word before the outcome.
        #expect(e.revealDone)
        #expect(e.state.phase == .reveal)
        #expect(e.state.revealedCount == 3)
        #expect(e.state.expectedWords?.last == "c")
        #expect(e.state.verdicts?["p0"]?.last == false)
        e.outcome(now: now)
        #expect(e.state.revealedCount == 3)
        #expect(e.state.expectedWords == ["a", "b", "c"])
    }

    @Test func timerLocksEverything() {
        var e = engine(.ensemble, 2) { $0.answerSeconds = 20 }
        e.beginRound(blank: plan(["a", "b", "c"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        #expect(e.state.timerEndsAt == now.addingTimeInterval(20))
        e.lock("p0", now: now)
        #expect(e.state.phase == .stopped)
        e.lockAll(now: now)
        #expect(e.state.phase == .locked)
        #expect(e.allLocked)
        #expect(e.state.guesses["p0"]?.secondsToLock == 0)
    }

    @Test func roundLogsAreKept() {
        var e = engine(.ensemble)
        e.showBoard([QuizTheme(id: "a", name: "Années 80", kind: "decade", symbol: "s", count: 2)], now: now)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b x"])
        let logs = e.pendingLogs
        #expect(logs.count == 1)
        #expect(logs[0].verdicts == [true, true, false])
        #expect(logs[0].theme == "Années 80")
        _ = e.next(now: now)
        #expect(e.allLogs.count == 1)
    }

    @Test func playersGetDistinctColoursNeverPinkOrBlue() {
        var p = players(3)
        p[1].colorHex = p[0].colorHex
        p[2].colorHex = "#007AFF"
        let e = QuizEngine(setup: QuizSetup(format: .ensemble, players: p), settings: QuizSettings())
        #expect(Set(e.state.players.map(\.colorHex)).count == 3)
        #expect(e.state.players.allSatisfy { QuizPlayer.palette.contains($0.colorHex) })
    }
}

// MARK: Protocol

@Suite struct QuizProtocolTests {
    func roundTrip(_ m: ClientMessage) throws -> ClientMessage {
        try SingProtocol.decoder().decode(ClientMessage.self, from: SingProtocol.encoder().encode(m))
    }

    @Test func everyPadMessageRoundTrips() throws {
        let setup = QuizSetup(format: .match, players: players(2), levels: [10, 20], jokers: QuizJokerCounts(deuxMots: 2), strictness: .lenient, answerSeconds: 30, finale: false, partyRounds: 5, seed: 3)
        let messages: [ClientMessage] = [
            .setMode(.quiz), .quizStart(setup), .quizResume, .quizChooseTheme(themeID: "decade-1980"),
            .quizGuess(.init(words: ["un", "deux"], playerID: "p0")), .quizEditWord(.init(index: 1, text: "trois")),
            .quizResing(playerID: nil), .quizLock(playerID: "p1"), .quizJoker(.init(kind: .initiales)), .quizFinale(play: true),
            .quizOverride(.init(playerID: "p0", index: 2, correct: true)), .quizControl(.replay), .quizClaim(playerID: "p1"),
        ]
        for m in messages {
            let back = try roundTrip(m)
            #expect(String(describing: back) == String(describing: m))
        }
        let raw = #"{"type":"quizLock","data":{}}"#
        guard case .quizLock(nil) = try SingProtocol.decoder().decode(ClientMessage.self, from: Data(raw.utf8)) else { Issue.record("lock"); return }
    }

    @Test func transcriptRoundTrips() throws {
        let m = ServerMessage.quizTranscript(QuizTranscript(playerID: "p0", words: ["je", "t'aime"], final: false))
        guard case .quizTranscript(let t) = try SingProtocol.decoder().decode(ServerMessage.self, from: SingProtocol.encoder().encode(m)) else { Issue.record("type"); return }
        #expect(t.words == ["je", "t'aime"])
    }

    @Test func liveStateCarriesTheQuiz() throws {
        let t = Date(timeIntervalSince1970: 1_000_000)
        var e = QuizEngine(setup: QuizSetup(format: .match, players: players(2), seed: 2), settings: QuizSettings(), now: t)
        e.showBoard([QuizTheme(id: "a", name: "A", kind: "k", symbol: "s", count: 2)], now: t)
        var s = LiveState()
        s.mode = .quiz
        s.quiz = e.state
        s.quizResumable = true
        let back = try SingProtocol.decoder().decode(LiveState.self, from: SingProtocol.encoder().encode(s))
        #expect(back.mode == .quiz)
        #expect(back.quiz == e.state)
        #expect(back.quizResumable == true)
    }

    @Test func oldStateWithoutModeDecodes() throws {
        var json = try JSONSerialization.jsonObject(with: SingProtocol.encoder().encode(LiveState())) as! [String: Any]
        json.removeValue(forKey: "mode")
        json.removeValue(forKey: "quiz")
        var settings = json["settings"] as! [String: Any]
        settings.removeValue(forKey: "quiz")
        var system = settings["system"] as! [String: Any]
        system.removeValue(forKey: "askModeAtLaunch")
        system.removeValue(forKey: "lastMode")
        settings["system"] = system
        json["settings"] = settings
        let back = try SingProtocol.decoder().decode(LiveState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(back.mode == nil)
        #expect(back.quiz == nil)
        #expect(back.settings.quiz == QuizSettings())
        #expect(back.settings.system.askModeAtLaunch)
        #expect(back.settings.system.lastMode == "karaoke")
    }

    @Test func quizSettingsRoundTripAndKeepDefaultsForMissingKeys() throws {
        var s = SingSettings()
        s.quiz.levels = [5, 15]
        s.quiz.strictness = .lenient
        s.quiz.jokers.reecoute = 3
        s.quiz.languages = ["fr"]
        s.quiz.revealPace = .quick
        s.system.askModeAtLaunch = false
        s.system.lastMode = "quiz"
        let back = try SingProtocol.decoder().decode(SingSettings.self, from: SingProtocol.encoder().encode(s))
        #expect(back == s)
        let partial = try SingProtocol.decoder().decode(QuizSettings.self, from: Data(#"{"leadInSeconds":30,"jokers":{"deuxMots":0}}"#.utf8))
        #expect(partial.leadInSeconds == 30)
        #expect(partial.jokers == QuizJokerCounts(deuxMots: 0, initiales: 1, reecoute: 1))
        #expect(partial.levels == [10, 20, 30, 40, 50])
        #expect(partial.tapeStop)
    }
}

// MARK: Languages

@Suite struct QuizLanguageTests {
    func ok(_ expected: [String], _ answered: String, _ language: String, _ strictness: QuizStrictness = .fair) -> Bool {
        QuizJudge.allRight(QuizJudge.judge(expected: expected, answered: [answered], strictness: strictness, language: language))
    }

    @Test func detectsTheLyricsLanguageOverAWrongHint() {
        let fr = "Je t'attendrai à la porte du garage\nEt nous partirons ensemble sur la route du soleil\nQuand la nuit tombera sur la ville"
        #expect(QuizJudge.detectLanguage(fr, hint: "en") == "fr")
        #expect(QuizJudge.detectLanguage("君の名前を呼んでいる\n夜空に星が輝いて", hint: "en") == "ja")
        #expect(QuizJudge.detectLanguage("Bajo la luna llena cantamos juntos hasta que salga el sol", hint: nil) == "es")
        #expect(QuizJudge.detectLanguage("Ich gehe heute Nacht durch die leeren Straßen der Stadt", hint: "fr") == "de")
        // Too little text to tell: the stored language decides.
        #expect(QuizJudge.detectLanguage("oh", hint: "it") == "it")
    }

    @Test func french() {
        #expect(ok(["je", "t'aime", "encore"], "je t'aime encore", "fr"))
        #expect(ok(["où", "es-tu"], "ou es tu", "fr"))
        #expect(!ok(["je", "t'aime", "encore"], "je t'aime toujours", "fr"))
    }

    @Test func english() {
        #expect(ok(["don't", "stop", "believing"], "dont stop believing", "en"))
        #expect(!ok(["hold", "the", "line"], "hold the door", "en"))
    }

    @Test func spanish() {
        #expect(ok(["mi", "corazón", "late"], "mi corazon late", "es"))
        #expect(ok(["¿dónde", "estás?"], "donde estas", "es"))
        #expect(!ok(["mi", "corazón"], "mi canción", "es"))
    }

    @Test func german() {
        #expect(ok(["über", "Nacht"], "über nacht", "de"))
        #expect(ok(["über", "die", "Straße"], "uber die strasse", "de", .lenient))
        #expect(!ok(["ich", "liebe", "dich"], "ich hasse dich", "de"))
    }

    @Test func japaneseKanjiKanaAndRomaji() {
        // The recognizer may write kanji, kana or romaji: all meet through the Latin reading.
        #expect(ok(["東京"], "東京", "ja"))
        #expect(ok(["東京"], "とうきょう", "ja"))
        #expect(ok(["東京"], "tokyo", "ja"))
        #expect(ok(["さくら"], "サクラ", "ja"))
        #expect(!ok(["東京"], "大阪", "ja"))
        // Words without spaces are cut by the tokenizer, so a phrase fills several slots.
        let words = QuizJudge.tokens("君の名前", language: "ja")
        #expect(words.count >= 2)
        #expect(words.joined() == "君の名前")
        #expect(QuizJudge.allRight(QuizJudge.judge(expected: words, answered: ["君の名前"], strictness: .fair, language: "ja")))
    }

    @Test func spacelessLinesAreCutIntoTimedWords() {
        let segs = [LyricSegment(text: "君の", start: 10, end: 10.6, endsWord: false), LyricSegment(text: "名前", start: 10.6, end: 11.4)]
        let line = LyricLine(id: 0, start: 10, end: 11.4, segments: segs)
        let w = QuizPlanner.timedWords(of: line)
        #expect(w.count >= 2)
        #expect(w.map(\.text).joined() == "君の名前")
        #expect(w.last?.end == 11.4)
        // Latin lyrics keep their written words.
        #expect(QuizPlanner.words(of: quizLyrics(["on chante encore"]).lines[0]) == ["on", "chante", "encore"])
    }
}
