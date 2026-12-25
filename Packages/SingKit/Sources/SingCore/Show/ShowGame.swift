import Foundation

/// A game or an evening in progress, with everything needed to pick it up later. The host drives it in time.
public struct ShowGame: Codable, Sendable {
    public var setup: ShowSetup
    public let settings: ShowSettings
    /// What screens see, answers and engines aside.
    public var state: ShowState
    public var relay: RelayEngine?
    public var blind: BlindEngine?
    public var evening: EveningEngine?
    /// Songs sung in this game, not to be picked again.
    public var sungSongs: [SongID] = []
    /// Points of the game on stage, by player.
    public var points: [String: Int] = [:]
    /// Players who took part in it, the others leaving their team's average alone.
    public var played: Set<String> = []
    /// Relay turns already looked at.
    public var judged: Set<Int> = []
    public var rng: SeededRandom

    public init(setup: ShowSetup, settings: ShowSettings) {
        var rng = SeededRandom(seed: setup.seed ?? UInt64.random(in: 1...UInt64.max))
        var players = setup.players
        var ids = Set<String>()
        for i in players.indices where !ids.insert(players[i].id).inserted { players[i].id = UUID().uuidString; ids.insert(players[i].id) }
        for (i, c) in SingerColors.assign(players.map(\.colorHex)).enumerated() { players[i].colorHex = c }
        let teams = Array(setup.teams.prefix(4))
        players = ShowTeams.deal(players, teams: teams.count >= 2 ? teams : [], rng: &rng)
        let first: ShowSegmentKind = switch setup.kind {
        case .relay: .relay
        case .battle: .battle
        case .blind, .evening: .blind
        }
        self.setup = setup
        self.settings = settings
        self.rng = rng
        state = ShowState(kind: setup.kind, segment: first, players: players, teams: teams.count >= 2 ? teams : [])
    }

    public var over: Bool { state.phase == .gameOver }

    public mutating func setPhase(_ p: ShowPhase, seconds: Double? = nil, now: Date = .now) {
        state.phase = p
        state.phaseStartedAt = now
        state.timerEndsAt = seconds.map { now.addingTimeInterval($0) }
    }

    // MARK: Players

    /// A device takes a player: the one it names, its singer's, or a new one when newcomers are welcome.
    public mutating func join(_ j: ClientMessage.Show.Join, pad: String, singer: Singer?) -> String? {
        if let id = j.playerID, let i = state.players.firstIndex(where: { $0.id == id }) {
            guard state.players[i].padID == nil || state.players[i].padID == pad || state.phase == .lobby else { return nil }
            state.players[i].padID = pad
            return id
        }
        if let s = singer, let i = state.players.firstIndex(where: { $0.singerID == s.id }) {
            state.players[i].padID = pad
            return state.players[i].id
        }
        guard newcomersWelcome, state.players.count < 20, let name = singer?.name ?? j.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        let color = SingerColors.assign(state.players.map(\.colorHex) + [singer?.colorHex]).last!
        var p = ShowPlayer(name: String(name.prefix(24)), emoji: singer?.emoji, colorHex: color, singerID: singer?.id, padID: pad, teamID: j.teamID)
        p = ShowTeams.deal(state.players + [p], teams: state.teams, rng: &rng).last!
        state.players.append(p)
        blind?.add(p.id)
        return p.id
    }

    public var newcomersWelcome: Bool { state.phase == .lobby || (state.segment == .blind && !over) || state.phase == .scoreboard }

    public mutating func leave(_ id: String) {
        guard let i = state.players.firstIndex(where: { $0.id == id }) else { return }
        if state.phase == .lobby, state.players.count > 1 { state.players.remove(at: i) } else { state.players[i].padID = nil }
    }

    // MARK: Rankings

    public mutating func setPoints(_ p: [String: Int], played who: Set<String>? = nil) {
        points = p
        if let who { played = who }
        state.ranking = ShowTeams.ranking(state.players.filter { played.isEmpty || played.contains($0.id) }, points: p)
        state.teamRanking = ShowTeams.teamRanking(state.teams, players: state.players, points: p, counting: played.isEmpty ? nil : played)
    }

    public mutating func startSegment(_ s: ShowSegment) {
        state.segment = s.kind
        state.song = nil
        state.relay = nil
        state.battle = nil
        state.singers = []
        relay = nil
        blind = nil
        points = [:]
        played = []
        judged = []
        setPoints([:])
    }

    /// A solo is sung by whoever of the team has sung the least tonight, among those who can be heard.
    public mutating func soloist(team: String?, able: Set<String>) -> ShowPlayer? {
        let members = state.players.filter { team == nil || $0.teamID == team }
        let pool = members.contains { able.contains($0.id) } ? members.filter { able.contains($0.id) } : members
        let fresh = pool.filter { evening?.sung.contains($0.id) != true }
        return (fresh.isEmpty ? pool : fresh).randomElement(using: &rng)
    }

    // MARK: Suspending

    public mutating func suspend() {
        state.suspended = true
        state.paused = false
        state.phase = .suspended
        state.timerEndsAt = nil
        state.song = nil
        relay = nil
        blind?.restart()
    }

    public mutating func resume() {
        state.suspended = false
        state.paused = false
    }

    /// What leaves the Mac.
    public func screen(relayTime: TimeInterval, elapsed: Double) -> ShowState {
        var s = state
        if let relay { s.relay = relay.state(at: relayTime) }
        if state.segment == .blind, let blind, [.question, .buzzed, .reveal, .singOffer, .singNext].contains(state.phase) {
            var b = blind.state(elapsed: elapsed)
            // What the singer sings, and what was expected, are kept beside the rules.
            b?.words = state.blind?.words
            b?.expected = state.blind?.expected
            if state.phase == .singNext { b?.line = state.blind?.line }
            s.blind = b
        } else {
            s.blind = nil
        }
        if let evening { s.evening = evening.state(players: state.players, ceremony: state.phase == .ceremony || state.phase == .gameOver) }
        return s
    }
}
