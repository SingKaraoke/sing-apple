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
    /// Back to the board for the next pick.
    case board
    /// A new song straight away (party, practice, the shared song).
    case newSong
    /// The next blank of the same song (shared song lines, finale steps), from `state.segment` or the next step.
    case nextBlank
    /// Two songs to offer for the finale.
    case songChoice
    case finaleOffer
    case gameOver
}

/// The quiz rules as a state machine: phases, answers, jokers, scoring, the match, the finale, referee.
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
    var resumePhase: QuizPhase?
    /// Duel: who got the current pair of blanks right.
    var duelPair: [String: Bool] = [:]
    /// Parcours finale: the score before the double or halve, so a referee call can redo it.
    var finaleBaseScore: Int?
    /// Words the reveal shows: all of them, or up to the first wrong one (or the bell) on the shared song.
    public private(set) var revealLimit = 0
    /// Finale amount secured before the step being played, so a referee call can redo the step.
    var securedBefore: Int?
    /// Shared song: the singer's total when their turn began, so a resumed turn starting again from the top counts once.
    var turnStartScore: [String: Int]?
    /// The answer time left while the game is paused or the music is played again, and since when.
    var timerLeft: TimeInterval?
    var timerHeldAt: Date?
    var replaying: Bool?
    /// The songs behind each theme on the board, kept with the game so a resumed board still plays its own themes.
    public var themeSongs: [String: [SongID]]?
    /// Each player's cagnotte before a duel, so a new title holder shows their own.
    var duelBanks: [String: Int]?
    public private(set) var startedAt: Date

    /// Match, themes round: words missing for each theme value.
    public static let themeWords: [Int: ClosedRange<Int>] = [10: 2...2, 20: 3...3, 30: 4...5, 40: 6...7, 50: 8...9]
    public static let themeValues = [10, 20, 30, 40, 50]
    /// Finale: words per step and the total each step secures.
    public static let finaleSteps: [(words: ClosedRange<Int>, value: Int)] = [(2...3, 1000), (3...5, 2000), (6...8, 5000), (9...12, 10000), (13...18, 20000)]
    /// The blank that doubles the finale amount or loses it.
    public static let doubleWords: ClosedRange<Int> = 8...12
    /// Themes round: two songs each, holder first.
    public static let themeTurns = 4
    /// Songs a whole match plays without repeating one: four themes, then the shared song. The finale may reuse one.
    public static let matchSongs = themeTurns + 1
    /// Longest blank of a duel: past that no song has a line to give.
    public static let duelMaxWords = 10
    /// Duel: blanks the round about to be planned needs, one each so both players sing the same number of words in the same song.
    public var duelBlanks: Int { state.players.count > 1 && state.currentPlayerIDs.first == state.players[1].id ? 1 : 2 }

    public init(setup: QuizSetup, settings base: QuizSettings, champion: QuizChampion? = nil, banks: [String: Int] = [:], now: Date = .now) {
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
        var ids = Set<String>()
        for i in players.indices {
            // Scores are kept by id: two players can never share one.
            if !ids.insert(players[i].id).inserted { players[i].id = UUID().uuidString; ids.insert(players[i].id) }
            var color = players[i].colorHex.uppercased()
            if used.contains(color) || !QuizPlayer.palette.contains(color) || Self.isPinkOrBlue(color) {
                color = QuizPlayer.palette.first { !used.contains($0) } ?? QuizPlayer.palette[i % QuizPlayer.palette.count]
            }
            players[i].colorHex = color
            used.insert(color)
        }
        let levels: [Int]
        switch setup.format {
        case .match: levels = Self.themeValues
        case .parcours: levels = s.levels
        case .duel: levels = []
        case .ensemble: levels = Self.partyLevels(s.levels, rounds: s.partyRounds)
        case .entrainement: levels = []
        }
        state = QuizState(phase: .intro, phaseStartedAt: now, format: setup.format, players: players, levels: levels)
        state.champion = champion
        state.voiceVolume = s.originalVoice
        switch setup.format {
        case .match:
            // The holder is whoever holds the title; with no holder in the game, the first player defends.
            let holder = players.first { p in champion?.isSame(as: p) == true } ?? players.first
            state.holderID = holder?.id
            state.stage = .themes
            state.turn = 0
            state.currentPlayerIDs = holder.map { [$0.id] } ?? []
            state.banks = Dictionary(uniqueKeysWithValues: players.map { ($0.id, banks[QuizChampion.key($0)] ?? 0) })
            for p in players { state.jokersLeft[p.id] = QuizJokerCounts(deuxMots: 0, initiales: 0, reecoute: 0) }
        case .ensemble:
            state.currentPlayerIDs = players.map(\.id)
            for p in players { state.jokersLeft[p.id] = s.jokers }
        case .entrainement:
            state.currentPlayerIDs = Array(players.prefix(1).map(\.id))
            for p in players { state.jokersLeft[p.id] = .unlimited }
        case .parcours, .duel:
            state.currentPlayerIDs = Array(players.prefix(1).map(\.id))
            for p in players { state.jokersLeft[p.id] = s.jokers }
            if setup.format == .duel {
                state.duelWords = 3
                duelBanks = Dictionary(uniqueKeysWithValues: players.map { ($0.id, banks[QuizChampion.key($0)] ?? 0) })
            }
        }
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
    public var stage: QuizMatchStage? { state.stage }

    /// The points the round is worth: the theme, the party round value, or nil.
    public var roundLevel: Int? {
        switch state.format {
        case .match: return state.stage == .themes ? state.themes.first { $0.id == state.chosenThemeID }?.points : nil
        case .ensemble: return state.levels.indices.contains(state.round) ? state.levels[state.round] : state.levels.last
        case .parcours: return state.inFinale ? nil : (state.levels.indices.contains(state.levelIndex) ? state.levels[state.levelIndex] : nil)
        case .entrainement, .duel: return nil
        }
    }

    /// Words per blank for the round about to be planned.
    public var wordRange: ClosedRange<Int> {
        switch state.format {
        case .match:
            switch state.stage ?? .themes {
            case .themes: return Self.themeWords[roundLevel ?? 10] ?? 2...3
            case .common: return 1...12
            case .finale: return Self.stepWords(state.finaleStep ?? 0)
            }
        case .entrainement: return settings.wordRange(level: settings.levels.dropFirst().first ?? 20)
        case .duel: let n = state.duelWords ?? 3; return n...n
        case .parcours: return settings.wordRange(level: state.inFinale ? nil : (roundLevel ?? settings.levels.first ?? 10))
        case .ensemble: return settings.wordRange(level: roundLevel ?? settings.levels.first ?? 10)
        }
    }

    /// Words of a finale step; step 5 is the double or nothing.
    public static func stepWords(_ step: Int) -> ClosedRange<Int> {
        finaleSteps.indices.contains(step) ? finaleSteps[step].words : doubleWords
    }

    public var needsBoard: Bool { (state.format == .match && state.stage == .themes) || (state.format == .parcours && !state.inFinale) }

    public mutating func setPhase(_ p: QuizPhase, now: Date = .now) {
        state.phase = p
        state.phaseStartedAt = now
        if p != .answering && p != .stopped { state.timerEndsAt = nil }
    }

    public mutating func setClock(_ c: QuizClock?) { state.clock = c }

    public mutating func setRecognition(_ r: QuizRecognition?) { state.recognition = r }

    /// The players set how loud the original singers are before the blank.
    public mutating func setVoice(_ v: Double) { state.voiceVolume = min(1, max(0, v)) }

    /// The voice heard at song time `t`: the chosen level, faded out just before the blank so its words are never heard.
    public static func voiceLevel(_ level: Double, at t: TimeInterval, blankStart: TimeInterval, fade: TimeInterval = 0.45, margin: TimeInterval = 0.15) -> Double {
        let left = blankStart - margin - t
        return level * min(1, max(0, left / fade))
    }

    public mutating func setListening(_ playerID: String, _ on: Bool) { state.listening[playerID] = on }

    /// Match: the board keeps its remaining themes between picks; a new board takes the values in order.
    public mutating func showBoard(_ themes: [QuizTheme], now: Date = .now) {
        state.themes = themes
        state.chosenThemeID = nil
        state.song = nil
        state.songChoices = nil
        state.blank = nil
        state.lines = nil
        clearRound()
        setPhase(.board, now: now)
    }

    @discardableResult
    public mutating func chooseTheme(_ id: String) -> Bool {
        guard state.phase == .board, state.chosenThemeID == nil, state.themes.contains(where: { $0.id == id }) else { return false }
        state.chosenThemeID = id
        if state.format == .parcours, state.ladder.indices.contains(state.levelIndex) { state.ladder[state.levelIndex].theme = state.themes.first { $0.id == id }?.name }
        return true
    }

    /// Two songs, titles shown; the player keeps one and the other is not played.
    public mutating func offerSongs(_ songs: [QuizSong], now: Date = .now) {
        state.songChoices = songs
        setPhase(.songChoice, now: now)
    }

    @discardableResult
    public mutating func chooseSong(_ id: SongID) -> QuizSong? {
        guard state.phase == .songChoice, let s = state.songChoices?.first(where: { $0.id == id }) else { return nil }
        return s
    }

    public mutating func revealSong(_ song: QuizSong, now: Date = .now) {
        state.song = song
        state.songChoices = nil
        if !usedSongIDs.contains(song.id) { usedSongIDs.append(song.id) }
        if state.format == .match, state.stage == .themes, let id = state.currentPlayerIDs.first {
            state.jokersLeft[id] = QuizJokerCounts(deuxMots: 0, initiales: 0, reecoute: settings.replaysPerSong)
        }
        setPhase(.songReveal, now: now)
    }

    /// Arms the round: the secret words, their shape for the screens, and the lyrics heard before them.
    public mutating func beginRound(blank: QuizBlankPlan, lyrics: Lyrics, language: String?, now: Date = .now) {
        clearRound()
        expected = blank.words
        self.language = language
        state.blank = QuizBlank(wordCount: blank.words.count, letterCounts: blank.words.map(QuizBlank.letters), masks: blank.words.map(QuizBlank.mask), startMs: Int(blank.startTime * 1000))
        let shown = lyrics.lines.filter { $0.end > blank.playFrom - 0.5 && $0.id < lyrics.lines[blank.firstLine].id }
        // On the shared song the lyrics go away after the lead-in: only the slots are left.
        state.lines = state.stage == .common && (state.segment ?? 0) > 0 ? [] : shown
        state.blankLineIndex = state.lines?.count ?? 0
        if state.stage == .finale { securedBefore = state.finaleSecured ?? 0 }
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
        timerLeft = nil
        timerHeldAt = nil
        replaying = nil
        state.event = nil
        state.bellRang = nil
        awarded = [:]
        roundJokers = [:]
        stoppedAt = nil
        revealLimit = 0
    }

    /// The music has stopped on the blank.
    public mutating func stop(now: Date = .now) {
        stoppedAt = now
        timerHeldAt = nil
        timerLeft = nil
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
        return Dictionary(b.seen(by: playerID).hints.filter { $0.kind == "word" }.map { ($0.index, $0.text) }, uniquingKeysWith: { a, _ in a })
    }

    /// The recognizer's words since listening began, filled in order into the free slots.
    public mutating func transcript(_ playerID: String, words: [String]) {
        guard answering, var g = state.guesses[playerID], !g.locked, let b = state.blank else { return }
        let hints = hinted(playerID)
        var queue = words.flatMap { QuizJudge.tokens($0, language: language) }.map(Self.display).filter { !$0.isEmpty }[...]
        var out = Array(repeating: "", count: b.wordCount)
        for i in 0..<b.wordCount {
            if let h = hints[i] {
                out[i] = h
                // Singing the whole line includes the given word: it must not push the next ones along.
                let free = (i..<b.wordCount).filter { hints[$0] == nil }.count
                if let w = queue.first, queue.count > free || QuizJudge.judge(expected: [h], answered: [w], strictness: .lenient, language: language) == [true] { queue.removeFirst() }
                continue
            }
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
        // One word left to find is never given away: the joker stays in hand.
        if kind == .deuxMots, b.wordCount - hinted(playerID).count < 2 { return nil }
        if state.format != .entrainement { state.jokersLeft[playerID]?[kind] = left[kind] - 1 }
        roundJokers[playerID, default: []].append(kind)
        let name = state.player(playerID)?.name ?? ""
        // Everyone answers the same blank in the party game: a joker only helps the one who plays it.
        let owner = state.format == .ensemble ? playerID : nil
        switch kind {
        case .deuxMots:
            let taken = Set(hinted(playerID).keys)
            var free = (0..<b.wordCount).filter { !taken.contains($0) }
            free.shuffle(using: &rng)
            let picks = Array(free.prefix(min(2, max(0, free.count - 1)))).sorted()
            guard !picks.isEmpty else { return nil }
            b.hints.removeAll { picks.contains($0.index) && $0.playerID == owner }
            b.hints += picks.map { QuizHint(index: $0, text: Self.display(expected[$0]), kind: "word", playerID: owner) }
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
            let words = Set(hinted(playerID).keys)
            for i in 0..<b.wordCount where !words.contains(i) && !b.hints.contains(where: { $0.index == i && $0.kind == "initial" && $0.playerID == owner }) {
                if let first = expected[i].first(where: { $0.isLetter || $0.isNumber }) { b.hints.append(QuizHint(index: i, text: String(first).lowercased(), kind: "initial", playerID: owner)) }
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
        updateRevealLimit()
        state.revealedCount = settings.revealPace == .quick ? revealLimit : 0
        setPhase(.reveal, now: now)
    }

    /// On the shared song the reveal stops at the first wrong word, or at the word that rings the bell.
    mutating func updateRevealLimit() {
        revealLimit = expected.count
        state.bellRang = nil
        guard state.stage == .common, let id = state.currentPlayerIDs.first else { return }
        let v = state.verdicts?[id] ?? []
        let right = v.firstIndex(of: false) ?? v.count
        revealLimit = min(v.count, right + 1)
        if let need = wordsToLead(id), need >= 1, need <= right {
            revealLimit = need
            state.bellRang = true
        }
    }

    /// Shared song, second player: right words still needed to take the lead (a tie is enough for the holder).
    func wordsToLead(_ id: String) -> Int? {
        guard let order = state.turnOrder, order.count == 2, id == order[1] else { return nil }
        let mine = (state.scores[id] ?? 0) - (awarded[id] ?? 0)
        let theirs = state.scores[order[0]] ?? 0
        return theirs - mine + (id == state.holderID ? 0 : 1)
    }

    public mutating func revealNextWord() {
        state.revealedCount = min(revealLimit, state.revealedCount + 1)
    }

    public var revealDone: Bool { state.revealedCount >= revealLimit }

    /// Seconds to wait before each word of the reveal, then how long the last word stays before the result.
    /// The result replaces the slots, so the last word needs as long on screen as the others.
    public static func revealSchedule(count: Int) -> (beforeEach: [Double], holdLast: Double) {
        ((0..<count).map { $0 == count - 1 ? 1.6 : 0.7 }, 1.8)
    }

    /// Whether this player got every word.
    public func isRight(_ playerID: String) -> Bool { QuizJudge.allRight(state.verdicts?[playerID] ?? []) }

    public mutating func outcome(now: Date = .now) {
        state.revealedCount = revealLimit
        score()
        setPhase(.outcome, now: now)
    }

    /// Points for the round from the verdicts; safe to call again after a referee call.
    mutating func score() {
        for (id, pts) in awarded { state.scores[id, default: 0] -= pts }
        awarded = [:]
        if let before = securedBefore { state.finaleSecured = before }
        if let base = finaleBaseScore, let id = state.currentPlayerIDs.first { state.scores[id] = base }
        finaleBaseScore = nil
        var points: [String: Int] = [:]
        let level = roundLevel ?? 0
        switch state.format {
        case .match:
            guard let id = state.currentPlayerIDs.first else { break }
            switch state.stage ?? .themes {
            case .themes:
                points[id] = isRight(id) ? level : 0
            case .common:
                updateRevealLimit()
                let v = state.verdicts?[id] ?? []
                points[id] = state.bellRang == true ? revealLimit : (v.firstIndex(of: false) ?? v.count)
            case .finale:
                let step = state.finaleStep ?? 0
                let before = securedBefore ?? 0
                if Self.finaleSteps.indices.contains(step) {
                    // An error keeps what was secured before the step.
                    state.finaleSecured = isRight(id) ? Self.finaleSteps[step].value : before
                } else {
                    state.finaleSecured = isRight(id) ? before * 2 : 0
                }
            }
        case .ensemble:
            let right = state.currentPlayerIDs.filter(isRight)
            for id in state.currentPlayerIDs { points[id] = partial(id, level) }
            // The fastest right answer; nobody was faster when the clock or the host locked them together.
            let fastest = right.compactMap { state.guesses[$0]?.lockedAt }.min()
            let first = right.filter { state.guesses[$0]?.lockedAt == fastest }
            if fastest != nil, first.count == 1 { points[first[0], default: 0] += 5 }
        case .parcours:
            guard let id = state.currentPlayerIDs.first else { break }
            let right = isRight(id)
            if state.inFinale {
                // Double or halve: the whole score is at stake on one blank.
                let before = state.scores[id] ?? 0
                finaleBaseScore = before
                state.scores[id] = right ? before * 2 : before / 2
                state.title = right ? "Légende" : nil
                state.roundPoints = [id: (state.scores[id] ?? 0) - before]
            } else {
                points[id] = partial(id, level)
                if state.ladder.indices.contains(state.levelIndex) { state.ladder[state.levelIndex].right = right }
            }
        case .duel:
            for id in state.currentPlayerIDs {
                let right = isRight(id)
                points[id] = right ? 1 : 0
                duelPair[id] = right
            }
        case .entrainement:
            break
        }
        for (id, p) in points { state.scores[id, default: 0] += p }
        awarded = points
        if !(state.format == .parcours && state.inFinale) { state.roundPoints = points }
        // The finale is played by the match winner, who stays the winner.
        if state.stage != .finale { state.winnerIDs = nil }
        pendingLogs = state.currentPlayerIDs.map { id in
            QuizRoundLog(playerID: id, songID: state.song?.id, level: roundLevel, theme: state.themes.first { $0.id == state.chosenThemeID }?.name,
                         expected: expected, answered: state.guesses[id]?.words ?? [], verdicts: state.verdicts?[id] ?? [],
                         jokers: roundJokers[id] ?? [], secondsToLock: state.guesses[id]?.secondsToLock, right: isRight(id), points: points[id] ?? 0)
        }
    }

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
        if state.phase != .reveal {
            score()
            state.revealedCount = revealLimit
        }
        return true
    }

    public mutating func playOut(now: Date = .now) { setPhase(.playOut, now: now) }

    /// Closes the round and says what comes next. The round's logs move to `pendingLogs` for saving.
    public mutating func next(now: Date = .now) -> QuizNext {
        allLogs += pendingLogs
        state.round += 1
        awarded = [:]
        roundJokers = [:]
        securedBefore = nil
        switch state.format {
        case .ensemble:
            if state.round >= state.levels.count { finish(now: now); return .gameOver }
            return .newSong
        case .entrainement:
            return .newSong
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
            // Both right: one more word each. Both wrong: the same again, since longer would never end it.
            if rights.count == 2 { state.duelWords = min(Self.duelMaxWords, (state.duelWords ?? 3) + 1) }
            state.currentPlayerIDs = [ids[0]]
            setPhase(.duelNext, now: now)
            return .nextBlank
        case .match:
            switch state.stage ?? .themes {
            case .themes: return nextTheme(now: now)
            case .common: return nextLine(now: now)
            case .finale: return nextStep(now: now)
            }
        }
    }

    mutating func nextTheme(now: Date) -> QuizNext {
        state.themes.removeAll { $0.id == state.chosenThemeID }
        state.chosenThemeID = nil
        let turn = (state.turn ?? 0) + 1
        state.turn = turn
        let order = matchOrder
        if turn < Self.themeTurns, order.count == 2, !state.themes.isEmpty {
            state.currentPlayerIDs = [order[turn % 2]]
            return .board
        }
        return startCommon(now: now)
    }

    /// Holder first, then the challenger.
    var matchOrder: [String] {
        let ids = state.players.map(\.id)
        guard let h = state.holderID, ids.contains(h) else { return ids }
        return [h] + ids.filter { $0 != h }
    }

    /// The player behind sings the shared song first; on a tie, the challenger.
    mutating func startCommon(now: Date) -> QuizNext {
        let order = matchOrder
        guard order.count == 2 else { return endMatch(now: now) }
        let (h, c) = (order[0], order[1])
        let first = (state.scores[h] ?? 0) < (state.scores[c] ?? 0) ? h : c
        let second = first == h ? c : h
        state.stage = .common
        state.turnOrder = [first, second]
        state.currentPlayerIDs = [first]
        state.isolatedIDs = [second]
        state.segment = 0
        turnStartScore = [first: state.scores[first] ?? 0]
        state.themes = []
        state.chosenThemeID = nil
        for p in state.players { state.jokersLeft[p.id] = QuizJokerCounts(deuxMots: 0, initiales: 0, reecoute: 0) }
        setPhase(.roundIntro, now: now)
        return .newSong
    }

    /// The lines of the shared song, with their word counts, once the host has planned them.
    public mutating func setSegments(_ words: [Int]) { state.segmentWords = words }

    mutating func nextLine(now: Date) -> QuizNext {
        guard let id = state.currentPlayerIDs.first, let order = state.turnOrder else { return endMatch(now: now) }
        let segment = state.segment ?? 0
        let lines = state.segmentWords?.count ?? 0
        if state.bellRang != true, isRight(id), segment + 1 < lines {
            state.segment = segment + 1
            return .nextBlank
        }
        // The turn is over: a wrong word, the bell, or the end of the song.
        state.bellRang = nil
        if id == order.first, let second = order.last, second != id, let need = wordsToLead(second), need <= 0 {
            // Already ahead after the first player's turn: the bell rings without a word sung.
            state.event = QuizEvent(kind: "bell", playerID: second, text: "\(state.player(second)?.name ?? "") passe devant", at: now)
            return endMatch(now: now)
        }
        if id == order.first, let second = order.last, second != id, canStillLead(second) {
            state.currentPlayerIDs = [second]
            state.isolatedIDs = [id]
            state.segment = 0
            turnStartScore = [second: state.scores[second] ?? 0]
            setPhase(.roundIntro, now: now)
            return .nextBlank
        }
        return endMatch(now: now)
    }

    /// The second player sings only if every word of the song could still give them the lead.
    func canStillLead(_ id: String) -> Bool {
        guard let need = wordsToLead(id) else { return false }
        return need <= (state.segmentWords ?? []).reduce(0, +)
    }

    /// Highest total wins; a tie keeps the title with its holder.
    public var matchWinner: String? {
        let order = matchOrder
        guard order.count == 2 else { return order.first }
        let (h, c) = (order[0], order[1])
        return (state.scores[c] ?? 0) > (state.scores[h] ?? 0) ? c : h
    }

    mutating func endMatch(now: Date) -> QuizNext {
        state.isolatedIDs = nil
        state.turnOrder = nil
        guard let w = matchWinner, let p = state.player(w) else { finish(now: now); return .gameOver }
        state.winnerIDs = [w]
        // Defending the title only counts for whoever held it: the first player stands in when the holder is away.
        let kept = state.champion?.isSame(as: p) ?? false
        let streak = kept ? (state.champion?.streak ?? 0) + 1 : 1
        let first = state.champion == nil && w == state.holderID
        state.champion = QuizChampion(playerID: p.id, name: p.name, colorHex: p.colorHex, singerIDs: p.singerIDs, streak: streak,
                                      bestStreak: max(streak, kept ? state.champion?.bestStreak ?? 0 : 0), cagnotte: state.banks?[w] ?? 0)
        state.title = kept || first ? "Garde son titre" : "Nouveau tenant du titre"
        state.holderID = w
        guard settings.finale else { finish(now: now); return .gameOver }
        state.stage = .finale
        state.currentPlayerIDs = [w]
        state.finaleStep = 0
        state.finaleSecured = 0
        state.finaleValues = Self.finaleSteps.map(\.value)
        state.jokersLeft[w] = QuizJokerCounts(deuxMots: 0, initiales: 1, reecoute: 0)
        state.inFinale = true
        setPhase(.roundIntro, now: now)
        return .songChoice
    }

    mutating func nextStep(now: Date) -> QuizNext {
        guard let id = state.currentPlayerIDs.first else { finish(now: now); return .gameOver }
        let step = state.finaleStep ?? 0
        guard isRight(id) else { finish(now: now); return .gameOver }
        let last = Self.finaleSteps.count - 1
        if step < last {
            state.finaleStep = step + 1
            setPhase(.finaleOffer, now: now)
            return .finaleOffer
        }
        if step == last, settings.doubleOrNothing {
            state.doubleOffered = true
            state.finaleStep = step + 1
            setPhase(.finaleOffer, now: now)
            return .finaleOffer
        }
        finish(now: now)
        return .gameOver
    }

    /// The flow logs consumed by the caller once saved.
    public mutating func takeLogs() -> [QuizRoundLog] {
        defer { pendingLogs = [] }
        return pendingLogs
    }

    /// Finale: go on to the next step, or stop with what is secured.
    public mutating func finaleChoice(play: Bool, now: Date = .now) -> QuizNext {
        guard state.phase == .finaleOffer else { return .gameOver }
        if state.format == .parcours {
            if play { state.inFinale = true; return .newSong }
            finish(now: now)
            return .gameOver
        }
        if play {
            setPhase(.songReveal, now: now)
            return .nextBlank
        }
        // Stopping before the next step: it was never played.
        state.finaleStep = max(0, (state.finaleStep ?? 1) - 1)
        state.doubleOffered = nil
        finish(now: now)
        return .gameOver
    }

    /// Duel: the song has no more blanks; the next pair is played on a new song.
    public mutating func suddenDeath(now: Date = .now) {
        state.event = QuizEvent(kind: "suddenDeath", text: "Mort subite : nouvelle chanson", at: now)
    }

    mutating func finish(now: Date, duelWinner: String? = nil) {
        switch state.format {
        case .duel:
            if let w = duelWinner, let p = state.player(w) {
                state.winnerIDs = [w]
                // The title is won from its holder: a duel without them leaves it alone.
                if let c = state.champion, !state.players.contains(where: c.isSame) {
                    state.title = "Vainqueur du duel"
                    break
                }
                let same = state.champion?.isSame(as: p) ?? false
                let streak = same ? (state.champion?.streak ?? 0) + 1 : 1
                state.champion = QuizChampion(playerID: p.id, name: p.name, colorHex: p.colorHex, singerIDs: p.singerIDs, streak: streak,
                                              bestStreak: max(streak, same ? state.champion?.bestStreak ?? 0 : 0), cagnotte: duelBanks?[w] ?? (same ? state.champion?.cagnotte : nil))
                state.title = "Tenant du titre"
            }
        case .parcours:
            state.winnerIDs = state.currentPlayerIDs.contains { (state.scores[$0] ?? 0) > 0 } ? state.currentPlayerIDs : nil
            if let c = state.champion, settings.championChallenge, let p = state.players.first, !c.isSame(as: p) {
                state.challengeAvailable = true
            }
        case .match:
            if let w = state.winnerIDs?.first, state.stage == .finale {
                let won = state.finaleSecured ?? 0
                state.banks?[w, default: 0] += won
                state.champion?.cagnotte = state.banks?[w] ?? won
            }
            // Stopped before anyone is ahead in the themes: nobody won.
            if state.winnerIDs == nil, state.stage != .themes || Set(state.scores.values).count > 1, let w = matchWinner { state.winnerIDs = [w] }
            state.isolatedIDs = nil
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

    public mutating func pause(_ on: Bool, now: Date = .now) {
        state.paused = on
        holdTimer(now: now)
    }

    /// The music before the blank plays again: nobody loses answer time to it.
    public mutating func replayMusic(_ on: Bool, now: Date = .now) {
        replaying = on ? true : nil
        holdTimer(now: now)
    }

    /// Stops the answer clock while the game waits, and gives back the same time afterwards.
    mutating func holdTimer(now: Date) {
        let hold = state.paused || replaying == true
        if hold, timerHeldAt == nil, answering {
            timerHeldAt = now
            timerLeft = state.timerEndsAt.map { max(0, $0.timeIntervalSince(now)) }
            state.timerEndsAt = nil
        } else if !hold, let since = timerHeldAt {
            timerHeldAt = nil
            if answering {
                state.timerEndsAt = timerLeft.map { now.addingTimeInterval($0) }
                stoppedAt = stoppedAt?.addingTimeInterval(now.timeIntervalSince(since))
            }
            timerLeft = nil
        }
    }

    /// Undoes the round's points and clears the answers so the same blank can be played again.
    public mutating func replayRound(now: Date = .now) {
        undoRound()
        clearRound()
        state.blank?.hints = []
        pendingLogs = []
        for id in state.currentPlayerIDs { state.guesses[id] = QuizGuess(words: Array(repeating: "", count: expected.count)) }
        setPhase(.songReveal, now: now)
    }

    /// A round is on, so it can be skipped or played again.
    public var roundRunning: Bool {
        [.songReveal, .playing, .approach, .stopped, .answering, .locked, .suspense, .reveal, .outcome, .playOut].contains(state.phase)
    }

    /// Drops the round without points, as if it never counted: the same player plays the same round again on another song.
    public mutating func skipRound(now: Date = .now) -> QuizNext {
        undoRound()
        pendingLogs = []
        clearRound()
        if state.format == .duel {
            // A skipped duel blank is played again by the same player on the next one.
            setPhase(.duelNext, now: now)
            return .nextBlank
        }
        switch state.stage {
        case .common?:
            // A skipped line counts as sung right, so the turn goes on.
            let segment = state.segment ?? 0
            if segment + 1 < (state.segmentWords?.count ?? 0) { state.segment = segment + 1; return .nextBlank }
            return nextLine(now: now)
        case .finale?:
            // The same step again, but on another song: this passage is over.
            securedBefore = nil
            return .songChoice
        case .themes?:
            state.chosenThemeID = nil
            return .board
        case nil:
            return needsBoard ? .board : .newSong
        }
    }

    /// Takes back the points (or the finale amount) of the round on screen.
    mutating func undoRound() {
        for (id, pts) in awarded { state.scores[id, default: 0] -= pts }
        awarded = [:]
        if let before = securedBefore { state.finaleSecured = before }
        if let base = finaleBaseScore, let id = state.currentPlayerIDs.first { state.scores[id] = base }
        finaleBaseScore = nil
        // The jokers played in it come back too.
        if state.format != .entrainement {
            for (id, kinds) in roundJokers { for k in kinds { state.jokersLeft[id]?[k] += 1 } }
        }
        roundJokers = [:]
        if state.format == .parcours, !state.inFinale, state.ladder.indices.contains(state.levelIndex) { state.ladder[state.levelIndex].right = nil }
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
        pendingLogs = []
        return (logs, n)
    }

    /// Leaving the quiz keeps the game; it starts again from the board (or a new song) when resumed.
    public mutating func suspend(now: Date = .now) {
        guard !state.suspended, state.phase != .gameOver else { return }
        undoRound()
        securedBefore = nil
        pendingLogs = []
        resumePhase = state.phase
        state.suspended = true
        setPhase(.suspended, now: now)
    }

    /// The shared song, when its second player is the one to sing: both must get the same song, even after a break.
    public var sharedSong: SongID? {
        guard state.stage == .common, let order = state.turnOrder, order.count == 2, state.currentPlayerIDs.first == order[1] else { return nil }
        return state.song?.id
    }

    /// Returns where to pick up: the board for a run, a new song otherwise.
    public mutating func resume(now: Date = .now) -> QuizNext {
        state.suspended = false
        state.paused = false
        clearRound()
        defer { resumePhase = nil }
        if resumePhase == .finaleOffer { setPhase(.finaleOffer, now: now); return .finaleOffer }
        switch state.stage {
        case .themes?:
            state.chosenThemeID = nil
            return .board
        case .common?:
            // The shared song starts again from the top for the player whose turn it was.
            state.segment = 0
            for (id, v) in turnStartScore ?? [:] { state.scores[id] = v }
            return .newSong
        case .finale?:
            // A new song for the finale, at the step reached.
            return .songChoice
        case nil:
            return needsBoard ? .board : (state.format == .duel ? .nextBlank : .newSong)
        }
    }
}
