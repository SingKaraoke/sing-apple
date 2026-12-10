import Foundation

/// One player's answer to one blank, kept for the stats.
public struct QuizRoundLog: Codable, Sendable, Hashable {
    public var playerID: String
    public var songID: SongID?
    public var level: Int?
    public var theme: String?
    public var expected: [String]
    public var answered: [String]
    public var verdicts: [Bool]
    public var jokers: [QuizJokerKind]
    public var secondsToLock: Double?
    public var right: Bool
    public var points: Int
}

/// What a joker does beyond the state: the replay needs the music.
public enum QuizJokerEffect: Sendable, Equatable {
    case filled([Int])
    case initials
    case replay
}

/// Where the game goes after a round's music has played out.
public enum QuizNext: Sendable, Equatable {
    /// Back to the board for the next level.
    case board
    /// A new song straight away (party, practice, the final song, sudden death).
    case newSong
    /// The next blank of the same song (duel).
    case nextBlank
    case finaleOffer
    case gameOver
}

/// The quiz rules as a state machine: phases, answers, jokers, scoring, duels, finale, referee.
/// The Mac drives it in time (music, sounds, recognition); everything here is plain data and unit tested.
public struct QuizEngine: Codable, Sendable {
    public private(set) var state: QuizState
    public private(set) var settings: QuizSettings
    public var rng: SeededRandom
    /// The missing words. Never in `state` before the reveal.
    public private(set) var expected: [String] = []
    public private(set) var language: String?
    public private(set) var usedSongIDs: [SongID] = []
    public private(set) var pendingLogs: [QuizRoundLog] = []
    public private(set) var allLogs: [QuizRoundLog] = []
    var stoppedAt: Date?
    var awarded: [String: Int] = [:]
    var roundJokers: [String: [QuizJokerKind]] = [:]
    var duelPair: [String: Bool] = [:]
    var resumePhase: QuizPhase?
    public private(set) var startedAt: Date

    public init(setup: QuizSetup, settings base: QuizSettings, champion: QuizChampion? = nil, now: Date = .now) {
        var s = base
        if let l = setup.levels, !l.isEmpty { s.levels = l }
        if let j = setup.jokers { s.jokers = j }
        if let v = setup.strictness { s.strictness = v }
        if let v = setup.answerSeconds { s.answerSeconds = v }
        if let v = setup.finale { s.finale = v }
        if let v = setup.partyRounds { s.partyRounds = max(1, v) }
        settings = s
        rng = SeededRandom(seed: setup.seed ?? UInt64.random(in: 1...UInt64.max))
        startedAt = now
        var players = setup.players
        var used = Set<String>()
        for i in players.indices {
            var color = players[i].colorHex.uppercased()
            if used.contains(color) || !QuizPlayer.palette.contains(color) || Self.isPinkOrBlue(color) {
                color = QuizPlayer.palette.first { !used.contains($0) } ?? QuizPlayer.palette[i % QuizPlayer.palette.count]
            }
            players[i].colorHex = color
            used.insert(color)
        }
        let levels: [Int]
        switch setup.format {
        case .parcours: levels = s.levels
        case .ensemble: levels = Self.partyLevels(s.levels, rounds: s.partyRounds)
        case .duel, .entrainement: levels = []
        }
        state = QuizState(phase: .intro, phaseStartedAt: now, format: setup.format, players: players, levels: levels)
        state.champion = champion
        state.currentPlayerIDs = setup.format == .ensemble ? players.map(\.id) : Array(players.prefix(1).map(\.id))
        for p in players { state.jokersLeft[p.id] = setup.format == .entrainement ? .unlimited : s.jokers }
        if setup.format == .duel { state.duelWords = 3 }
    }

    /// Party rounds climb the level values evenly.
    static func partyLevels(_ levels: [Int], rounds: Int) -> [Int] {
        let l = levels.isEmpty ? [10, 20, 30, 40, 50] : levels
        let n = max(1, rounds)
        return (0..<n).map { i in l[min(l.count - 1, i * l.count / n)] }
    }

    static func isPinkOrBlue(_ hex: String) -> Bool {
        let h = hex.uppercased()
        return ["#FF2D55", "#FF69B4", "#0A84FF", "#007AFF", "#5AC8FA", "#64D2FF"].contains(h)
    }

    // MARK: Flow

    public var format: QuizFormat { state.format }

    /// The level played now: the ladder value, the party round value, or nil for the finale and practice.
    public var roundLevel: Int? {
        if state.inFinale { return nil }
        switch state.format {
        case .parcours: return state.levels.indices.contains(state.levelIndex) ? state.levels[state.levelIndex] : nil
        case .ensemble: return state.levels.indices.contains(state.round) ? state.levels[state.round] : state.levels.last
        case .duel, .entrainement: return nil
        }
    }

    /// Words per blank for the round about to be planned.
    public var wordRange: ClosedRange<Int> {
        if state.inFinale { return settings.wordRange(level: nil) }
        switch state.format {
        case .duel: let n = state.duelWords ?? 3; return n...n
        case .entrainement: return settings.wordRange(level: settings.levels.dropFirst().first ?? 20)
        default: return settings.wordRange(level: roundLevel ?? settings.levels.first ?? 10)
        }
    }

    public var needsBoard: Bool { state.format == .parcours && !state.inFinale }

    public mutating func setPhase(_ p: QuizPhase, now: Date = .now) {
        state.phase = p
        state.phaseStartedAt = now
        if p != .answering && p != .stopped { state.timerEndsAt = nil }
    }

    public mutating func setClock(_ c: QuizClock?) { state.clock = c }

    public mutating func setRecognition(_ r: QuizRecognition?) { state.recognition = r }

    public mutating func setListening(_ playerID: String, _ on: Bool) { state.listening[playerID] = on }

    public mutating func showBoard(_ themes: [QuizTheme], now: Date = .now) {
        state.themes = themes
        state.chosenThemeID = nil
        state.song = nil
        state.blank = nil
        state.lines = nil
        clearRound()
        setPhase(.board, now: now)
    }

    @discardableResult
    public mutating func chooseTheme(_ id: String) -> Bool {
        guard state.phase == .board, state.themes.contains(where: { $0.id == id }) else { return false }
        state.chosenThemeID = id
        if state.ladder.indices.contains(state.levelIndex) { state.ladder[state.levelIndex].theme = state.themes.first { $0.id == id }?.name }
        return true
    }

    public mutating func revealSong(_ song: QuizSong, now: Date = .now) {
        state.song = song
        if !usedSongIDs.contains(song.id) { usedSongIDs.append(song.id) }
        setPhase(.songReveal, now: now)
    }

    /// Arms the round: the secret words, their shape for the screens, and the lyrics heard before them.
    public mutating func beginRound(blank: QuizBlankPlan, lyrics: Lyrics, language: String?, now: Date = .now) {
        clearRound()
        expected = blank.words
        self.language = language
        state.blank = QuizBlank(wordCount: blank.words.count, letterCounts: blank.words.map(QuizBlank.letters), masks: blank.words.map(QuizBlank.mask), startMs: Int(blank.startTime * 1000))
        let shown = lyrics.lines.filter { $0.end > blank.playFrom - 0.5 && $0.id < lyrics.lines[blank.firstLine].id }
        state.lines = shown
        state.blankLineIndex = shown.count
        for id in state.currentPlayerIDs { state.guesses[id] = QuizGuess(words: Array(repeating: "", count: blank.words.count)) }
        setPhase(.playing, now: now)
    }

    /// After the reveal, the blank's lines join the lyrics for the play-out.
    public mutating func showFullLyrics(_ lines: [LyricLine]) { state.lines = lines }

    mutating func clearRound() {
        state.guesses = [:]
        state.verdicts = nil
        state.expectedWords = nil
        state.revealedCount = 0
        state.roundPoints = nil
        state.listening = [:]
        state.timerEndsAt = nil
        state.event = nil
        awarded = [:]
        roundJokers = [:]
        stoppedAt = nil
    }

    /// The music has stopped on the blank.
    public mutating func stop(now: Date = .now) {
        stoppedAt = now
        setPhase(.stopped, now: now)
        if settings.answerSeconds > 0 { state.timerEndsAt = now.addingTimeInterval(settings.answerSeconds) }
    }

    public mutating func startAnswering(now: Date = .now) {
        guard state.phase == .stopped else { return }
        state.phase = .answering
        state.phaseStartedAt = now
    }

    var answering: Bool { state.phase == .stopped || state.phase == .answering }

    func hinted(_ playerID: String) -> [Int: String] {
        guard let b = state.blank else { return [:] }
        return Dictionary(b.hints.filter { $0.kind == "word" }.map { ($0.index, $0.text) }, uniquingKeysWith: { a, _ in a })
    }

    /// The recognizer's words since listening began, filled in order into the free slots.
    public mutating func transcript(_ playerID: String, words: [String]) {
        guard answering, var g = state.guesses[playerID], !g.locked, let b = state.blank else { return }
        let hints = hinted(playerID)
        var queue = words.map(Self.display).filter { !$0.isEmpty }[...]
        var out = Array(repeating: "", count: b.wordCount)
        for i in 0..<b.wordCount {
            if let h = hints[i] { out[i] = h; continue }
            out[i] = queue.popFirst() ?? ""
        }
        let heard = { (w: [String]) in w.indices.contains { hints[$0] == nil && !w[$0].isEmpty } }
        // The recognizer can close a phrase with an empty result: keep what was already heard.
        if !heard(out), heard(g.words) { return }
        g.words = out
        state.guesses[playerID] = g
    }

    /// Typed or corrected words for every slot.
    public mutating func guess(_ playerID: String, words: [String]) {
        guard answering, var g = state.guesses[playerID], !g.locked, let b = state.blank else { return }
        let hints = hinted(playerID)
        g.words = (0..<b.wordCount).map { i in hints[i] ?? (i < words.count ? Self.display(words[i]) : "") }
        state.guesses[playerID] = g
    }

    public mutating func editWord(_ playerID: String, index: Int, text: String) {
        guard answering, var g = state.guesses[playerID], !g.locked, g.words.indices.contains(index), hinted(playerID)[index] == nil else { return }
        g.words[index] = Self.display(text)
        state.guesses[playerID] = g
    }

    /// Clears the guess to listen again.
    @discardableResult
    public mutating func resing(_ playerID: String) -> Bool {
        guard answering, state.guesses[playerID]?.locked == false else { return false }
        guess(playerID, words: [])
        return true
    }

    /// Returns true once every player of the round has locked.
    @discardableResult
    public mutating func lock(_ playerID: String, now: Date = .now) -> Bool {
        guard answering, var g = state.guesses[playerID], !g.locked else { return allLocked }
        g.locked = true
        g.lockedAt = now
        g.secondsToLock = stoppedAt.map { now.timeIntervalSince($0) }
        state.guesses[playerID] = g
        state.listening[playerID] = false
        if allLocked { setPhase(.locked, now: now) }
        return allLocked
    }

    /// Time is up or the host locks: every guess is frozen as it is.
    public mutating func lockAll(now: Date = .now) {
        for id in state.currentPlayerIDs where state.guesses[id]?.locked == false { lock(id, now: now) }
        if state.phase != .locked { setPhase(.locked, now: now) }
    }

    public var allLocked: Bool { state.currentPlayerIDs.allSatisfy { state.guesses[$0]?.locked ?? true } }

    static func display(_ w: String) -> String {
        w.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'’-")))).lowercased()
    }

    // MARK: Jokers

    public mutating func useJoker(_ playerID: String, _ kind: QuizJokerKind, now: Date = .now) -> QuizJokerEffect? {
        guard answering, let left = state.jokersLeft[playerID], left[kind] > 0, state.guesses[playerID]?.locked == false, var b = state.blank else { return nil }
        if state.format != .entrainement { state.jokersLeft[playerID]?[kind] = left[kind] - 1 }
        roundJokers[playerID, default: []].append(kind)
        let name = state.player(playerID)?.name ?? ""
        switch kind {
        case .deuxMots:
            let taken = Set(b.hints.filter { $0.kind == "word" }.map(\.index))
            var free = (0..<b.wordCount).filter { !taken.contains($0) }
            free.shuffle(using: &rng)
            let picks = Array(free.prefix(min(2, max(0, free.count - 1)))).sorted()
            guard !picks.isEmpty else { return nil }
            b.hints.removeAll { picks.contains($0.index) }
            b.hints += picks.map { QuizHint(index: $0, text: Self.display(expected[$0]), kind: "word") }
            state.blank = b
            if var g = state.guesses[playerID] {
                // The given words take their slots; what was heard moves to the free ones.
                let heard = g.words.enumerated().filter { !picks.contains($0.offset) && !taken.contains($0.offset) }.map(\.element).filter { !$0.isEmpty }
                g.words = Array(repeating: "", count: b.wordCount)
                state.guesses[playerID] = g
                transcript(playerID, words: heard)
            }
            state.event = QuizEvent(kind: "deuxMots", playerID: playerID, text: "\(name) : deux mots offerts", at: now)
            return .filled(picks)
        case .initiales:
            let words = Set(b.hints.filter { $0.kind == "word" }.map(\.index))
            for i in 0..<b.wordCount where !words.contains(i) && !b.hints.contains(where: { $0.index == i && $0.kind == "initial" }) {
                if let first = expected[i].first(where: { $0.isLetter || $0.isNumber }) { b.hints.append(QuizHint(index: i, text: String(first).lowercased(), kind: "initial")) }
            }
            state.blank = b
            state.event = QuizEvent(kind: "initiales", playerID: playerID, text: "\(name) : les initiales", at: now)
            return .initials
        case .reecoute:
            state.event = QuizEvent(kind: "reecoute", playerID: playerID, text: "\(name) réécoute", at: now)
            return .replay
        }
    }

    // MARK: Reveal and scoring

    public mutating func beginSuspense(now: Date = .now) {
        if !allLocked { lockAll(now: now) }
        setPhase(.suspense, now: now)
    }

    public mutating func reveal(now: Date = .now) {
        var verdicts: [String: [Bool]] = [:]
        for id in state.currentPlayerIDs {
            let words = state.guesses[id]?.words ?? []
            var v = QuizJudge.judge(expected: expected, answered: words, strictness: settings.strictness, language: language)
            for (i, _) in hinted(id) where v.indices.contains(i) { v[i] = true }
            verdicts[id] = v
        }
        state.verdicts = verdicts
        state.expectedWords = expected
        state.revealedCount = settings.revealPace == .quick ? expected.count : 0
        setPhase(.reveal, now: now)
    }

    public mutating func revealNextWord() {
        state.revealedCount = min(expected.count, state.revealedCount + 1)
    }

    public var revealDone: Bool { state.revealedCount >= expected.count }

    /// Whether this player got every word.
    public func isRight(_ playerID: String) -> Bool { QuizJudge.allRight(state.verdicts?[playerID] ?? []) }

    public mutating func outcome(now: Date = .now) {
        state.revealedCount = expected.count
        score()
        setPhase(.outcome, now: now)
    }

    /// Points for the round from the verdicts; safe to call again after a referee call.
    mutating func score() {
        for (id, pts) in awarded { state.scores[id, default: 0] -= pts }
        if let base = finaleBase { state.scores[base.id] = base.score }
        awarded = [:]
        finaleBase = nil
        var points: [String: Int] = [:]
        let level = roundLevel ?? 0
        switch state.format {
        case .parcours:
            guard let id = state.currentPlayerIDs.first else { break }
            let right = isRight(id)
            if state.inFinale {
                let before = state.scores[id] ?? 0
                finaleBase = (id, before)
                state.scores[id] = right ? before * 2 : before / 2
                state.title = right ? "Légende" : nil
                points[id] = (state.scores[id] ?? 0) - before
            } else {
                points[id] = partial(id, level)
                if state.ladder.indices.contains(state.levelIndex) { state.ladder[state.levelIndex].right = right }
            }
        case .ensemble:
            let right = state.currentPlayerIDs.filter(isRight)
            for id in state.currentPlayerIDs { points[id] = partial(id, level) }
            let first = right.min { (state.guesses[$0]?.lockedAt ?? .distantFuture) < (state.guesses[$1]?.lockedAt ?? .distantFuture) }
            if let first { points[first, default: 0] += 5 }
        case .duel:
            for id in state.currentPlayerIDs {
                let right = isRight(id)
                points[id] = right ? 1 : 0
                duelPair[id] = right
            }
        case .entrainement:
            break
        }
        if !state.inFinale || state.format != .parcours {
            for (id, p) in points { state.scores[id, default: 0] += p }
            awarded = points
        }
        state.roundPoints = points
        state.winnerIDs = nil
        pendingLogs = state.currentPlayerIDs.map { id in
            QuizRoundLog(playerID: id, songID: state.song?.id, level: roundLevel, theme: state.themes.first { $0.id == state.chosenThemeID }?.name,
                         expected: expected, answered: state.guesses[id]?.words ?? [], verdicts: state.verdicts?[id] ?? [],
                         jokers: roundJokers[id] ?? [], secondsToLock: state.guesses[id]?.secondsToLock, right: isRight(id), points: points[id] ?? 0)
        }
    }

    var finaleBase: (id: String, score: Int)? {
        get { finaleBaseStore.map { ($0.id, $0.score) } }
        set { finaleBaseStore = newValue.map { FinaleBase(id: $0.id, score: $0.score) } }
    }
    struct FinaleBase: Codable, Sendable { var id: String; var score: Int }
    var finaleBaseStore: FinaleBase?

    func partial(_ id: String, _ level: Int) -> Int {
        let v = state.verdicts?[id] ?? []
        if QuizJudge.allRight(v) { return level }
        guard settings.partialPoints, !v.isEmpty else { return 0 }
        return Int((Double(level) * Double(v.filter { $0 }.count) / Double(v.count)).rounded())
    }

    /// The host flips one word's verdict (the recognizer misheard); points follow.
    @discardableResult
    public mutating func override(_ playerID: String, index: Int, correct: Bool, now: Date = .now) -> Bool {
        guard [.reveal, .outcome, .playOut].contains(state.phase), var v = state.verdicts?[playerID], v.indices.contains(index) else { return false }
        v[index] = correct
        state.verdicts?[playerID] = v
        let name = state.player(playerID)?.name ?? ""
        state.event = QuizEvent(kind: "referee", playerID: playerID, text: "Arbitre : mot \(index + 1) de \(name) \(correct ? "accepté" : "refusé")", at: now)
        if state.phase != .reveal { score() }
        return true
    }

    public mutating func playOut(now: Date = .now) { setPhase(.playOut, now: now) }

    /// Closes the round and says what comes next. The round's logs move to `pendingLogs` for saving.
    public mutating func next(now: Date = .now) -> QuizNext {
        allLogs += pendingLogs
        state.round += 1
        switch state.format {
        case .parcours:
            if state.inFinale { finish(now: now); return .gameOver }
            state.levelIndex += 1
            if state.levelIndex < state.levels.count { return .board }
            // Doubling nothing is no choice: a run that banked no points just ends.
            if settings.finale, !state.finaleOffered, state.scores.values.contains(where: { $0 > 0 }) {
                state.finaleOffered = true
                setPhase(.finaleOffer, now: now)
                return .finaleOffer
            }
            finish(now: now)
            return .gameOver
        case .ensemble:
            if state.round >= state.levels.count { finish(now: now); return .gameOver }
            return .newSong
        case .entrainement:
            return .newSong
        case .duel:
            let ids = state.players.map(\.id)
            guard ids.count >= 2 else { finish(now: now); return .gameOver }
            let current = state.currentPlayerIDs.first ?? ids[0]
            let idx = ids.firstIndex(of: current) ?? 0
            if idx + 1 < ids.count {
                state.currentPlayerIDs = [ids[idx + 1]]
                setPhase(.duelNext, now: now)
                return .nextBlank
            }
            let rights = ids.filter { duelPair[$0] == true }
            duelPair = [:]
            if rights.count == 1 {
                finish(now: now, duelWinner: rights[0])
                return .gameOver
            }
            state.duelWords = (state.duelWords ?? 3) + 1
            state.currentPlayerIDs = [ids[0]]
            setPhase(.duelNext, now: now)
            return .nextBlank
        }
    }

    /// The flow logs consumed by the caller once saved.
    public mutating func takeLogs() -> [QuizRoundLog] {
        defer { pendingLogs = [] }
        return pendingLogs
    }

    /// Duel: the song has no more blanks; the next pair is played on a new song.
    public mutating func suddenDeath(now: Date = .now) {
        state.event = QuizEvent(kind: "suddenDeath", text: "Mort subite : nouvelle chanson", at: now)
    }

    public mutating func finaleChoice(play: Bool, now: Date = .now) -> QuizNext {
        guard state.phase == .finaleOffer else { return .gameOver }
        if play {
            state.inFinale = true
            return .newSong
        }
        finish(now: now)
        return .gameOver
    }

    mutating func finish(now: Date, duelWinner: String? = nil) {
        switch state.format {
        case .duel:
            if let w = duelWinner, let p = state.player(w) {
                state.winnerIDs = [w]
                let same = state.champion.map { $0.playerID == p.id || (!p.singerIDs.isEmpty && Set($0.singerIDs) == Set(p.singerIDs)) } ?? false
                let streak = same ? (state.champion?.streak ?? 0) + 1 : 1
                state.champion = QuizChampion(playerID: p.id, name: p.name, colorHex: p.colorHex, singerIDs: p.singerIDs, streak: streak,
                                              bestStreak: max(streak, same ? state.champion?.bestStreak ?? 0 : 0))
                state.title = "Tenant du titre"
            }
        case .parcours:
            state.winnerIDs = state.currentPlayerIDs
            if let c = state.champion, settings.championChallenge, let p = state.players.first,
               c.playerID != p.id, p.singerIDs.isEmpty || Set(c.singerIDs) != Set(p.singerIDs) {
                state.challengeAvailable = true
            }
        case .ensemble, .entrainement:
            let best = state.scores.values.max() ?? 0
            state.winnerIDs = state.format == .ensemble && best > 0 ? state.players.map(\.id).filter { state.scores[$0] == best } : nil
        }
        setPhase(.gameOver, now: now)
    }

    /// Prepares the board's level after `next()` returned `.board`, or a party round.
    public mutating func prepareNextRound() {
        if state.format == .ensemble { state.currentPlayerIDs = state.players.map(\.id) }
    }

    /// A song that had no usable blank is not offered again.
    public mutating func markUsed(_ id: SongID) { if !usedSongIDs.contains(id) { usedSongIDs.append(id) } }

    /// A tablet takes a player that had none.
    @discardableResult
    public mutating func claim(_ playerID: String, padID: String) -> Bool {
        guard let i = state.players.firstIndex(where: { $0.id == playerID }), state.players[i].padID == nil || state.players[i].padID == padID else { return false }
        state.players[i].padID = padID
        return true
    }

    // MARK: Host controls

    public mutating func pause(_ on: Bool) { state.paused = on }

    /// Undoes the round's points and clears the answers so the same blank can be played again.
    public mutating func replayRound(now: Date = .now) {
        for (id, pts) in awarded { state.scores[id, default: 0] -= pts }
        if let base = finaleBase { state.scores[base.id] = base.score }
        finaleBase = nil
        if state.format == .parcours, !state.inFinale, state.ladder.indices.contains(state.levelIndex) { state.ladder[state.levelIndex].right = nil }
        clearRound()
        state.blank?.hints = []
        pendingLogs = []
        for id in state.currentPlayerIDs { state.guesses[id] = QuizGuess(words: Array(repeating: "", count: expected.count)) }
        setPhase(.songReveal, now: now)
    }

    /// Drops the round without points, as if it never counted.
    public mutating func skipRound(now: Date = .now) -> QuizNext {
        for (id, pts) in awarded { state.scores[id, default: 0] -= pts }
        if let base = finaleBase { state.scores[base.id] = base.score }
        finaleBase = nil
        pendingLogs = []
        clearRound()
        if state.format == .duel {
            // A skipped duel blank is played again by the same player on the next one.
            setPhase(.duelNext, now: now)
            return .nextBlank
        }
        return next(now: now)
    }

    public mutating func end(now: Date = .now) {
        allLogs += pendingLogs
        pendingLogs = []
        finish(now: now)
    }

    /// A round whose result is already on screen counts: it is closed before leaving, so its points stay.
    /// Returns the round's logs to save and what comes next, or nil when no result was shown yet.
    public mutating func closeShownRound(now: Date = .now) -> (logs: [QuizRoundLog], next: QuizNext)? {
        guard [.outcome, .playOut].contains(state.phase) else { return nil }
        let logs = pendingLogs
        let n = next(now: now)
        awarded = [:]
        finaleBase = nil
        pendingLogs = []
        return (logs, n)
    }

    /// Leaving the quiz keeps the game; it starts again from the board (or a new song) when resumed.
    public mutating func suspend(now: Date = .now) {
        guard !state.suspended, state.phase != .gameOver else { return }
        for (id, pts) in awarded { state.scores[id, default: 0] -= pts }
        if let base = finaleBase { state.scores[base.id] = base.score }
        finaleBase = nil
        awarded = [:]
        pendingLogs = []
        resumePhase = state.phase
        state.suspended = true
        setPhase(.suspended, now: now)
    }

    /// Returns where to pick up: the board for a run, a new song otherwise.
    public mutating func resume(now: Date = .now) -> QuizNext {
        state.suspended = false
        state.paused = false
        clearRound()
        if resumePhase == .finaleOffer { setPhase(.finaleOffer, now: now); return .finaleOffer }
        resumePhase = nil
        return needsBoard ? .board : (state.format == .duel ? .nextBlank : .newSong)
    }
}
