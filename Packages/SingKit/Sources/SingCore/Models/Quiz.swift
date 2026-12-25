import Foundation

/// What the whole system is doing: the karaoke, or the "La Suite !" lyrics quiz.
public enum AppMode: String, Codable, Sendable, CaseIterable {
    case karaoke
    case quiz
    /// "Le Grand Show": relay, battle, blind test and the evening in teams.
    case show
}

public enum QuizFormat: String, Codable, Sendable, CaseIterable {
    /// The title holder against a challenger: themes, then a shared song, then the winner's finale.
    case match
    /// One player climbs the levels, two themes offered at each, then double or halve.
    case parcours
    /// Two players take turns on the same song, one more word each time, until only one is right.
    case duel
    /// Every tablet answers the same blank in secret.
    case ensemble
    /// One player, any song, unlimited jokers, no points.
    case entrainement

    /// Unknown formats from other versions read as a match.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = QuizFormat(rawValue: raw) ?? .match
    }
}

/// The three parts of a match.
public enum QuizMatchStage: String, Codable, Sendable, CaseIterable {
    /// Five themes on the board, two songs each.
    case themes
    /// Both players on the same song, line after line, until a wrong word.
    case common
    /// The winner climbs five steps in one song.
    case finale
}

public enum QuizPhase: String, Codable, Sendable, CaseIterable {
    case intro, board, songChoice, songReveal, playing, approach, stopped, answering, locked, suspense, reveal, outcome, playOut
    /// A title card between the parts of a match.
    case roundIntro
    /// Finale: stop with the amount secured, or go on.
    case finaleOffer
    case duelNext, gameOver, suspended

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = QuizPhase(rawValue: raw) ?? .intro
    }
}

public enum QuizJokerKind: String, Codable, Sendable, CaseIterable {
    /// Two slots filled with the right words.
    case deuxMots
    /// The first letter of every word.
    case initiales
    /// The 15 seconds before the blank again.
    case reecoute
}

public enum QuizStrictness: String, Codable, Sendable, CaseIterable {
    case strict, fair, lenient
}

public enum QuizRevealPace: String, Codable, Sendable, CaseIterable {
    case suspense, quick
}

public enum QuizCommand: String, Codable, Sendable, CaseIterable {
    case pause, resume, skip, replay, end, next
}

public struct QuizJokerCounts: Codable, Sendable, Hashable {
    public var deuxMots = 1
    public var initiales = 1
    public var reecoute = 1

    public init(deuxMots: Int = 1, initiales: Int = 1, reecoute: Int = 1) {
        self.deuxMots = deuxMots
        self.initiales = initiales
        self.reecoute = reecoute
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deuxMots = (try? c.decode(Int.self, forKey: .deuxMots)) ?? 1
        initiales = (try? c.decode(Int.self, forKey: .initiales)) ?? 1
        reecoute = (try? c.decode(Int.self, forKey: .reecoute)) ?? 1
    }

    public subscript(kind: QuizJokerKind) -> Int {
        get {
            switch kind {
            case .deuxMots: deuxMots
            case .initiales: initiales
            case .reecoute: reecoute
            }
        }
        set {
            switch kind {
            case .deuxMots: deuxMots = newValue
            case .initiales: initiales = newValue
            case .reecoute: reecoute = newValue
            }
        }
    }

    /// Practice mode: as many as wanted.
    public static let unlimited = QuizJokerCounts(deuxMots: 99, initiales: 99, reecoute: 99)
}

/// Every option of the quiz, edited from any pad like the other settings.
public struct QuizSettings: Codable, Sendable, Hashable {
    public var levels: [Int] = [10, 20, 30, 40, 50]
    /// Words per blank as [min, max], keyed by level ("10", "20"…) and "finale".
    public var wordsByLevel: [String: [Int]] = QuizSettings.defaultWords
    public var leadInSeconds: Double = 40
    /// 0 is no timer.
    public var answerSeconds: Double = 0
    public var playOutSeconds: Double = 20
    public var strictness: QuizStrictness = .fair
    public var showLetterCount = true
    public var showLiveGuessOnTV = true
    public var jokers = QuizJokerCounts()
    public var finale = true
    /// After the fifth finale step, one more blank to double the finale amount or lose it.
    public var doubleOrNothing = true
    /// After a parcours, its player may challenge the title holder in a duel.
    public var championChallenge = true
    /// Default volume of the original singers' voice while a quiz song plays before the blank, 0 to 1.
    public var originalVoice: Double = 0.6
    /// Times a player may hear the part before the blank again, per song of the themes round.
    public var replaysPerSong = 1
    /// Most words the shared song asks, so a perfect run still ends.
    public var commonMaxWords = 40
    public var partyRounds = 8
    public var partialPoints = false
    public var avoidRepeatsDays: Double = 30
    /// Song languages to draw from, as ISO codes; empty is all.
    public var languages: [String] = []
    public var soundsVolume: Double = 0.8
    public var tapeStop = true
    public var holdToLock = true
    public var revealPace: QuizRevealPace = .suspense
    public var spotlights = true
    /// Entering the quiz waits for the karaoke song to end instead of fading it out.
    public var switchAfterSong = false

    public static let defaultWords: [String: [Int]] = [
        "10": [3, 4], "20": [4, 5], "30": [5, 6], "40": [6, 8], "50": [8, 10], "finale": [10, 14],
    ]

    public init() {}

    public init(from decoder: Decoder) throws {
        let d = QuizSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ fallback: T) -> T { (try? c.decode(T.self, forKey: k)) ?? fallback }
        levels = v(.levels, d.levels)
        if levels.isEmpty { levels = d.levels }
        wordsByLevel = v(.wordsByLevel, d.wordsByLevel)
        leadInSeconds = v(.leadInSeconds, d.leadInSeconds)
        answerSeconds = v(.answerSeconds, d.answerSeconds)
        playOutSeconds = v(.playOutSeconds, d.playOutSeconds)
        strictness = v(.strictness, d.strictness)
        showLetterCount = v(.showLetterCount, d.showLetterCount)
        showLiveGuessOnTV = v(.showLiveGuessOnTV, d.showLiveGuessOnTV)
        jokers = v(.jokers, d.jokers)
        finale = v(.finale, d.finale)
        doubleOrNothing = v(.doubleOrNothing, d.doubleOrNothing)
        championChallenge = v(.championChallenge, d.championChallenge)
        originalVoice = min(1, max(0, v(.originalVoice, d.originalVoice)))
        replaysPerSong = v(.replaysPerSong, d.replaysPerSong)
        commonMaxWords = v(.commonMaxWords, d.commonMaxWords)
        partyRounds = v(.partyRounds, d.partyRounds)
        partialPoints = v(.partialPoints, d.partialPoints)
        avoidRepeatsDays = v(.avoidRepeatsDays, d.avoidRepeatsDays)
        languages = v(.languages, d.languages)
        soundsVolume = v(.soundsVolume, d.soundsVolume)
        tapeStop = v(.tapeStop, d.tapeStop)
        holdToLock = v(.holdToLock, d.holdToLock)
        revealPace = v(.revealPace, d.revealPace)
        spotlights = v(.spotlights, d.spotlights)
        switchAfterSong = v(.switchAfterSong, d.switchAfterSong)
    }

    /// Words per blank for a level value; levels between the defaults take the closest lower one.
    public func wordRange(level: Int?) -> ClosedRange<Int> {
        let key = level.map(String.init) ?? "finale"
        let pair = wordsByLevel[key] ?? {
            guard let level else { return Self.defaultWords["finale"]! }
            let known = wordsByLevel.keys.compactMap(Int.init).sorted()
            let lower = known.last { $0 <= level } ?? known.first
            return lower.flatMap { wordsByLevel[String($0)] } ?? [3, 5]
        }()
        let lo = max(1, pair.first ?? 3), hi = max(lo, pair.count > 1 ? pair[1] : lo)
        return lo...hi
    }
}

/// One side of the game: a person, or a team sharing one tablet.
public struct QuizPlayer: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var emoji: String?
    public var colorHex: String
    public var singerIDs: [SingerID]
    /// The tablet this player answers on.
    public var padID: String?
    /// The mic the Mac listens to for this player: "phone-<padID>" or "input-<channel>".
    public var micSourceID: String?

    public init(id: String = UUID().uuidString, name: String, emoji: String? = nil, colorHex: String, singerIDs: [SingerID] = [], padID: String? = nil, micSourceID: String? = nil) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.colorHex = colorHex
        self.singerIDs = singerIDs
        self.padID = padID
        self.micSourceID = micSourceID
    }

    /// Colours a game hands out, never pink or blue.
    public static let palette = ["#FFB547", "#7BE07B", "#B28DFF", "#FF7A4D", "#FFE45C", "#C6F06B", "#E89A5B", "#9FD8A8"]
}

/// What a pad sends to start a game.
public struct QuizSetup: Codable, Sendable, Hashable {
    public var format: QuizFormat
    public var players: [QuizPlayer]
    /// Practice: the song to start with.
    public var songID: SongID?
    /// Overrides for this game only; nil keeps the quiz settings.
    public var levels: [Int]?
    public var jokers: QuizJokerCounts?
    public var strictness: QuizStrictness?
    public var answerSeconds: Double?
    public var finale: Bool?
    public var partyRounds: Int?
    /// Fixed for tests and replays; random otherwise.
    public var seed: UInt64?

    public init(format: QuizFormat, players: [QuizPlayer], songID: SongID? = nil, levels: [Int]? = nil, jokers: QuizJokerCounts? = nil, strictness: QuizStrictness? = nil, answerSeconds: Double? = nil, finale: Bool? = nil, partyRounds: Int? = nil, seed: UInt64? = nil) {
        self.format = format
        self.players = players
        self.songID = songID
        self.levels = levels
        self.jokers = jokers
        self.strictness = strictness
        self.answerSeconds = answerSeconds
        self.finale = finale
        self.partyRounds = partyRounds
        self.seed = seed
    }
}

public struct QuizTheme: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// decade, genre, language, artist, duets, tonight, mostSung, neverSung, favorites, keyword, random, practice.
    public var kind: String
    /// An SF Symbol; Android maps `kind` to its own icon.
    public var symbol: String
    public var count: Int
    /// Match: what the theme is worth (10 to 50), which also sets how many words are missing.
    public var points: Int?

    public init(id: String, name: String, kind: String, symbol: String, count: Int, points: Int? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.symbol = symbol
        self.count = count
        self.points = points
    }
}

/// The song once it is revealed.
public struct QuizSong: Codable, Sendable, Hashable, Identifiable {
    public var id: SongID
    public var title: String
    public var artist: String
    public var year: Int?
    public var hasArtwork: Bool
    public var palette: [String]?

    public init(id: SongID, title: String, artist: String, year: Int? = nil, hasArtwork: Bool = false, palette: [String]? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.year = year
        self.hasArtwork = hasArtwork
        self.palette = palette
    }
}

/// A word given away by a joker.
public struct QuizHint: Codable, Sendable, Hashable {
    public var index: Int
    public var text: String
    /// "word" (the whole right word) or "initial".
    public var kind: String
    /// When everyone answers at once, the only player who paid for this hint; nil when it is for whoever plays.
    public var playerID: String?

    public init(index: Int, text: String, kind: String, playerID: String? = nil) {
        self.index = index
        self.text = text
        self.kind = kind
        self.playerID = playerID
    }
}

extension QuizBlank {
    /// The blank as this player sees it (nil: a shared screen), without the hints someone else paid for.
    public func seen(by playerID: String?) -> QuizBlank {
        var b = self
        b.hints.removeAll { $0.playerID != nil && $0.playerID != playerID }
        return b
    }
}

/// What every screen may know about the missing words before the reveal: their shape, never the letters.
public struct QuizBlank: Codable, Sendable, Hashable {
    public var wordCount: Int
    public var letterCounts: [Int]
    /// One mask per word: "_" per letter, apostrophes and hyphens kept ("j'ai" is "_'__").
    public var masks: [String]
    /// Song time where the music stops.
    public var startMs: Int
    public var hints: [QuizHint]

    public init(wordCount: Int, letterCounts: [Int], masks: [String], startMs: Int, hints: [QuizHint] = []) {
        self.wordCount = wordCount
        self.letterCounts = letterCounts
        self.masks = masks
        self.startMs = startMs
        self.hints = hints
    }

    public static func mask(_ word: String) -> String {
        var out = ""
        for ch in word {
            if ch == "'" || ch == "’" {
                out.append("'")
            } else if ch == "-" {
                out.append("-")
            } else if ch.isLetter || ch.isNumber {
                out.append("_")
            }
        }
        return out
    }

    public static func letters(_ word: String) -> Int { word.filter { $0.isLetter || $0.isNumber }.count }
}

public struct QuizGuess: Codable, Sendable, Hashable {
    public var words: [String]
    public var locked: Bool
    public var lockedAt: Date?
    /// Seconds from the music stopping to the lock.
    public var secondsToLock: Double?

    public init(words: [String] = [], locked: Bool = false, lockedAt: Date? = nil, secondsToLock: Double? = nil) {
        self.words = words
        self.locked = locked
        self.lockedAt = lockedAt
        self.secondsToLock = secondsToLock
    }
}

/// One rung of the ladder on the right of the board.
public struct QuizLevelResult: Codable, Sendable, Hashable {
    public var level: Int
    public var theme: String?
    /// nil until played.
    public var right: Bool?

    public init(level: Int, theme: String? = nil, right: Bool? = nil) {
        self.level = level
        self.theme = theme
        self.right = right
    }
}

/// Whoever won the last match holds the title until beaten.
public struct QuizChampion: Codable, Sendable, Hashable {
    public var playerID: String
    public var name: String
    public var colorHex: String?
    public var singerIDs: [SingerID]
    /// Matches won in a row while holding the title.
    public var streak: Int
    public var bestStreak: Int
    /// The holder's cagnotte: finale amounts won over every game.
    public var cagnotte: Int?

    public init(playerID: String, name: String, colorHex: String? = nil, singerIDs: [SingerID] = [], streak: Int = 1, bestStreak: Int = 1, cagnotte: Int? = nil) {
        self.playerID = playerID
        self.name = name
        self.colorHex = colorHex
        self.singerIDs = singerIDs
        self.streak = streak
        self.bestStreak = bestStreak
        self.cagnotte = cagnotte
    }

    /// The same people, whatever the player's id in a given game.
    public func isSame(as p: QuizPlayer) -> Bool {
        playerID == p.id || (!p.singerIDs.isEmpty && Set(singerIDs) == Set(p.singerIDs)) || (p.singerIDs.isEmpty && singerIDs.isEmpty && name == p.name)
    }

    /// The key a player's cagnotte is kept under between games.
    public static func key(_ p: QuizPlayer) -> String {
        p.singerIDs.isEmpty ? "name:" + p.name.lowercased() : "singers:" + p.singerIDs.sorted().map(String.init).joined(separator: ",")
    }
}

/// Can the Mac hear the answers, or only read them.
public struct QuizRecognition: Codable, Sendable, Hashable {
    public var available: Bool
    public var locale: String?
    public var typingOnly: Bool
    /// 0 to 1 while the speech model downloads.
    public var installing: Double?

    public init(available: Bool, locale: String? = nil, typingOnly: Bool = false, installing: Double? = nil) {
        self.available = available
        self.locale = locale
        self.typingOnly = typingOnly
        self.installing = installing
    }
}

/// The song clock while the quiz plays music, so every screen can follow the lyrics.
public struct QuizClock: Codable, Sendable, Hashable {
    public var positionMs: Int
    public var at: Date
    public var running: Bool

    public init(positionMs: Int, at: Date, running: Bool) {
        self.positionMs = positionMs
        self.at = at
        self.running = running
    }

    public func position(at date: Date = .now) -> TimeInterval {
        Double(positionMs) / 1000 + (running ? max(0, date.timeIntervalSince(at)) : 0)
    }
}

/// A short line for the TV when something happens: a joker, a referee call.
public struct QuizEvent: Codable, Sendable, Hashable {
    public var kind: String
    public var playerID: String?
    public var text: String
    public var at: Date

    public init(kind: String, playerID: String? = nil, text: String, at: Date = .now) {
        self.kind = kind
        self.playerID = playerID
        self.text = text
        self.at = at
    }
}

/// Everything screens need to draw the quiz. Answers stay on the Mac until the reveal.
public struct QuizState: Codable, Sendable, Hashable {
    public var gameID: String
    public var phase: QuizPhase
    /// On the Mac's clock, so every screen animates in step.
    public var phaseStartedAt: Date
    public var format: QuizFormat
    public var players: [QuizPlayer]
    public var scores: [String: Int]
    /// Who answers this round (everyone in `ensemble`).
    public var currentPlayerIDs: [String]
    public var levels: [Int]
    public var ladder: [QuizLevelResult]
    public var levelIndex: Int
    /// Rounds played so far, starting at 0.
    public var round: Int
    public var themes: [QuizTheme]
    public var chosenThemeID: String?
    public var song: QuizSong?
    public var blank: QuizBlank?
    public var guesses: [String: QuizGuess]
    public var verdicts: [String: [Bool]]?
    public var expectedWords: [String]?
    public var revealedCount: Int
    public var jokersLeft: [String: QuizJokerCounts]
    public var timerEndsAt: Date?
    public var finaleOffered: Bool
    /// The final double-or-nothing song is being played.
    public var inFinale: Bool
    public var champion: QuizChampion?
    public var suspended: Bool
    public var paused: Bool
    public var listening: [String: Bool]
    public var recognition: QuizRecognition?
    /// Lyrics heard so far: lines up to the blank, then the blank's lines once revealed.
    public var lines: [LyricLine]?
    /// Index in `lines` of the first line of the blank, shown as slots.
    public var blankLineIndex: Int?
    public var clock: QuizClock?
    /// Points won this round by player.
    public var roundPoints: [String: Int]?
    /// "Légende", "Tenant du titre"…
    public var title: String?
    public var winnerIDs: [String]?
    /// Duel: words in the current blank, and whose turn it is in the pair.
    public var duelWords: Int?
    public var event: QuizEvent?
    /// After a run, the holder of the title can be challenged.
    public var challengeAvailable: Bool?
    // MARK: Match
    public var stage: QuizMatchStage?
    /// The player defending the title.
    public var holderID: String?
    /// Themes round: whose pick it is, 0 to 3.
    public var turn: Int?
    /// Two songs to pick from, titles shown.
    public var songChoices: [QuizSong]?
    /// Shared song: who plays first and second.
    public var turnOrder: [String]?
    /// Shared song: the players who must not see nor hear.
    public var isolatedIDs: [String]?
    /// Shared song: the line being sung, from 0, and how many lines (with their words) the song asks.
    public var segment: Int?
    public var segmentWords: [Int]?
    /// The bell rang: the second player took the lead.
    public var bellRang: Bool?
    /// Finale: the step being played, from 0 (5 is the double or nothing), and the amount secured.
    public var finaleStep: Int?
    public var finaleSecured: Int?
    /// Finale: what each step secures.
    public var finaleValues: [Int]?
    /// Finale: the player is offered to double the amount on one more blank.
    public var doubleOffered: Bool?
    /// Cagnottes of the players before this game's finale.
    public var banks: [String: Int]?
    /// Volume of the original singers' voice before the blank, 0 to 1, set by the players for this game.
    public var voiceVolume: Double?
    public var practice: Bool { format == .entrainement }

    public init(gameID: String = UUID().uuidString, phase: QuizPhase = .intro, phaseStartedAt: Date = .now, format: QuizFormat, players: [QuizPlayer], levels: [Int]) {
        self.gameID = gameID
        self.phase = phase
        self.phaseStartedAt = phaseStartedAt
        self.format = format
        self.players = players
        self.scores = Dictionary(uniqueKeysWithValues: players.map { ($0.id, 0) })
        self.currentPlayerIDs = players.first.map { [$0.id] } ?? []
        self.levels = levels
        self.ladder = levels.map { QuizLevelResult(level: $0) }
        self.levelIndex = 0
        self.round = 0
        self.themes = []
        self.guesses = [:]
        self.revealedCount = 0
        self.jokersLeft = [:]
        self.finaleOffered = false
        self.inFinale = false
        self.suspended = false
        self.paused = false
        self.listening = [:]
    }

    public func player(_ id: String) -> QuizPlayer? { players.first { $0.id == id } }

    /// Value of the round being played.
    public var currentLevel: Int? {
        switch format {
        case .match: stage == .themes ? themes.first { $0.id == chosenThemeID }?.points : nil
        case .ensemble: levels.indices.contains(round) ? levels[round] : levels.last
        case .parcours: inFinale ? nil : (levels.indices.contains(levelIndex) ? levels[levelIndex] : nil)
        case .entrainement, .duel: nil
        }
    }

    /// Match: the title holder, then the challenger.
    public var matchPlayers: [QuizPlayer] {
        guard let h = holderID, let holder = player(h) else { return players }
        return [holder] + players.filter { $0.id != h }
    }

    /// Final order: whoever won first (a tie keeps the title with its holder), then by points.
    public var ranking: [QuizPlayer] {
        let won = Set(winnerIDs ?? [])
        return players.enumerated().sorted { a, b in
            let (wa, wb) = (won.contains(a.element.id), won.contains(b.element.id))
            let (sa, sb) = (scores[a.element.id] ?? 0, scores[b.element.id] ?? 0)
            return wa != wb ? wa : sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }

    public func isIsolated(_ id: String) -> Bool { isolatedIDs?.contains(id) == true }

    /// Finale: the amount the step being played would secure (the double for the extra step).
    public var finaleStake: Int? {
        guard stage == .finale, let step = finaleStep else { return nil }
        if let v = finaleValues, v.indices.contains(step) { return v[step] }
        return (finaleSecured ?? 0) * 2
    }
}

/// Mac to pad, several times a second while a player answers: what the recognizer hears.
public struct QuizTranscript: Codable, Sendable, Hashable {
    public var playerID: String
    public var words: [String]
    public var final: Bool

    public init(playerID: String, words: [String], final: Bool) {
        self.playerID = playerID
        self.words = words
        self.final = final
    }
}

/// Quiz numbers for the stats screens.
public struct QuizStats: Codable, Sendable, Hashable {
    public var games: Int
    public var rounds: Int
    public var bestScore: Int
    public var bestScorer: String?
    /// 0 to 1.
    public var wordAccuracy: Double
    public var roundAccuracy: Double
    public var longestStreak: Int
    public var streakHolder: String?
    public var favouriteThemes: [RankedName]
    public var topPlayers: [RankedName]
    public var jokersUsed: Int
    public var averageSecondsToLock: Double?
    public var recent: [QuizGameSummary]
    /// The title holder, matches won in a row and their cagnotte.
    public var holderName: String?
    public var holderWins: Int?
    public var holderCagnotte: Int?
    /// The holder's singers, so the next match preselects them.
    public var holderSingerIDs: [SingerID]?
    /// Every player's cagnotte, largest first.
    public var cagnottes: [RankedName]?

    public init(games: Int = 0, rounds: Int = 0, bestScore: Int = 0, bestScorer: String? = nil, wordAccuracy: Double = 0, roundAccuracy: Double = 0, longestStreak: Int = 0, streakHolder: String? = nil, favouriteThemes: [RankedName] = [], topPlayers: [RankedName] = [], jokersUsed: Int = 0, averageSecondsToLock: Double? = nil, recent: [QuizGameSummary] = []) {
        self.games = games
        self.rounds = rounds
        self.bestScore = bestScore
        self.bestScorer = bestScorer
        self.wordAccuracy = wordAccuracy
        self.roundAccuracy = roundAccuracy
        self.longestStreak = longestStreak
        self.streakHolder = streakHolder
        self.favouriteThemes = favouriteThemes
        self.topPlayers = topPlayers
        self.jokersUsed = jokersUsed
        self.averageSecondsToLock = averageSecondsToLock
        self.recent = recent
    }
}

public struct QuizGameSummary: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var format: QuizFormat
    public var startedAt: Date
    public var players: [RankedName]
    public var winner: String?
    public var rounds: Int
    public var rightRounds: Int

    public init(id: Int64, format: QuizFormat, startedAt: Date, players: [RankedName], winner: String?, rounds: Int, rightRounds: Int) {
        self.id = id
        self.format = format
        self.startedAt = startedAt
        self.players = players
        self.winner = winner
        self.rounds = rounds
        self.rightRounds = rightRounds
    }
}
