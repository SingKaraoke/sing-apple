import Foundation

/// Builds the programme of an evening. Pure and seeded.
public enum ShowProgram {
    /// Minutes each segment takes, title and scoreboard included.
    public static func minutes(_ k: ShowSegmentKind) -> Int {
        switch k {
        case .battle, .relay: 6
        case .blind: 7
        case .ensemble: 9
        case .solo: 5
        }
    }

    /// One solo per team, a relay when not everybody has a mic of their own (so everyone sings), games in turn
    /// for the rest of the time, never the same twice in a row, and a battle to finish when mics allow.
    public static func build(minutes target: Int, teams: [ShowTeam], available: Set<ShowSegmentKind>, everyoneHasMic: Bool, rng: inout SeededRandom) -> [ShowSegment] {
        let finale: ShowSegmentKind = available.contains(.battle) ? .battle : available.contains(.relay) ? .relay : .blind
        var left = target - minutes(finale)
        var solos: [ShowSegment] = []
        if available.contains(.solo) {
            solos = teams.shuffled(using: &rng).map { ShowSegment(id: "", kind: .solo, teamID: $0.id) }
            left -= solos.count * minutes(.solo)
        }
        var games: [ShowSegmentKind] = []
        if available.contains(.relay), finale != .relay, !everyoneHasMic || finale != .battle { games.append(.relay); left -= minutes(.relay) }
        var cycle = [ShowSegmentKind.blind, .relay, .ensemble, .battle].filter(available.contains)
        while !cycle.isEmpty, let k = cycle.first(where: { minutes($0) <= left + 3 }) {
            games.append(k)
            left -= minutes(k)
            cycle.removeAll { $0 == k }
            cycle.append(k)
        }
        if games.isEmpty, available.contains(.blind) { games = [.blind] }
        // The blind test opens: nobody has to sing yet.
        if let b = games.firstIndex(of: .blind) { games.swapAt(0, b) }

        var out: [ShowSegment] = []
        var waiting = games.map { ShowSegment(id: "", kind: $0) }
        let each = Double(waiting.count + 1) / Double(solos.count + 1)
        var next = each
        while !waiting.isEmpty || !solos.isEmpty {
            let last = out.last?.kind
            if !solos.isEmpty, last != .solo || waiting.isEmpty, waiting.isEmpty || Double(games.count - waiting.count) >= next {
                out.append(solos.removeFirst())
                next += each
                continue
            }
            guard !waiting.isEmpty else { continue }
            let i = waiting.firstIndex { $0.kind != last } ?? 0
            out.append(waiting.remove(at: i))
        }
        out.append(ShowSegment(id: "", kind: finale, finale: true))
        // Two of a kind side by side trade places with a neighbour that breaks them apart.
        for i in out.indices.dropFirst().dropLast() where out[i].kind == out[i - 1].kind || out[i].kind == out[i + 1].kind {
            if let j = out.indices.dropLast().first(where: { j in j != i && fits(swapped(out, i, j), i) && fits(swapped(out, i, j), j) }) { out.swapAt(i, j) }
        }
        for i in out.indices { out[i].id = "s\(i + 1)" }
        return out
    }

    private static func swapped(_ l: [ShowSegment], _ i: Int, _ j: Int) -> [ShowSegment] { var o = l; o.swapAt(i, j); return o }
    private static func fits(_ l: [ShowSegment], _ i: Int) -> Bool {
        (i == 0 || l[i - 1].kind != l[i].kind) && (i + 1 >= l.count || l[i + 1].kind != l[i].kind)
    }
}

/// The evening: its programme, the common scoreboard in show points and the trophies.
public struct EveningEngine: Codable, Sendable {
    struct Voice: Codable, Sendable, Hashable { var sum = 0.0; var count = 0; var mean: Double { count > 0 ? sum / Double(count) : 0 } }

    public private(set) var segments: [ShowSegment]
    public private(set) var index = 0
    public private(set) var teams: [ShowTeam]
    public private(set) var points: [String: Int] = [:]
    public private(set) var gained: [String: Int] = [:]
    /// Who has sung at least once tonight.
    public private(set) var sung: Set<String> = []
    var voices: [String: Voice] = [:]
    var chain = 0
    var fastest: Double?
    var fastestID: String?
    let settings: ShowSettings
    var counter: Int

    public init(segments: [ShowSegment], teams: [ShowTeam], settings: ShowSettings) {
        self.segments = segments
        self.teams = teams
        self.settings = settings
        counter = segments.count
        markFinale()
    }

    public var current: ShowSegment? { segments.indices.contains(index) ? segments[index] : nil }
    public var over: Bool { index >= segments.count }

    private mutating func markFinale() {
        for i in segments.indices where !segments[i].done { segments[i].finale = i == segments.count - 1 }
    }

    // MARK: Host edits, only on what has not started

    private func upcoming(_ id: String, playing: Bool) -> Int? {
        segments.firstIndex { $0.id == id }.flatMap { $0 > index || ($0 == index && !playing) ? $0 : nil }
    }

    /// `playing`: the current segment is on stage and stays where it is.
    @discardableResult
    public mutating func move(_ id: String, to target: Int, playing: Bool) -> Bool {
        guard let i = upcoming(id, playing: playing) else { return false }
        let s = segments.remove(at: i)
        segments.insert(s, at: max(index + (playing ? 1 : 0), min(target, segments.count)))
        markFinale()
        return true
    }

    @discardableResult
    public mutating func remove(_ id: String, playing: Bool) -> Bool {
        guard let i = upcoming(id, playing: playing), segments.count - index > 1 else { return false }
        segments.remove(at: i)
        markFinale()
        return true
    }

    @discardableResult
    public mutating func replace(_ id: String, with kind: ShowSegmentKind, playing: Bool) -> Bool {
        guard let i = upcoming(id, playing: playing) else { return false }
        segments[i].kind = kind
        // A solo goes to the team that has had the fewest.
        segments[i].teamID = kind != .solo ? nil : teams.min { a, b in soloCount(a.id, except: i) < soloCount(b.id, except: i) }?.id
        return true
    }

    @discardableResult
    public mutating func add(_ kind: ShowSegmentKind) -> Bool {
        guard !over else { return false }
        counter += 1
        let i = max(index + 1, segments.count - 1)
        segments.insert(ShowSegment(id: "s\(counter)", kind: kind), at: min(i, segments.count))
        if kind == .solo { segments[min(i, segments.count - 1)].teamID = teams.min { soloCount($0.id, except: -1) < soloCount($1.id, except: -1) }?.id }
        markFinale()
        return true
    }

    private func soloCount(_ team: String, except i: Int) -> Int { segments.indices.count { $0 != i && segments[$0].kind == .solo && segments[$0].teamID == team } }

    // MARK: Results

    /// Show points for a segment, by the rank its teams took; equal teams share the better place. The finale counts double.
    public static func award(_ ranking: [ShowRank], rankPoints: [Int], double: Bool) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: ranking.map { r in
            // A team that scored nothing gets nothing, whatever its place.
            (r.id, r.points > 0 ? (rankPoints.indices.contains(r.place - 1) ? rankPoints[r.place - 1] : 0) * (double ? 2 : 1) : 0)
        })
    }

    public mutating func heard(_ player: String, accuracy: Double, weight: Int = 1) {
        sung.insert(player)
        guard weight > 0 else { return }
        voices[player, default: Voice()].sum += accuracy * Double(weight)
        voices[player, default: Voice()].count += weight
    }

    public mutating func heardChain(_ n: Int) { chain = max(chain, n) }

    public mutating func heardFastest(_ player: String, seconds: Double) {
        if seconds < fastest ?? .infinity { fastest = seconds; fastestID = player }
    }

    /// A solo is one team's moment: it earns by its own score rather than against the others.
    public func soloPoints(score: Int) -> Int {
        let most = Double(settings.rankPoints.first ?? 10)
        return Int((most * Double(max(0, min(100, score))) / 100).rounded())
    }

    /// Closes the segment on stage and moves on to the next.
    public mutating func close(ranking: [ShowRank]) {
        guard let s = current else { return }
        if s.kind == .solo, let team = s.teamID {
            let score = ranking.first { $0.id == team }?.points ?? 0
            gained = [team: soloPoints(score: score) * (s.finale && settings.finaleDouble ? 2 : 1)]
        } else {
            gained = Self.award(ranking, rankPoints: settings.rankPoints, double: s.finale && settings.finaleDouble)
        }
        for (t, p) in gained { points[t, default: 0] += p }
        segments[index].done = true
        index += 1
    }

    public mutating func skip() {
        guard segments.indices.contains(index) else { return }
        segments[index].done = true
        segments[index].skipped = true
        gained = [:]
        index += 1
    }

    /// Someone has not sung and the last segment would not make them: a relay goes in before the finale.
    public mutating func makeEveryoneSing(_ players: [String], finaleSingsAll: Bool, relay: Bool) {
        guard relay, segments.count - index == 1, !finaleSingsAll, players.contains(where: { !sung.contains($0) }), current?.kind != .relay else { return }
        counter += 1
        segments.insert(ShowSegment(id: "s\(counter)", kind: .relay), at: index)
        markFinale()
    }

    public var board: [ShowRank] { ShowTeams.rank(teams.map { ($0.id, $0.name, $0.colorHex, points[$0.id] ?? 0) }) }

    public func trophies(_ players: [ShowPlayer]) -> [ShowTrophy] {
        var out: [ShowTrophy] = []
        if let best = voices.filter({ $0.value.mean > 0 }).max(by: { ($0.value.mean, $1.key) < ($1.value.mean, $0.key) }), let p = players.first(where: { $0.id == best.key }) {
            out.append(ShowTrophy(kind: "singer", name: p.name, colorHex: p.colorHex, value: Int(best.value.mean.rounded())))
        }
        if chain > 1 { out.append(ShowTrophy(kind: "chain", name: "", colorHex: "#FFC145", value: chain)) }
        if let f = fastest, let p = players.first(where: { $0.id == fastestID }) {
            out.append(ShowTrophy(kind: "fastest", name: p.name, colorHex: p.colorHex, value: Int((f * 1000).rounded())))
        }
        return out
    }

    public func state(players: [ShowPlayer], ceremony: Bool = false) -> ShowEveningState {
        ShowEveningState(segments: segments, index: index, board: board, gained: gained, trophies: ceremony ? trophies(players) : nil)
    }
}
