import Foundation

/// One singer's points in a battle: 10,000 spread over every second of melody they have to sing, won as it goes by.
public struct BattleMeter: Codable, Sendable, Hashable {
    public static let maximum = 10_000.0
    /// Seconds of melody in the whole part.
    public private(set) var total: Double
    public private(set) var gained = 0.0
    public private(set) var lastTime: Double?
    /// Seconds of melody gone by and seconds with a voice on them, for the "best singer" trophy.
    public private(set) var passed = 0.0
    /// The moments that count; nil is the whole song.
    var part: [ClosedRange<Double>]?

    public init(track: PitchTrack?, lyrics: Lyrics?, voice: String?) {
        let ranges = lyrics.flatMap { Self.part(voice, in: $0) }
        part = ranges
        let windows = track.flatMap { t in t.notes.isEmpty ? nil : t.notes.map { $0.start...max($0.start, $0.end) } }
            ?? lyrics?.lines.map { $0.start...max($0.start, $0.end) } ?? []
        total = windows.filter { w in ranges.map { r in r.contains { $0.contains((w.lowerBound + w.upperBound) / 2) } } ?? true }
            .reduce(0) { $0 + $1.upperBound - $1.lowerBound }
    }

    /// When a duet part sings, lines for everyone included.
    static func part(_ voice: String?, in lyrics: Lyrics) -> [ClosedRange<Double>]? {
        guard let voice, lyrics.isDuet else { return nil }
        let groups = Set(lyrics.agents.filter(\.isGroup).map(\.id))
        return lyrics.lines.filter { $0.agent == nil || $0.agent == voice || groups.contains($0.agent ?? "") }.map { ($0.start - 0.2)...max($0.start, $0.end + 0.2) }
    }

    public var points: Int { total > 0 ? Int(min(Self.maximum, gained / total * Self.maximum).rounded()) : 0 }
    /// 0 to 100, over what has been sung so far.
    public var accuracy: Int { passed > 0 ? Int((min(1, gained / passed) * 100).rounded()) : 0 }

    /// One moment of the song: `sung` is in the song's own key, nil when this mic is quiet.
    public mutating func add(time: Double, sung: Float?, track: PitchTrack?, lyrics: Lyrics?, tolerance: Float) {
        defer { lastTime = time }
        guard let last = lastTime, time > last else { return }
        // A stall of the Mac or a jump in the song never gives (or takes) more than a tenth of a second.
        let dt = min(0.1, time - last)
        if let part, !part.contains(where: { $0.contains(time) }) { return }
        if let track, !track.notes.isEmpty {
            guard let note = track.note(at: time) else { return }
            passed += dt
            guard let sung else { return }
            let target = note.midi(at: time)
            let off = abs(PitchTrack.foldOctave(sung, toward: target) - target)
            gained += dt * (off < tolerance ? 1 : off < tolerance * 2 ? 0.5 : 0.1)
        } else {
            guard let lyrics, lyrics.lines.contains(where: { time >= $0.start && time <= $0.end }) else { return }
            passed += dt
            if sung != nil { gained += dt * 0.7 }
        }
    }
}

public enum BattleParts {
    /// Duet songs: each team takes a part, or each player in turn without teams. Empty for other songs.
    public static func assign(_ players: [ShowPlayer], teams: [ShowTeam], lyrics: Lyrics?) -> [String: String] {
        guard let lyrics, lyrics.isDuet else { return [:] }
        let groups = Set(lyrics.agents.filter(\.isGroup).map(\.id))
        var voices: [String] = []
        for a in lyrics.lines.compactMap(\.agent) where !groups.contains(a) && !voices.contains(a) { voices.append(a) }
        guard voices.count >= 2 else { return [:] }
        return Dictionary(uniqueKeysWithValues: players.enumerated().map { i, p in
            let side = teams.firstIndex { $0.id == p.teamID } ?? i
            return (p.id, voices[side % voices.count])
        })
    }
}
