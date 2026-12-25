import Foundation

public enum SingProtocol {
    public static let version = 1
    public static let minimumSupportedVersion = 1
    public static let bonjourType = "_sing._tcp"
    public static let defaultPort = 47800

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }
}

public enum PadRole: String, Codable, Sendable {
    case host
    case guest
}

// MARK: HTTP bodies

public struct ServerInfo: Codable, Sendable, Hashable {
    public var name: String
    public var protocolVersion: Int
    public var minimumProtocolVersion: Int
    public var appVersion: String
    public var livePort: Int?
    /// The Mac's clock, so pads can line their displays up with it.
    public var time: Date?
    /// The Android app this Mac offers at /sing.apk, when it has one.
    public var apkVersion: String?

    public init(name: String, protocolVersion: Int = SingProtocol.version, minimumProtocolVersion: Int = SingProtocol.minimumSupportedVersion, appVersion: String, livePort: Int? = nil) {
        self.name = name
        self.livePort = livePort
        self.protocolVersion = protocolVersion
        self.minimumProtocolVersion = minimumProtocolVersion
        self.appVersion = appVersion
    }
}

public struct PairRequest: Codable, Sendable {
    public var code: String
    public var deviceName: String
    public var deviceModel: String
    public var protocolVersion: Int
    /// The same for every pairing of one device, so pairing again replaces the earlier one.
    public var deviceID: String?

    public init(code: String, deviceName: String, deviceModel: String, protocolVersion: Int = SingProtocol.version, deviceID: String? = nil) {
        self.deviceID = deviceID
        self.code = code
        self.deviceName = deviceName
        self.deviceModel = deviceModel
        self.protocolVersion = protocolVersion
    }
}

public struct PairResponse: Codable, Sendable {
    public var token: String
    public var padID: String
    public var role: PadRole
    public var server: ServerInfo

    public init(token: String, padID: String, role: PadRole, server: ServerInfo) {
        self.token = token
        self.padID = padID
        self.role = role
        self.server = server
    }
}

public struct SearchResponse: Codable, Sendable {
    public var songs: [SongSummary]
    public var total: Int
    /// Songs found in public catalogs that are not in the library yet.
    public var catalog: [CatalogTrack]

    public init(songs: [SongSummary], total: Int, catalog: [CatalogTrack] = []) {
        self.songs = songs
        self.total = total
        self.catalog = catalog
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        songs = try c.decode([SongSummary].self, forKey: .songs)
        total = try c.decode(Int.self, forKey: .total)
        catalog = (try? c.decode([CatalogTrack].self, forKey: .catalog)) ?? []
    }
}

public struct SearchFilters: Codable, Sendable, Hashable {
    public var readyOnly = false
    public var duetOnly = false
    public var decade: Int?
    public var genre: String?
    public var language: String?
    /// Only songs this singer marked as favorite.
    public var favoritesOf: SingerID?
    public var sort: SearchSort?

    public init(readyOnly: Bool = false, duetOnly: Bool = false, decade: Int? = nil, genre: String? = nil, language: String? = nil, favoritesOf: SingerID? = nil) {
        self.favoritesOf = favoritesOf
        self.readyOnly = readyOnly
        self.duetOnly = duetOnly
        self.decade = decade
        self.genre = genre
        self.language = language
    }
}

public enum SearchSort: String, Codable, Sendable, Hashable, CaseIterable {
    case relevance, mostSung, alpha, recent, duration
}

/// Ways into the library before typing anything.
public enum ShelfKind: String, Codable, Sendable, Hashable, CaseIterable {
    case mostSung, tonight, year, favorites, everyoneFavorites, wishes, duets, recent, ready, neverSung
}

public struct Shelf: Codable, Sendable, Hashable {
    public var kind: ShelfKind
    public var songs: [SongSummary]

    public init(kind: ShelfKind, songs: [SongSummary]) {
        self.kind = kind
        self.songs = songs
    }
}

public struct BrowseResponse: Codable, Sendable, Hashable {
    public var shelves: [Shelf]
    public var genres: [RankedName]
    public var decades: [RankedName]

    public init(shelves: [Shelf], genres: [RankedName] = [], decades: [RankedName] = []) {
        self.shelves = shelves
        self.genres = genres
        self.decades = decades
    }
}

public struct ErrorBody: Codable, Sendable, Error {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

// MARK: Live state over WebSocket

/// Everything a pad needs to render, sent in full on connect and on each change.
public struct LiveState: Codable, Sendable, Hashable {
    public var nowPlaying: NowPlaying
    public var queue: [QueueEntry]
    public var settings: SingSettings
    public var singers: [Singer]
    public var session: SessionInfo?
    public var requests: [SongRequest] = []
    public var mic: MicStatus? = nil
    public var result: PerformanceResult? = nil
    /// Tonight's best scores, for the TV between songs.
    public var leaderboard: [RankedName]? = nil
    /// Set for a while after the host ends the party.
    public var recap: PartyRecap? = nil
    /// The guest join link the TV shows, for screens other than the Mac's own.
    public var joinURL: String? = nil
    /// Short facts about tonight for the idle screen.
    public var funFacts: [String]? = nil
    /// Every voice input: the Mac's mic inputs and each phone or tablet streaming as a mic.
    public var micSources: [MicSource]? = nil
    /// Separation progress keyed by song id as a string, so JSON keeps an object.
    public var preparingByID: [String: Double]
    /// nil until someone picks karaoke or the quiz at launch; pads that predate it read it as karaoke.
    public var mode: AppMode? = nil
    /// The quiz in progress (or suspended), when there is one.
    public var quiz: QuizState? = nil
    /// A suspended quiz game that "Reprendre la partie" picks up. Always sent by Macs that know the quiz.
    public var quizResumable: Bool? = nil
    /// "Le Grand Show" in progress.
    public var show: ShowState? = nil
    /// A show set aside that can be picked up. Always sent by Macs that know it.
    public var showResumable: Bool? = nil
    /// The points of a battle queued as an ordinary karaoke song.
    public var liveBattle: ShowScores? = nil

    /// The mode to show: nil means "not chosen yet" only on a Mac that knows modes, older ones are karaoke.
    public var effectiveMode: AppMode? { mode ?? (quizResumable == nil ? .karaoke : nil) }

    public var preparing: [SongID: Double] {
        Dictionary(uniqueKeysWithValues: preparingByID.compactMap { k, v in SongID(k).map { ($0, v) } })
    }

    public init(nowPlaying: NowPlaying = NowPlaying(), queue: [QueueEntry] = [], settings: SingSettings = SingSettings(), singers: [Singer] = [], session: SessionInfo? = nil, preparing: [SongID: Double] = [:], requests: [SongRequest] = [], mic: MicStatus? = nil, result: PerformanceResult? = nil) {
        self.result = result
        self.requests = requests
        self.mic = mic
        self.nowPlaying = nowPlaying
        self.queue = queue
        self.settings = settings
        self.singers = singers
        self.session = session
        self.preparingByID = Dictionary(uniqueKeysWithValues: preparing.map { (String($0.key), $0.value) })
    }
}

public struct SessionInfo: Codable, Sendable, Hashable {
    public var id: Int64
    public var name: String?
    public var startedAt: Date
    public var playCount: Int

    public init(id: Int64, name: String?, startedAt: Date, playCount: Int) {
        self.id = id
        self.name = name
        self.startedAt = startedAt
        self.playCount = playCount
    }
}

public enum ServerMessage: Sendable {
    case hello(Hello)
    case state(LiveState)
    case position(Position)
    case progress(Progress)
    case youreUp(YoureUp)
    case toast(Toast)
    case error(ErrorBody)
    /// Live mic levels, several times a second while someone sings.
    case meter(Meter)
    /// The live pitch lines on the TV guide, several times a second while someone sings.
    case livePitch(LivePitchFrame)
    /// What the recognizer hears a quiz player answer, up to 8 times a second.
    case quizTranscript(QuizTranscript)
    /// The live ranking of a battle, about four times a second.
    case showScores(ShowScores)

    public struct Hello: Codable, Sendable { public var server: ServerInfo; public var role: PadRole; public var padID: String
        public init(server: ServerInfo, role: PadRole, padID: String) { self.server = server; self.role = role; self.padID = padID } }
    public struct Position: Codable, Sendable { public var positionMs: Int; public var at: Date; public var lineIndex: Int?
        public init(positionMs: Int, at: Date, lineIndex: Int?) { self.positionMs = positionMs; self.at = at; self.lineIndex = lineIndex } }
    public struct Progress: Codable, Sendable { public var songID: SongID; public var progress: Double; public var readiness: Readiness
        public init(songID: SongID, progress: Double, readiness: Readiness) { self.songID = songID; self.progress = progress; self.readiness = readiness } }
    public struct YoureUp: Codable, Sendable { public var songsAway: Int; public var entryID: String; public var singerID: SingerID
        public init(songsAway: Int, entryID: String, singerID: SingerID) { self.songsAway = songsAway; self.entryID = entryID; self.singerID = singerID } }
    public struct Meter: Codable, Sendable { public var levels: [Float]
        /// Level of each mic source by `MicSource.id`.
        public var sources: [String: Float]?
        public init(levels: [Float], sources: [String: Float]? = nil) { self.levels = levels; self.sources = sources } }
    public struct Toast: Codable, Sendable { public var message: String
        public init(message: String) { self.message = message } }
}

extension ServerMessage: Codable {
    private enum Keys: String, CodingKey { case type, data }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "hello": self = .hello(try c.decode(Hello.self, forKey: .data))
        case "state": self = .state(try c.decode(LiveState.self, forKey: .data))
        case "position": self = .position(try c.decode(Position.self, forKey: .data))
        case "progress": self = .progress(try c.decode(Progress.self, forKey: .data))
        case "youreUp": self = .youreUp(try c.decode(YoureUp.self, forKey: .data))
        case "toast": self = .toast(try c.decode(Toast.self, forKey: .data))
        case "error": self = .error(try c.decode(ErrorBody.self, forKey: .data))
        case "meter": self = .meter(try c.decode(Meter.self, forKey: .data))
        case "livePitch": self = .livePitch(try c.decode(LivePitchFrame.self, forKey: .data))
        case "quizTranscript": self = .quizTranscript(try c.decode(QuizTranscript.self, forKey: .data))
        case "showScores": self = .showScores(try c.decode(ShowScores.self, forKey: .data))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown type \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .hello(let v): try c.encode("hello", forKey: .type); try c.encode(v, forKey: .data)
        case .state(let v): try c.encode("state", forKey: .type); try c.encode(v, forKey: .data)
        case .position(let v): try c.encode("position", forKey: .type); try c.encode(v, forKey: .data)
        case .progress(let v): try c.encode("progress", forKey: .type); try c.encode(v, forKey: .data)
        case .youreUp(let v): try c.encode("youreUp", forKey: .type); try c.encode(v, forKey: .data)
        case .toast(let v): try c.encode("toast", forKey: .type); try c.encode(v, forKey: .data)
        case .error(let v): try c.encode("error", forKey: .type); try c.encode(v, forKey: .data)
        case .meter(let v): try c.encode("meter", forKey: .type); try c.encode(v, forKey: .data)
        case .livePitch(let v): try c.encode("livePitch", forKey: .type); try c.encode(v, forKey: .data)
        case .quizTranscript(let v): try c.encode("quizTranscript", forKey: .type); try c.encode(v, forKey: .data)
        case .showScores(let v): try c.encode("showScores", forKey: .type); try c.encode(v, forKey: .data)
        }
    }
}

public enum TransportCommand: String, Codable, Sendable {
    case play
    case pause
    case skip
    case restart
    case stop
}

public enum ClientMessage: Sendable {
    case auth(token: String)
    case enqueue(Enqueue)
    case remove(entryID: String)
    case move(Move)
    case transport(TransportCommand)
    case seek(positionMs: Int)
    case setGuideVocal(Double)
    /// `base`: the settings this device saw before its change, so the Mac only applies the difference.
    case updateSettings(SingSettings, base: SingSettings? = nil)
    case request(Request)
    case dismissRequest(id: String)
    case setKey(Int)
    case setTempo(Double)
    case setMicPreset(String)
    /// Moves the current song's lyrics earlier (negative) or later, and remembers it for the song.
    case setLyricOffset(ms: Int)
    /// Practice loop between two song times; nil clears it.
    case setLoop(Loop)
    /// Battery level from 0 to 1, sent by pads now and then.
    case deviceStatus(battery: Double?)
    case ping
    /// Ends tonight's party: the TV shows its summary.
    case endParty
    case setMode(AppMode)
    case quizStart(QuizSetup)
    case quizResume
    case quizChooseTheme(themeID: String)
    /// `playerID` is optional everywhere: a pad bound to one player answers for it.
    case quizGuess(Quiz.Guess)
    case quizEditWord(Quiz.EditWord)
    case quizResing(playerID: String?)
    case quizLock(playerID: String?)
    case quizJoker(Quiz.Joker)
    case quizFinale(play: Bool)
    case quizOverride(Quiz.Override)
    case quizControl(QuizCommand)
    /// A tablet takes a player that has none yet.
    case quizClaim(playerID: String)
    /// Volume of the original singers' voice for this game, 0 to 1 (faded out before every blank).
    case quizVoice(volume: Double)
    case showStart(ShowSetup)
    case showResume
    /// This device takes a player: a free one, its singer's, or a new one (blind test, or while people take their places).
    case showJoin(Show.Join)
    case showLeave(playerID: String)
    case showTeam(Show.Team)
    case showAnswer(Show.Answer)
    case showBuzz(Show.Buzz)
    /// The host judges a spoken answer.
    case showJudge(right: Bool)
    /// Yes or no to singing the next line.
    case showSing(Show.Sing)
    case showControl(ShowCommand)
    case showProgram(Show.Edit)

    public enum Show {
        public struct Join: Codable, Sendable, Hashable { public var playerID: String?; public var singerID: SingerID?; public var name: String?; public var teamID: String?
            public init(playerID: String? = nil, singerID: SingerID? = nil, name: String? = nil, teamID: String? = nil) { self.playerID = playerID; self.singerID = singerID; self.name = name; self.teamID = teamID } }
        public struct Team: Codable, Sendable, Hashable { public var playerID: String; public var teamID: String
            public init(playerID: String, teamID: String) { self.playerID = playerID; self.teamID = teamID } }
        public struct Answer: Codable, Sendable, Hashable { public var choice: Int; public var playerID: String?
            /// The question it is for, so a late tap never answers the next one.
            public var index: Int?
            public init(choice: Int, playerID: String? = nil, index: Int? = nil) { self.choice = choice; self.playerID = playerID; self.index = index } }
        public struct Buzz: Codable, Sendable, Hashable {
            /// When the button was pressed, on the Mac's clock as this device knows it, in ms since 1970.
            public var at: Double?; public var playerID: String?; public var index: Int?
            public init(at: Double? = nil, playerID: String? = nil, index: Int? = nil) { self.at = at; self.playerID = playerID; self.index = index } }
        public struct Sing: Codable, Sendable, Hashable { public var yes: Bool; public var playerID: String?
            public init(yes: Bool, playerID: String? = nil) { self.yes = yes; self.playerID = playerID } }
        public struct Edit: Codable, Sendable, Hashable {
            /// "move", "remove", "replace" or "add".
            public var action: String; public var segmentID: String?; public var toIndex: Int?; public var kind: ShowSegmentKind?
            public init(action: String, segmentID: String? = nil, toIndex: Int? = nil, kind: ShowSegmentKind? = nil) { self.action = action; self.segmentID = segmentID; self.toIndex = toIndex; self.kind = kind } }
        struct Judge: Codable { var right: Bool }
        struct Control: Codable { var command: ShowCommand }
    }

    public enum Quiz {
        public struct Guess: Codable, Sendable, Hashable { public var words: [String]; public var playerID: String?
            public init(words: [String], playerID: String? = nil) { self.words = words; self.playerID = playerID } }
        public struct EditWord: Codable, Sendable, Hashable { public var index: Int; public var text: String; public var playerID: String?
            public init(index: Int, text: String, playerID: String? = nil) { self.index = index; self.text = text; self.playerID = playerID } }
        public struct Joker: Codable, Sendable, Hashable { public var kind: QuizJokerKind; public var playerID: String?
            public init(kind: QuizJokerKind, playerID: String? = nil) { self.kind = kind; self.playerID = playerID } }
        public struct Override: Codable, Sendable, Hashable { public var playerID: String; public var index: Int; public var correct: Bool
            public init(playerID: String, index: Int, correct: Bool) { self.playerID = playerID; self.index = index; self.correct = correct } }
        struct Mode: Codable { var mode: AppMode }
        struct Theme: Codable { var themeID: String }
        struct Player: Codable { var playerID: String? }
        struct Claim: Codable { var playerID: String }
        struct Voice: Codable { var volume: Double }
        struct Finale: Codable { var play: Bool }
        struct Control: Codable { var command: QuizCommand }
        struct Empty: Codable {}
    }

    public struct Enqueue: Codable, Sendable { public var songID: SongID; public var singerIDs: [SingerID]; public var playNext: Bool; public var battle: Bool?; public var liveBattle: Bool?
        public init(songID: SongID, singerIDs: [SingerID], playNext: Bool = false, battle: Bool? = nil, liveBattle: Bool? = nil) { self.songID = songID; self.singerIDs = singerIDs; self.playNext = playNext; self.battle = battle; self.liveBattle = liveBattle } }
    public struct Request: Codable, Sendable { public var track: CatalogTrack; public var singerIDs: [SingerID]
        public init(track: CatalogTrack, singerIDs: [SingerID]) { self.track = track; self.singerIDs = singerIDs } }
    public struct Move: Codable, Sendable { public var entryID: String; public var toIndex: Int
        public init(entryID: String, toIndex: Int) { self.entryID = entryID; self.toIndex = toIndex } }
    private struct EntryRef: Codable { var entryID: String }
    private struct Auth: Codable { var token: String }
    private struct Seek: Codable { var positionMs: Int }
    private struct Value: Codable { var value: Double }
    private struct Command: Codable { var command: TransportCommand }
    private struct Semitones: Codable { var semitones: Int }
    private struct Preset: Codable { var preset: String }
    private struct Offset: Codable { var ms: Int }
    private struct Status: Codable { var battery: Double? }
    public struct Loop: Codable, Sendable { public var startMs: Int?; public var endMs: Int?
        public init(startMs: Int?, endMs: Int?) { self.startMs = startMs; self.endMs = endMs } }
}

extension ClientMessage: Codable {
    private enum Keys: String, CodingKey { case type, data, base }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "auth": self = .auth(token: try c.decode(Auth.self, forKey: .data).token)
        case "enqueue": self = .enqueue(try c.decode(Enqueue.self, forKey: .data))
        case "remove": self = .remove(entryID: try c.decode(EntryRef.self, forKey: .data).entryID)
        case "move": self = .move(try c.decode(Move.self, forKey: .data))
        case "transport": self = .transport(try c.decode(Command.self, forKey: .data).command)
        case "seek": self = .seek(positionMs: try c.decode(Seek.self, forKey: .data).positionMs)
        case "setGuideVocal": self = .setGuideVocal(try c.decode(Value.self, forKey: .data).value)
        case "updateSettings": self = .updateSettings(try c.decode(SingSettings.self, forKey: .data), base: try? c.decodeIfPresent(SingSettings.self, forKey: .base))
        case "request": self = .request(try c.decode(Request.self, forKey: .data))
        case "dismissRequest": self = .dismissRequest(id: try c.decode(EntryRef.self, forKey: .data).entryID)
        case "setKey": self = .setKey(try c.decode(Semitones.self, forKey: .data).semitones)
        case "setTempo": self = .setTempo(try c.decode(Value.self, forKey: .data).value)
        case "setMicPreset": self = .setMicPreset(try c.decode(Preset.self, forKey: .data).preset)
        case "setLyricOffset": self = .setLyricOffset(ms: try c.decode(Offset.self, forKey: .data).ms)
        case "setLoop": self = .setLoop(try c.decode(Loop.self, forKey: .data))
        case "deviceStatus": self = .deviceStatus(battery: try c.decode(Status.self, forKey: .data).battery)
        case "ping": self = .ping
        case "endParty": self = .endParty
        case "setMode": self = .setMode(try c.decode(Quiz.Mode.self, forKey: .data).mode)
        case "quizStart": self = .quizStart(try c.decode(QuizSetup.self, forKey: .data))
        case "quizResume": self = .quizResume
        case "quizChooseTheme": self = .quizChooseTheme(themeID: try c.decode(Quiz.Theme.self, forKey: .data).themeID)
        case "quizGuess": self = .quizGuess(try c.decode(Quiz.Guess.self, forKey: .data))
        case "quizEditWord": self = .quizEditWord(try c.decode(Quiz.EditWord.self, forKey: .data))
        case "quizResing": self = .quizResing(playerID: (try? c.decode(Quiz.Player.self, forKey: .data))?.playerID)
        case "quizLock": self = .quizLock(playerID: (try? c.decode(Quiz.Player.self, forKey: .data))?.playerID)
        case "quizJoker": self = .quizJoker(try c.decode(Quiz.Joker.self, forKey: .data))
        case "quizFinale": self = .quizFinale(play: try c.decode(Quiz.Finale.self, forKey: .data).play)
        case "quizOverride": self = .quizOverride(try c.decode(Quiz.Override.self, forKey: .data))
        case "quizControl": self = .quizControl(try c.decode(Quiz.Control.self, forKey: .data).command)
        case "quizClaim": self = .quizClaim(playerID: try c.decode(Quiz.Claim.self, forKey: .data).playerID)
        case "quizVoice": self = .quizVoice(volume: try c.decode(Quiz.Voice.self, forKey: .data).volume)
        case "showStart": self = .showStart(try c.decode(ShowSetup.self, forKey: .data))
        case "showResume": self = .showResume
        case "showJoin": self = .showJoin(try c.decode(Show.Join.self, forKey: .data))
        case "showLeave": self = .showLeave(playerID: try c.decode(Quiz.Claim.self, forKey: .data).playerID)
        case "showTeam": self = .showTeam(try c.decode(Show.Team.self, forKey: .data))
        case "showAnswer": self = .showAnswer(try c.decode(Show.Answer.self, forKey: .data))
        case "showBuzz": self = .showBuzz(try c.decode(Show.Buzz.self, forKey: .data))
        case "showJudge": self = .showJudge(right: try c.decode(Show.Judge.self, forKey: .data).right)
        case "showSing": self = .showSing(try c.decode(Show.Sing.self, forKey: .data))
        case "showControl": self = .showControl(try c.decode(Show.Control.self, forKey: .data).command)
        case "showProgram": self = .showProgram(try c.decode(Show.Edit.self, forKey: .data))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown type \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .auth(let t): try c.encode("auth", forKey: .type); try c.encode(Auth(token: t), forKey: .data)
        case .enqueue(let v): try c.encode("enqueue", forKey: .type); try c.encode(v, forKey: .data)
        case .remove(let id): try c.encode("remove", forKey: .type); try c.encode(EntryRef(entryID: id), forKey: .data)
        case .move(let v): try c.encode("move", forKey: .type); try c.encode(v, forKey: .data)
        case .transport(let v): try c.encode("transport", forKey: .type); try c.encode(Command(command: v), forKey: .data)
        case .seek(let v): try c.encode("seek", forKey: .type); try c.encode(Seek(positionMs: v), forKey: .data)
        case .setGuideVocal(let v): try c.encode("setGuideVocal", forKey: .type); try c.encode(Value(value: v), forKey: .data)
        case .updateSettings(let v, let base): try c.encode("updateSettings", forKey: .type); try c.encode(v, forKey: .data); try c.encodeIfPresent(base, forKey: .base)
        case .request(let v): try c.encode("request", forKey: .type); try c.encode(v, forKey: .data)
        case .dismissRequest(let id): try c.encode("dismissRequest", forKey: .type); try c.encode(EntryRef(entryID: id), forKey: .data)
        case .setKey(let v): try c.encode("setKey", forKey: .type); try c.encode(Semitones(semitones: v), forKey: .data)
        case .setTempo(let v): try c.encode("setTempo", forKey: .type); try c.encode(Value(value: v), forKey: .data)
        case .setMicPreset(let v): try c.encode("setMicPreset", forKey: .type); try c.encode(Preset(preset: v), forKey: .data)
        case .setLyricOffset(let v): try c.encode("setLyricOffset", forKey: .type); try c.encode(Offset(ms: v), forKey: .data)
        case .setLoop(let v): try c.encode("setLoop", forKey: .type); try c.encode(v, forKey: .data)
        case .deviceStatus(let b): try c.encode("deviceStatus", forKey: .type); try c.encode(Status(battery: b), forKey: .data)
        case .ping: try c.encode("ping", forKey: .type)
        case .endParty: try c.encode("endParty", forKey: .type)
        case .setMode(let m): try c.encode("setMode", forKey: .type); try c.encode(Quiz.Mode(mode: m), forKey: .data)
        case .quizStart(let v): try c.encode("quizStart", forKey: .type); try c.encode(v, forKey: .data)
        case .quizResume: try c.encode("quizResume", forKey: .type); try c.encode(Quiz.Empty(), forKey: .data)
        case .quizChooseTheme(let id): try c.encode("quizChooseTheme", forKey: .type); try c.encode(Quiz.Theme(themeID: id), forKey: .data)
        case .quizGuess(let v): try c.encode("quizGuess", forKey: .type); try c.encode(v, forKey: .data)
        case .quizEditWord(let v): try c.encode("quizEditWord", forKey: .type); try c.encode(v, forKey: .data)
        case .quizResing(let p): try c.encode("quizResing", forKey: .type); try c.encode(Quiz.Player(playerID: p), forKey: .data)
        case .quizLock(let p): try c.encode("quizLock", forKey: .type); try c.encode(Quiz.Player(playerID: p), forKey: .data)
        case .quizJoker(let v): try c.encode("quizJoker", forKey: .type); try c.encode(v, forKey: .data)
        case .quizFinale(let play): try c.encode("quizFinale", forKey: .type); try c.encode(Quiz.Finale(play: play), forKey: .data)
        case .quizOverride(let v): try c.encode("quizOverride", forKey: .type); try c.encode(v, forKey: .data)
        case .quizControl(let v): try c.encode("quizControl", forKey: .type); try c.encode(Quiz.Control(command: v), forKey: .data)
        case .quizClaim(let id): try c.encode("quizClaim", forKey: .type); try c.encode(Quiz.Claim(playerID: id), forKey: .data)
        case .quizVoice(let v): try c.encode("quizVoice", forKey: .type); try c.encode(Quiz.Voice(volume: v), forKey: .data)
        case .showStart(let v): try c.encode("showStart", forKey: .type); try c.encode(v, forKey: .data)
        case .showResume: try c.encode("showResume", forKey: .type); try c.encode(Quiz.Empty(), forKey: .data)
        case .showJoin(let v): try c.encode("showJoin", forKey: .type); try c.encode(v, forKey: .data)
        case .showLeave(let id): try c.encode("showLeave", forKey: .type); try c.encode(Quiz.Claim(playerID: id), forKey: .data)
        case .showTeam(let v): try c.encode("showTeam", forKey: .type); try c.encode(v, forKey: .data)
        case .showAnswer(let v): try c.encode("showAnswer", forKey: .type); try c.encode(v, forKey: .data)
        case .showBuzz(let v): try c.encode("showBuzz", forKey: .type); try c.encode(v, forKey: .data)
        case .showJudge(let r): try c.encode("showJudge", forKey: .type); try c.encode(Show.Judge(right: r), forKey: .data)
        case .showSing(let v): try c.encode("showSing", forKey: .type); try c.encode(v, forKey: .data)
        case .showControl(let v): try c.encode("showControl", forKey: .type); try c.encode(Show.Control(command: v), forKey: .data)
        case .showProgram(let v): try c.encode("showProgram", forKey: .type); try c.encode(v, forKey: .data)
        }
    }
}

public struct MicSource: Codable, Sendable, Hashable, Identifiable {
    /// "input-<channel>" for the Mac's inputs, "phone-<padID>" for devices.
    public var id: String
    public var name: String
    /// "input" or "phone".
    public var kind: String
    public var padID: String?
    public var gain: Double
    public var muted: Bool
    /// This voice's color on the TV pitch guide, so the device can show it too.
    public var colorHex: String?

    public init(id: String, name: String, kind: String, padID: String? = nil, gain: Double = 1, muted: Bool = false, colorHex: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.padID = padID
        self.gain = gain
        self.muted = muted
        self.colorHex = colorHex
    }
}

public struct MicStatus: Codable, Sendable, Hashable {
    public enum State: String, Codable, Sendable { case off, needsPermission, denied, silent, running, failed }
    public var state: State
    public var deviceName: String?
    public var level: Float
    public var message: String?

    public init(state: State, deviceName: String? = nil, level: Float = 0, message: String? = nil) {
        self.state = state
        self.deviceName = deviceName
        self.level = level
        self.message = message
    }
}

/// What a host may correct on a song of the library.
public struct SongInfo: Codable, Sendable, Hashable {
    public var title: String
    public var artist: String
    public var album: String?
    public var year: Int?
    public var genre: String?

    public init(title: String, artist: String, album: String? = nil, year: Int? = nil, genre: String? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.genre = genre
    }
}

/// One look at everything before the party: the speakers, the TV and every mic.
public struct SoundCheck: Codable, Sendable, Hashable {
    public struct Mic: Codable, Sendable, Hashable, Identifiable {
        /// The mic source id ("input-0", "phone-<padID>").
        public var id: String
        public var name: String
        /// Someone was heard speaking into it.
        public var heard: Bool
        /// The loudest moment, 0 to 1.
        public var level: Float
        /// Why it cannot work, when the Mac knows.
        public var problem: String?

        public init(id: String, name: String, heard: Bool, level: Float, problem: String? = nil) {
            self.id = id
            self.name = name
            self.heard = heard
            self.level = level
            self.problem = problem
        }
    }
    public var outputName: String?
    /// "hdmi", "bluetooth", "airplay", "usb", "builtin" or "other".
    public var outputKind: String?
    public var musicVolume: Double
    public var tvOn: Bool
    public var mics: [Mic]

    public init(outputName: String?, outputKind: String?, musicVolume: Double, tvOn: Bool, mics: [Mic]) {
        self.outputName = outputName
        self.outputKind = outputKind
        self.musicVolume = musicVolume
        self.tvOn = tvOn
        self.mics = mics
    }
}
