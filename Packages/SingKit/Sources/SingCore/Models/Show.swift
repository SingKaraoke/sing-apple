import Foundation

/// What can be started from the home of "Le Grand Show".
public enum ShowKind: String, Codable, Sendable, CaseIterable {
    /// One song passed from singer to singer by surprise.
    case relay
    /// Everyone sings the same song at the same time, each on their own mic.
    case battle
    case blind
    /// The whole evening in teams, made of segments.
    case evening
}

/// One part of an evening; single games use the first three.
public enum ShowSegmentKind: String, Codable, Sendable, CaseIterable {
    case battle, relay, blind
    /// "La Suite !" with every tablet answering.
    case ensemble
    /// One singer for their team.
    case solo

    /// Unknown kinds from another version are shown as a blind test.
    public init(from decoder: Decoder) throws {
        self = ShowSegmentKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .blind
    }

    public var sung: Bool { self == .battle || self == .relay || self == .solo }
}

public enum ShowPhase: String, Codable, Sendable, CaseIterable {
    /// Everyone takes their place; mics are checked.
    case lobby
    /// The title card of what is about to be played.
    case title
    case countdown
    /// A song is on: relay, battle or solo.
    case singing
    /// Blind test: the music plays and answers are open.
    case question
    /// Blind test: someone buzzed, the music is stopped.
    case buzzed
    case reveal
    /// Blind test: a player may sing the next line to double.
    case singOffer
    case singNext
    /// Podium of the game that just ended.
    case results
    /// Evening: the common scoreboard and what comes next.
    case scoreboard
    case ceremony
    case gameOver
    case suspended

    public init(from decoder: Decoder) throws {
        self = ShowPhase(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .lobby
    }
}

public enum BlindKind: String, Codable, Sendable, CaseIterable {
    /// Drums, then bass, then the other instruments, then the voice.
    case layers
    case riff
    case intro
    /// The voice alone, pitched up.
    case helium
    case missingWords
}

public enum BlindAnswerMode: String, Codable, Sendable, CaseIterable {
    /// Four choices on every device.
    case choices
    case buzzer
}

public enum ShowCommand: String, Codable, Sendable, CaseIterable {
    /// `start` closes the lobby at once, `next` ends a screen that waits.
    case start, pause, resume, skip, replay, next, end
}

/// Every rule of the show, edited from any pad like the other settings.
public struct ShowSettings: Codable, Sendable, Hashable {
    public var joinSeconds: Double = 20
    /// "easy", "normal" or "hard": what a relay turn needs to pass and how close to the note a battle hit is.
    public var difficulty = "normal"
    public var soundsVolume: Double = 0.8
    public var titleSeconds: Double = 6
    public var resultSeconds: Double = 12

    public var relayMinLines = 1
    public var relayMaxLines = 3
    public var relayAnnounceSeconds: Double = 3
    /// The mic opens this long before the line and closes this long after.
    public var relayGateMs = 300
    public var relayLives = 3
    public var relayElimination = false

    public var blindKinds: [String] = BlindKind.allCases.map(\.rawValue)
    public var blindQuestions = 10
    public var blindAnswer: BlindAnswerMode = .choices
    /// After a buzz: answer aloud and let the host judge, instead of four choices.
    public var buzzerAloud = false
    public var answerSeconds: Double = 20
    public var buzzSeconds: Double = 8
    public var layerSeconds: Double = 6
    public var layerPoints: [Int] = [1000, 700, 400, 200]
    public var riffSeconds: Double = 3
    public var introSeconds: Double = 10
    public var heliumSemitones = 8
    /// Volume of the instruments behind the pitched voice, 0 to 1.
    public var heliumBacking: Double = 0.1
    public var missingWordsMax = 2
    /// Extra points for each right answer in a row, from the second one.
    public var streakBonus = 100
    public var singToDouble = true

    public var eveningMinutes = 60
    /// Show points by rank at the end of each segment.
    public var rankPoints: [Int] = [10, 6, 4, 2]
    public var finaleDouble = true
    public var eveningQuestions = 6
    public var ensembleRounds = 3

    public init() {}

    public init(from decoder: Decoder) throws {
        let d = ShowSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ fallback: T) -> T { (try? c.decode(T.self, forKey: k)) ?? fallback }
        joinSeconds = v(.joinSeconds, d.joinSeconds)
        difficulty = v(.difficulty, d.difficulty)
        soundsVolume = v(.soundsVolume, d.soundsVolume)
        titleSeconds = v(.titleSeconds, d.titleSeconds)
        resultSeconds = v(.resultSeconds, d.resultSeconds)
        relayMinLines = max(1, v(.relayMinLines, d.relayMinLines))
        relayMaxLines = max(relayMinLines, v(.relayMaxLines, d.relayMaxLines))
        relayAnnounceSeconds = v(.relayAnnounceSeconds, d.relayAnnounceSeconds)
        relayGateMs = v(.relayGateMs, d.relayGateMs)
        relayLives = max(1, v(.relayLives, d.relayLives))
        relayElimination = v(.relayElimination, d.relayElimination)
        blindKinds = v(.blindKinds, d.blindKinds)
        blindQuestions = max(1, v(.blindQuestions, d.blindQuestions))
        blindAnswer = v(.blindAnswer, d.blindAnswer)
        buzzerAloud = v(.buzzerAloud, d.buzzerAloud)
        answerSeconds = max(5, v(.answerSeconds, d.answerSeconds))
        buzzSeconds = max(3, v(.buzzSeconds, d.buzzSeconds))
        layerSeconds = max(2, v(.layerSeconds, d.layerSeconds))
        layerPoints = v(.layerPoints, d.layerPoints)
        if layerPoints.count != 4 { layerPoints = d.layerPoints }
        riffSeconds = min(6, max(2, v(.riffSeconds, d.riffSeconds)))
        introSeconds = max(3, v(.introSeconds, d.introSeconds))
        heliumSemitones = min(12, max(4, v(.heliumSemitones, d.heliumSemitones)))
        heliumBacking = min(1, max(0, v(.heliumBacking, d.heliumBacking)))
        missingWordsMax = min(3, max(1, v(.missingWordsMax, d.missingWordsMax)))
        streakBonus = v(.streakBonus, d.streakBonus)
        singToDouble = v(.singToDouble, d.singToDouble)
        eveningMinutes = v(.eveningMinutes, d.eveningMinutes)
        rankPoints = v(.rankPoints, d.rankPoints)
        if rankPoints.isEmpty { rankPoints = d.rankPoints }
        finaleDouble = v(.finaleDouble, d.finaleDouble)
        eveningQuestions = max(1, v(.eveningQuestions, d.eveningQuestions))
        ensembleRounds = max(1, v(.ensembleRounds, d.ensembleRounds))
    }

    public var kinds: [BlindKind] {
        let on = blindKinds.compactMap(BlindKind.init(rawValue:))
        return on.isEmpty ? BlindKind.allCases : on
    }

    /// How far off the note still counts, in semitones.
    public var tolerance: Float {
        switch difficulty {
        case "easy": 1.6
        case "hard": 0.6
        default: 1
        }
    }
}

public struct ShowPlayer: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var emoji: String?
    public var colorHex: String
    public var singerID: SingerID?
    /// The device this player holds; several players may share one that is passed on.
    public var padID: String?
    /// A mic of the Mac chosen for this player ("input-<channel>"); otherwise their device, else the Mac's mic.
    public var micSourceID: String?
    public var teamID: String?

    public init(id: String = UUID().uuidString, name: String, emoji: String? = nil, colorHex: String, singerID: SingerID? = nil, padID: String? = nil, micSourceID: String? = nil, teamID: String? = nil) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.colorHex = colorHex
        self.singerID = singerID
        self.padID = padID
        self.micSourceID = micSourceID
        self.teamID = teamID
    }
}

public struct ShowTeam: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var colorHex: String

    public init(id: String, name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }

    /// Names and colours handed out, never pink or blue.
    public static let presets = [
        ShowTeam(id: "t1", name: "Les Lampions", colorHex: "#FFB547"),
        ShowTeam(id: "t2", name: "Les Cigales", colorHex: "#7BE07B"),
        ShowTeam(id: "t3", name: "Les Comètes", colorHex: "#B28DFF"),
        ShowTeam(id: "t4", name: "Les Tambours", colorHex: "#FF7A4D"),
    ]
}

/// What a pad sends to start a game or an evening. Rules left out follow the show settings.
public struct ShowSetup: Codable, Sendable, Hashable {
    public var kind: ShowKind
    public var players: [ShowPlayer]
    /// Empty: everyone for themselves. Players without a team are dealt out at random.
    public var teams: [ShowTeam]
    public var songID: SongID?
    public var elimination: Bool?
    public var blindKinds: [BlindKind]?
    public var questions: Int?
    public var answer: BlindAnswerMode?
    public var minutes: Int?
    /// Fixed for tests; random otherwise.
    public var seed: UInt64?

    public init(kind: ShowKind, players: [ShowPlayer], teams: [ShowTeam] = [], songID: SongID? = nil, elimination: Bool? = nil, blindKinds: [BlindKind]? = nil, questions: Int? = nil, answer: BlindAnswerMode? = nil, minutes: Int? = nil, seed: UInt64? = nil) {
        self.kind = kind
        self.players = players
        self.teams = teams
        self.songID = songID
        self.elimination = elimination
        self.blindKinds = blindKinds
        self.questions = questions
        self.answer = answer
        self.minutes = minutes
        self.seed = seed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(ShowKind.self, forKey: .kind)
        players = try c.decode([ShowPlayer].self, forKey: .players)
        teams = (try? c.decode([ShowTeam].self, forKey: .teams)) ?? []
        songID = try? c.decodeIfPresent(SongID.self, forKey: .songID)
        elimination = try? c.decodeIfPresent(Bool.self, forKey: .elimination)
        blindKinds = try? c.decodeIfPresent([BlindKind].self, forKey: .blindKinds)
        questions = try? c.decodeIfPresent(Int.self, forKey: .questions)
        answer = try? c.decodeIfPresent(BlindAnswerMode.self, forKey: .answer)
        minutes = try? c.decodeIfPresent(Int.self, forKey: .minutes)
        seed = try? c.decodeIfPresent(UInt64.self, forKey: .seed)
    }
}

/// A line of a ranking, ready to draw: a player or a team.
public struct ShowRank: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var colorHex: String
    public var points: Int
    /// 1 for the first; equal points share a place.
    public var place: Int

    public init(id: String, name: String, colorHex: String, points: Int, place: Int) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.points = points
        self.place = place
    }
}

/// One passage of the relay.
public struct ShowTurn: Codable, Sendable, Hashable {
    public var index: Int
    public var playerIDs: [String]
    public var startMs: Int
    public var endMs: Int
    /// "solo", "all" (everybody, not judged) or "duel" (the last two of an elimination).
    public var kind: String

    public init(index: Int, playerIDs: [String], startMs: Int, endMs: Int, kind: String) {
        self.index = index
        self.playerIDs = playerIDs
        self.startMs = startMs
        self.endMs = endMs
        self.kind = kind
    }
}

public struct ShowTurnResult: Codable, Sendable, Hashable {
    public var index: Int
    public var playerID: String
    public var passed: Bool
    /// 0 to 100.
    public var accuracy: Int
    public var points: Int

    public init(index: Int, playerID: String, passed: Bool, accuracy: Int, points: Int) {
        self.index = index
        self.playerID = playerID
        self.passed = passed
        self.accuracy = accuracy
        self.points = points
    }
}

public struct ShowRelayState: Codable, Sendable, Hashable {
    public var current: ShowTurn?
    /// Only sent once announced, so nobody can prepare.
    public var next: ShowTurn?
    public var chain: Int
    public var bestChain: Int
    public var points: Int
    public var lives: Int
    public var maxLives: Int
    public var elimination: Bool
    /// Players out, first out first.
    public var out: [String]
    public var last: ShowTurnResult?

    public init(current: ShowTurn? = nil, next: ShowTurn? = nil, chain: Int = 0, bestChain: Int = 0, points: Int = 0, lives: Int = 3, maxLives: Int = 3, elimination: Bool = false, out: [String] = [], last: ShowTurnResult? = nil) {
        self.current = current
        self.next = next
        self.chain = chain
        self.bestChain = bestChain
        self.points = points
        self.lives = lives
        self.maxLives = maxLives
        self.elimination = elimination
        self.out = out
        self.last = last
    }
}

public struct ShowBattleState: Codable, Sendable, Hashable {
    /// The duet part each player sings, by player id.
    public var voices: [String: String]
    /// Players left out because the Mac hears no mic for them.
    public var silent: [String]

    public init(voices: [String: String] = [:], silent: [String] = []) {
        self.voices = voices
        self.silent = silent
    }
}

public struct ShowChoice: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var title: String
    public var detail: String?

    public init(id: Int, title: String, detail: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
    }
}

/// The blind test as screens may see it. `answer`, `correct` and `song` are nil until the reveal.
public struct ShowBlindState: Codable, Sendable, Hashable {
    public var index: Int
    public var total: Int
    public var kind: BlindKind
    public var mode: BlindAnswerMode
    /// The host judges a spoken answer after a buzz.
    public var aloud: Bool
    /// Instruments heard so far, 0 to 3; nil outside `layers`.
    public var layer: Int?
    public var layerPoints: [Int]?
    /// What a right answer is worth now, and at the end of the time.
    public var value: Int
    public var choices: [ShowChoice]?
    /// Missing words: the line with "___" for each hidden word, and the song it is from.
    public var line: String?
    public var lineSong: String?
    /// Who has answered, without saying what.
    public var answered: [String]
    public var buzzed: String?
    public var lockedOut: [String]
    public var correct: Int?
    public var answer: String?
    public var song: QuizSong?
    /// Points won on this question, by player.
    public var gained: [String: Int]?
    public var streaks: [String: Int]
    /// Who may sing (or is singing) the next line to double, and how it went.
    public var singer: String?
    public var doubled: Bool?
    public var words: [String]?
    /// What was to be sung, once judged.
    public var expected: String?

    public init(index: Int, total: Int, kind: BlindKind, mode: BlindAnswerMode, aloud: Bool = false, value: Int) {
        self.index = index
        self.total = total
        self.kind = kind
        self.mode = mode
        self.aloud = aloud
        self.value = value
        answered = []
        lockedOut = []
        streaks = [:]
    }
}

public struct ShowSegment: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: ShowSegmentKind
    /// A solo's team.
    public var teamID: String?
    public var done: Bool
    public var skipped: Bool
    /// The last one counts double.
    public var finale: Bool

    public init(id: String, kind: ShowSegmentKind, teamID: String? = nil, done: Bool = false, skipped: Bool = false, finale: Bool = false) {
        self.id = id
        self.kind = kind
        self.teamID = teamID
        self.done = done
        self.skipped = skipped
        self.finale = finale
    }
}

public struct ShowTrophy: Codable, Sendable, Hashable, Identifiable {
    /// "singer", "chain" or "fastest".
    public var kind: String
    public var name: String
    public var colorHex: String
    /// 0 to 100 for the singer, turns for the chain, milliseconds for the fastest answer.
    public var value: Int
    public var id: String { kind }

    public init(kind: String, name: String, colorHex: String, value: Int) {
        self.kind = kind
        self.name = name
        self.colorHex = colorHex
        self.value = value
    }
}

public struct ShowEveningState: Codable, Sendable, Hashable {
    public var segments: [ShowSegment]
    /// The segment being played, or the next one between two.
    public var index: Int
    public var board: [ShowRank]
    /// Show points won in the last segment, by team.
    public var gained: [String: Int]
    public var trophies: [ShowTrophy]?

    public init(segments: [ShowSegment], index: Int = 0, board: [ShowRank] = [], gained: [String: Int] = [:], trophies: [ShowTrophy]? = nil) {
        self.segments = segments
        self.index = index
        self.board = board
        self.gained = gained
        self.trophies = trophies
    }
}

/// Everything screens need to draw the show. Answers stay on the Mac until the reveal.
public struct ShowState: Codable, Sendable, Hashable {
    public var gameID: String
    public var kind: ShowKind
    /// What is being played now.
    public var segment: ShowSegmentKind
    public var phase: ShowPhase
    /// On the Mac's clock, so every screen animates in step.
    public var phaseStartedAt: Date
    public var timerEndsAt: Date?
    public var players: [ShowPlayer]
    public var teams: [ShowTeam]
    /// Players the Mac hears no mic for.
    public var micless: [String]
    /// Several players share one mic: screens say who takes it.
    public var sharedMic: Bool
    /// Players on stage for a solo.
    public var singers: [String]
    /// The song of a singing game; a blind test keeps its own in `blind.song`, after the reveal.
    public var song: QuizSong?
    public var ranking: [ShowRank]
    public var teamRanking: [ShowRank]
    public var relay: ShowRelayState?
    public var battle: ShowBattleState?
    public var blind: ShowBlindState?
    public var evening: ShowEveningState?
    public var event: QuizEvent?
    public var paused: Bool
    public var suspended: Bool

    public init(gameID: String = UUID().uuidString, kind: ShowKind, segment: ShowSegmentKind, phase: ShowPhase = .lobby, phaseStartedAt: Date = .now, players: [ShowPlayer], teams: [ShowTeam] = []) {
        self.gameID = gameID
        self.kind = kind
        self.segment = segment
        self.phase = phase
        self.phaseStartedAt = phaseStartedAt
        self.players = players
        self.teams = teams
        micless = []
        sharedMic = false
        singers = []
        ranking = []
        teamRanking = []
        paused = false
        suspended = false
    }

    public func player(_ id: String?) -> ShowPlayer? { players.first { $0.id == id } }
    public func team(_ id: String?) -> ShowTeam? { teams.first { $0.id == id } }
    public func members(_ teamID: String) -> [ShowPlayer] { players.filter { $0.teamID == teamID } }
    /// Teams when there are some, players otherwise.
    public var board: [ShowRank] { teams.isEmpty ? ranking : teamRanking }
}

/// Mac to pads, a few times a second during a battle: the live ranking alone, far lighter than the whole state.
public struct ShowScores: Codable, Sendable, Hashable {
    public var ranking: [ShowRank]
    public var teamRanking: [ShowRank]

    public init(ranking: [ShowRank], teamRanking: [ShowRank] = []) {
        self.ranking = ranking
        self.teamRanking = teamRanking
    }
}

/// How many songs each blind test question can draw from, and how many still need their four stems.
public struct ShowLibrary: Codable, Sendable, Hashable {
    public var ready: [String: Int]
    public var songs: Int
    public var preparing: Bool

    public init(ready: [String: Int], songs: Int, preparing: Bool = false) {
        self.ready = ready
        self.songs = songs
        self.preparing = preparing
    }
}
