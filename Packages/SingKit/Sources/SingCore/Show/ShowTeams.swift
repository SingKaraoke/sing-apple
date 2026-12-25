import Foundation

/// Teams and rankings, the same for every game.
public enum ShowTeams {
    /// Deals the players without a team at random, so sizes never differ by more than what hand-made teams impose.
    public static func deal(_ players: [ShowPlayer], teams: [ShowTeam], rng: inout SeededRandom) -> [ShowPlayer] {
        guard !teams.isEmpty else { return players.map { var p = $0; p.teamID = nil; return p } }
        var out = players
        for i in out.indices where !teams.contains(where: { $0.id == out[i].teamID }) { out[i].teamID = nil }
        for i in out.indices.filter({ out[$0].teamID == nil }).shuffled(using: &rng) {
            let sizes = teams.map { t in out.count { $0.teamID == t.id } }
            let least = sizes.min() ?? 0
            let free = teams.indices.filter { sizes[$0] == least }
            out[i].teamID = teams[free[Int(rng.next() % UInt64(free.count))]].id
        }
        return out
    }

    /// A team's score is the average of its members, so uneven teams stay fair. `counting` leaves out who did not play.
    public static func score(_ team: ShowTeam, players: [ShowPlayer], points: [String: Int], counting: Set<String>? = nil) -> Int {
        let members = players.filter { $0.teamID == team.id && (counting?.contains($0.id) ?? true) }
        guard !members.isEmpty else { return 0 }
        return Int((Double(members.reduce(0) { $0 + (points[$1.id] ?? 0) }) / Double(members.count)).rounded())
    }

    public static func rank(_ rows: [(id: String, name: String, colorHex: String, points: Int)]) -> [ShowRank] {
        // Equal points keep the order they came in, so a live ranking does not flicker.
        let sorted = rows.enumerated().sorted { ($1.element.points, $0.offset) < ($0.element.points, $1.offset) }.map(\.element)
        var out: [ShowRank] = []
        for (i, r) in sorted.enumerated() {
            let place = out.last.map { $0.points == r.points ? $0.place : i + 1 } ?? 1
            out.append(ShowRank(id: r.id, name: r.name, colorHex: r.colorHex, points: r.points, place: place))
        }
        return out
    }

    public static func ranking(_ players: [ShowPlayer], points: [String: Int]) -> [ShowRank] {
        rank(players.map { ($0.id, $0.name, $0.colorHex, points[$0.id] ?? 0) })
    }

    public static func teamRanking(_ teams: [ShowTeam], players: [ShowPlayer], points: [String: Int], counting: Set<String>? = nil) -> [ShowRank] {
        rank(teams.map { ($0.id, $0.name, $0.colorHex, score($0, players: players, points: points, counting: counting)) })
    }
}
