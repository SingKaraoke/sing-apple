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
        var e = engine(.parcours)
        e.showBoard([QuizTheme(id: "a", name: "A", kind: "decade", symbol: "calendar", count: 2)], now: now)
        e.chooseTheme("a")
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
        var e = engine(.parcours)
        #expect(e.state.phase == .intro)
        e.showBoard([QuizTheme(id: "a", name: "A", kind: "k", symbol: "s", count: 2)], now: now)
        #expect(e.state.phase == .board)
        let r1 = e.chooseTheme("nope")
        #expect(!r1)
        let r2 = e.chooseTheme("a")
        #expect(r2)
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
        var e = engine(.parcours)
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

    @Test func parcoursScoresTheLevelOnlyWhenAllWordsAreRight() {
        var e = engine(.parcours)
        e.showBoard([QuizTheme(id: "a", name: "A", kind: "k", symbol: "s", count: 2)], now: now)
        round(&e, ["je", "t'aime", "encore"], answers: ["p0": "je t'aime encore"])
        #expect(e.state.scores["p0"] == 10)
        #expect(e.state.ladder[0].right == true)
        let r4 = e.next(now: now)
        #expect(r4 == .board)
        e.showBoard([QuizTheme(id: "b", name: "B", kind: "k", symbol: "s", count: 2)], now: now)
        round(&e, ["un", "deux", "trois", "quatre"], answers: ["p0": "un deux trois cinq"])
        #expect(e.state.scores["p0"] == 10)
        #expect(e.state.ladder[1].right == false)
    }

    @Test func leavingAfterTheResultKeepsThePoints() {
        var e = engine(.parcours)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        #expect(e.state.scores["p0"] == 10)
        let closed = e.closeShownRound(now: now)
        #expect(closed?.next == .board)
        e.suspend(now: now)
        #expect(e.state.scores["p0"] == 10)
        let r = e.resume(now: now)
        #expect(r == .board)
        #expect(e.state.levelIndex == 1)
        #expect(e.state.ladder[0].right == true)
    }

    @Test func leavingBeforeTheResultReplaysTheRound() {
        var e = engine(.parcours)
        e.beginRound(blank: plan(["a", "b"]), lyrics: quizLyrics(["x"]), language: "fr", now: now)
        e.stop(now: now)
        #expect(e.closeShownRound(now: now) == nil)
        e.suspend(now: now)
        _ = e.resume(now: now)
        #expect(e.state.levelIndex == 0)
        #expect(e.state.scores["p0", default: 0] == 0)
    }

    @Test func partialPointsWhenEnabled() {
        var e = engine(.parcours) { $0.partialPoints = true }
        round(&e, ["un", "deux", "trois", "quatre"], answers: ["p0": "un deux trois cinq"])
        #expect(e.state.scores["p0"] == 8)
    }

    @Test func finaleDoublesOrHalves() {
        func play(_ right: Bool) -> QuizEngine {
            var e = engine(.parcours) { $0.levels = [10, 20] }
            round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
            _ = e.next(now: now)
            round(&e, ["a", "b", "c", "d"], answers: ["p0": "a b c d"])
            #expect(e.state.scores["p0"] == 30)
            let r5 = e.next(now: now)
            #expect(r5 == .finaleOffer)
            #expect(e.state.phase == .finaleOffer)
            let r6 = e.finaleChoice(play: true, now: now)
            #expect(r6 == .newSong)
            #expect(e.wordRange == 10...14)
            let words = (1...10).map { "mot\($0)" }
            round(&e, words, answers: ["p0": right ? words.joined(separator: " ") : "faux"])
            return e
        }
        let won = play(true)
        #expect(won.state.scores["p0"] == 60)
        #expect(won.state.title == "Légende")
        let lost = play(false)
        #expect(lost.state.scores["p0"] == 15)
        var e = lost
        let r7 = e.next(now: now)
        #expect(r7 == .gameOver)
    }

    @Test func noFinaleWithoutPoints() {
        var e = engine(.parcours) { $0.levels = [10] }
        round(&e, ["a", "b", "c"], answers: ["p0": "faux"])
        #expect(e.next(now: now) == .gameOver)
        #expect(e.state.title == nil)
    }

    @Test func bankingTheScoreEndsTheGame() {
        var e = engine(.parcours) { $0.levels = [10] }
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        let r8 = e.next(now: now)
        #expect(r8 == .finaleOffer)
        let r9 = e.finaleChoice(play: false, now: now)
        #expect(r9 == .gameOver)
        #expect(e.state.phase == .gameOver)
        #expect(e.state.scores["p0"] == 10)
    }

    @Test func noFinaleWhenOff() {
        var e = engine(.parcours) { $0.levels = [10]; $0.finale = false }
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        let r10 = e.next(now: now)
        #expect(r10 == .gameOver)
    }

    @Test func jokersFillWordsAndShowInitials() {
        var e = engine(.parcours)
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

    @Test func duelAlternatesGrowsAndCrownsTheOnlyRightPlayer() {
        var e = engine(.duel, 2)
        #expect(e.state.currentPlayerIDs == ["p0"])
        #expect(e.wordRange == 3...3)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        let r15 = e.next(now: now)
        #expect(r15 == .nextBlank)
        #expect(e.state.currentPlayerIDs == ["p1"])
        #expect(e.state.phase == .duelNext)
        round(&e, ["d", "e", "f"], answers: ["p1": "d e f"])
        let r16 = e.next(now: now)
        #expect(r16 == .nextBlank)
        #expect(e.state.duelWords == 4)
        #expect(e.state.currentPlayerIDs == ["p0"])
        round(&e, ["a", "b", "c", "d"], answers: ["p0": "a b c d"])
        _ = e.next(now: now)
        round(&e, ["a", "b", "c", "d"], answers: ["p1": "a b x d"])
        let r17 = e.next(now: now)
        #expect(r17 == .gameOver)
        #expect(e.state.winnerIDs == ["p0"])
        #expect(e.state.champion?.playerID == "p0")
        #expect(e.state.champion?.streak == 1)
        #expect(e.state.title == "Tenant du titre")
    }

    @Test func championStreakGrowsForTheSameSingers() {
        let holder = QuizChampion(playerID: "old", name: "Ana", singerIDs: [1], streak: 2, bestStreak: 2)
        var e = QuizEngine(setup: QuizSetup(format: .duel, players: players(2), seed: 1), settings: QuizSettings(), champion: holder, now: now)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        _ = e.next(now: now)
        round(&e, ["a", "b", "c"], answers: ["p1": "x"])
        let r18 = e.next(now: now)
        #expect(r18 == .gameOver)
        #expect(e.state.champion?.streak == 3)
        #expect(e.state.champion?.bestStreak == 3)
    }

    @Test func parcoursOffersAChallengeToTheHolder() {
        let holder = QuizChampion(playerID: "old", name: "Zoé", singerIDs: [9])
        var e = QuizEngine(setup: QuizSetup(format: .parcours, players: players(1), levels: [10], finale: false, seed: 1), settings: QuizSettings(), champion: holder, now: now)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        let r19 = e.next(now: now)
        #expect(r19 == .gameOver)
        #expect(e.state.challengeAvailable == true)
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
        var e = engine(.parcours)
        round(&e, ["vert", "de", "rage"], answers: ["p0": "verre de race"])
        #expect(e.state.scores["p0"] == 0)
        let r22 = e.override("p0", index: 2, correct: true, now: now)
        #expect(r22)
        #expect(e.state.verdicts?["p0"] == [true, true, true])
        #expect(e.state.scores["p0"] == 10)
        #expect(e.state.ladder[0].right == true)
        let r23 = e.override("p0", index: 0, correct: false, now: now)
        #expect(r23)
        #expect(e.state.scores["p0"] == 0)
        #expect(e.state.event?.kind == "referee")
    }

    @Test func replayAndSkipUndoTheRound() {
        var e = engine(.parcours)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        #expect(e.state.scores["p0"] == 10)
        e.replayRound(now: now)
        #expect(e.state.scores["p0"] == 0)
        #expect(e.state.phase == .songReveal)
        #expect(e.state.ladder[0].right == nil)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        let r24 = e.skipRound(now: now)
        #expect(r24 == .board)
        #expect(e.state.scores["p0"] == 0)
        #expect(e.state.levelIndex == 1)
    }

    @Test func suspendAndResumeKeepTheGame() throws {
        var e = engine(.parcours)
        round(&e, ["a", "b", "c"], answers: ["p0": "a b c"])
        _ = e.next(now: now)
        e.showBoard([QuizTheme(id: "x", name: "X", kind: "k", symbol: "s", count: 2)], now: now)
        e.chooseTheme("x")
        e.revealSong(QuizSong(id: 9, title: "T", artist: "A"), now: now)
        e.suspend(now: now)
        #expect(e.state.phase == .suspended)
        #expect(e.state.suspended)
        // The suspended game survives a trip through JSON (it is saved in the database).
        let data = try JSONEncoder().encode(e)
        var back = try JSONDecoder().decode(QuizEngine.self, from: data)
        let r25 = back.resume(now: now)
        #expect(r25 == .board)
        #expect(!back.state.suspended)
        #expect(back.state.scores["p0"] == 10)
        #expect(back.state.levelIndex == 1)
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
        var e = engine(.parcours)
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
        let setup = QuizSetup(format: .duel, players: players(2), levels: [10, 20], jokers: QuizJokerCounts(deuxMots: 2), strictness: .lenient, answerSeconds: 30, finale: false, partyRounds: 5, seed: 3)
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
        var e = QuizEngine(setup: QuizSetup(format: .parcours, players: players(1), seed: 2), settings: QuizSettings(), now: t)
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
