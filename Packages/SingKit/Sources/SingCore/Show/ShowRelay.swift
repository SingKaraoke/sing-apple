import Foundation

/// How well one passage was sung: 0 to 1 each.
public struct TurnMeasure: Codable, Sendable, Hashable {
    /// Share of the notes' time with a voice on it.
    public var coverage: Double
    /// Share of that voice on the right note.
    public var pitch: Double

    public init(coverage: Double, pitch: Double) {
        self.coverage = coverage
        self.pitch = pitch
    }

    public var quality: Double { 0.4 * coverage + 0.6 * pitch }

    /// Coverage and pitch a turn needs.
    public static func threshold(_ difficulty: String) -> (coverage: Double, pitch: Double) {
        switch difficulty {
        case "easy": (0.35, 0.25)
        case "hard": (0.65, 0.6)
        default: (0.5, 0.4)
        }
    }

    public func passes(_ difficulty: String) -> Bool {
        let t = Self.threshold(difficulty)
        return coverage >= t.coverage && pitch >= t.pitch
    }
}

extension ScoreKeeper {
    /// What this mic did between two song times. Without a melody there, only the presence of a voice is judged.
    public func measure(track: PitchTrack?, from start: TimeInterval, to end: TimeInterval, tolerance: Float) -> TurnMeasure {
        let heard = frames(from: start, to: end)
        guard !heard.isEmpty else { return TurnMeasure(coverage: 0, pitch: 0) }
        let onNotes = track.map { t in heard.compactMap { f in t.note(at: f.time).map { (f, $0) } } } ?? []
        // A few frames of melody say nothing: a spoken or barely analysed line counts as sung when a voice is there.
        guard onNotes.count >= 8 else {
            let voiced = Double(heard.count { $0.midi != nil }) / Double(heard.count)
            return TurnMeasure(coverage: min(1, voiced / 0.6), pitch: voiced > 0.2 ? 0.7 : 0)
        }
        let voiced = onNotes.filter { $0.0.midi != nil }
        let hits = voiced.count { f, n in
            let target = n.midi(at: f.time)
            return abs(PitchTrack.foldOctave(f.midi!, toward: target) - target) < tolerance
        }
        return TurnMeasure(coverage: Double(voiced.count) / Double(onNotes.count),
                           pitch: voiced.isEmpty ? 0 : Double(hits) / Double(voiced.count))
    }
}

/// Consecutive whole lines sung by the same person.
public struct RelaySection: Codable, Sendable, Hashable {
    public var firstLine: Int
    public var lastLine: Int
    public var start: TimeInterval
    public var end: TimeInterval

    public init(firstLine: Int, lastLine: Int, start: TimeInterval, end: TimeInterval) {
        self.firstLine = firstLine
        self.lastLine = lastLine
        self.start = start
        self.end = end
    }

    public var lines: Int { lastLine - firstLine + 1 }
}

/// The rules of the relay. Pure and seeded: the host tells it the time and what the mics heard.
public struct RelayEngine: Codable, Sendable {
    enum Slot: Codable, Sendable, Hashable { case solo(stage: Int), all, duel }

    public private(set) var sections: [RelaySection]
    public private(set) var players: [String]
    public private(set) var turns: [ShowTurn] = []
    public private(set) var results: [ShowTurnResult] = []
    public private(set) var out: [String] = []
    public private(set) var lives: Int
    public let maxLives: Int
    public private(set) var chain = 0
    public private(set) var bestChain = 0
    public private(set) var points: [String: Int] = [:]
    public private(set) var linesSung: [String: Int] = [:]
    public let elimination: Bool
    public let difficulty: String
    public let announceSeconds: Double
    var slots: [Slot]
    /// How many leave at the end of each stage of an elimination.
    var drops: [Int]
    var stageOrder: [String] = []
    var stageQuality: [String: [Double]] = [:]
    var duelQuality: [String: [Double]] = [:]
    var rng: SeededRandom

    /// nil when the song has too few lines, or too few for an elimination with this many singers.
    public init?(lyrics: Lyrics, players: [String], settings: ShowSettings, elimination: Bool, seed: UInt64) {
        var rng = SeededRandom(seed: seed)
        // Many singers in an elimination need many turns: one line each.
        let longest = elimination && players.count > 6 ? settings.relayMinLines : settings.relayMaxLines
        sections = Self.cut(lyrics, lines: settings.relayMinLines...max(settings.relayMinLines, longest), paired: players.count == 2, rng: &rng)
        guard sections.count >= 2, !players.isEmpty else { return nil }
        self.players = players
        self.elimination = elimination
        difficulty = settings.difficulty
        announceSeconds = settings.relayAnnounceSeconds
        lives = settings.relayLives
        maxLives = settings.relayLives
        if elimination {
            guard players.count >= 3, let plan = Self.stages(players: players.count, sections: sections.count) else { return nil }
            slots = plan.slots
            drops = plan.drops
        } else {
            slots = Array(repeating: .solo(stage: 0), count: sections.count)
            drops = []
        }
        self.rng = rng
    }

    // MARK: Planning

    /// Whole lines in groups; a line that starts before the last one ends stays with it.
    /// `paired`: two singers can only alternate, so passages come two by two of the same length.
    static func cut(_ lyrics: Lyrics, lines range: ClosedRange<Int>, paired: Bool = false, rng: inout SeededRandom) -> [RelaySection] {
        let usable = lyrics.lines.indices.filter { !lyrics.lines[$0].text.trimmingCharacters(in: .whitespaces).isEmpty && lyrics.lines[$0].end > lyrics.lines[$0].start }
        var out: [RelaySection] = []
        var i = 0
        while i < usable.count {
            let want = paired && out.count % 2 == 1 ? min(range.upperBound, out.last!.lines) : range.lowerBound + Int(rng.next() % UInt64(range.count))
            var j = i, count = 1
            var end = lyrics.lines[usable[i]].end
            while j + 1 < usable.count {
                let next = lyrics.lines[usable[j + 1]]
                let overlaps = next.start < end - 0.25
                // A long instrumental break is a natural place to change hands.
                guard overlaps || (count < want && next.start - end < 6) else { break }
                j += 1
                count += 1
                end = max(end, next.end)
            }
            out.append(RelaySection(firstLine: usable[i], lastLine: usable[j], start: lyrics.lines[usable[i]].start, end: end))
            i = j + 1
        }
        return out
    }

    /// Elimination: stages where everyone left sings as often, a line together after each, and a duel to the end.
    static func stages(players n: Int, sections: Int) -> (slots: [Slot], drops: [Int])? {
        for drop in 1...max(1, n - 2) {
            var sizes: [Int] = [], drops: [Int] = []
            var left = n
            while left > 2 {
                let d = min(drop, left - 2)
                sizes.append(left)
                drops.append(d)
                left -= d
            }
            func length(_ each: Int) -> Int { sizes.reduce(0) { $0 + $1 * each + 1 } }
            guard length(1) + 2 <= sections else { continue }
            var each = 1
            while Double(length(each + 1)) <= Double(sections) * 0.7 { each += 1 }
            var slots: [Slot] = []
            for (s, size) in sizes.enumerated() {
                slots += Array(repeating: .solo(stage: s), count: size * each)
                slots.append(.all)
            }
            slots += Array(repeating: .duel, count: sections - slots.count)
            return (slots, drops)
        }
        return nil
    }

    // MARK: Turns

    public var current: ShowTurn? { turns.last }
    public var alive: [String] { players.filter { !out.contains($0) } }
    /// The section waiting for a singer.
    public var nextIndex: Int? { turns.count < sections.count ? turns.count : nil }

    /// When the next singer is told: some seconds before their line, during the previous line when there is no gap.
    public var announceAt: TimeInterval? {
        guard let i = nextIndex else { return nil }
        guard i > 0 else { return -.infinity }
        // Who is left must be known before the next stage is drawn.
        if elimination, slots[i - 1] == .all, !judgedAll { return .infinity }
        return max(sections[i - 1].start + 0.2, sections[i].start - announceSeconds)
    }

    public var over: Bool { lives <= 0 || (turns.count == sections.count && judgedAll) }
    var judgedAll: Bool {
        let judged = Set(results.map(\.index)).union(skipped)
        return turns.allSatisfy { $0.kind == "all" || judged.contains($0.index) }
    }
    var skipped: Set<Int> = []

    /// Draws who sings the next section among those whose mic works.
    public mutating func draw(available: Set<String>) -> ShowTurn? {
        guard lives > 0, let i = nextIndex else { return nil }
        let present = alive.filter(available.contains)
        let pool = present.isEmpty ? alive : present
        let ids: [String], kind: String
        switch slots[i] {
        case .all:
            (ids, kind) = (alive, "all")
        case .duel:
            (ids, kind) = (alive, "duel")
        case .solo(let stage):
            ids = [elimination ? drawStage(pool, first: i == 0 || slots[i - 1] != .solo(stage: stage), after: i) : drawFree(pool, left: sections.count - i)]
            kind = "solo"
        }
        let s = sections[i]
        let turn = ShowTurn(index: i, playerIDs: ids, startMs: Int(s.start * 1000), endMs: Int(s.end * 1000), kind: kind)
        turns.append(turn)
        if kind == "solo" { linesSung[ids[0], default: 0] += s.lines }
        return turn
    }

    private var lastSolo: String? { turns.last.flatMap { $0.kind == "solo" ? $0.playerIDs.first : nil } }

    /// Never twice in a row, among those who sang the least. A little slack keeps the draw a surprise,
    /// except when there is just enough left for everyone to sing once.
    private mutating func drawFree(_ pool: [String], left: Int) -> String {
        let others = pool.count > 1 ? pool.filter { $0 != lastSolo } : pool
        let never = others.filter { linesSung[$0] == nil }
        if !never.isEmpty, left <= never.count + 1 { return pick(never) }
        let least = others.map { linesSung[$0] ?? 0 }.min() ?? 0
        return pick(others.filter { (linesSung[$0] ?? 0) <= least + 1 })
    }

    private mutating func drawStage(_ pool: [String], first: Bool, after i: Int) -> String {
        if first { stageOrder = [] }
        if stageOrder.isEmpty {
            stageOrder = alive.shuffled(using: &rng)
            if stageOrder.count > 1, stageOrder[0] == lastSolo { stageOrder.append(stageOrder.removeFirst()) }
        }
        let k = stageOrder.firstIndex(where: pool.contains) ?? 0
        return stageOrder.remove(at: k)
    }

    private mutating func pick(_ list: [String]) -> String { list[Int(rng.next() % UInt64(list.count))] }

    /// The announced singer lost their mic before their line: someone else takes it.
    public mutating func redraw(available: Set<String>) -> ShowTurn? {
        guard let t = turns.last, t.kind == "solo", !results.contains(where: { $0.index == t.index }) else { return nil }
        turns.removeLast()
        if let id = t.playerIDs.first {
            linesSung[id, default: 0] -= sections[t.index].lines
            if linesSung[id] ?? 0 <= 0 { linesSung[id] = nil }
            if elimination { stageOrder.append(id) }
        }
        return draw(available: available.subtracting(t.playerIDs))
    }

    /// A turn nobody can be judged on (the mic dropped, the song was skipped).
    public mutating func void(_ index: Int) { skipped.insert(index) }

    /// Closes a turn with what each of its singers did. Returns who left the game, if anyone.
    @discardableResult
    public mutating func judge(_ index: Int, _ measures: [String: TurnMeasure]) -> [String] {
        guard let t = turns.first(where: { $0.index == index }), !results.contains(where: { $0.index == index }), !skipped.contains(index), !over || t.kind == "duel" else { return [] }
        if t.kind == "all" { return [] }
        for id in t.playerIDs {
            let m = measures[id] ?? TurnMeasure(coverage: 0, pitch: 0)
            let passed = m.passes(difficulty)
            if t.kind == "solo", !elimination {
                chain = passed ? chain + 1 : 0
                bestChain = max(bestChain, chain)
                if !passed { lives = max(0, lives - 1) }
            } else if t.kind == "solo" {
                chain = passed ? chain + 1 : 0
                bestChain = max(bestChain, chain)
                stageQuality[id, default: []].append(m.quality)
            } else {
                duelQuality[id, default: []].append(m.quality)
            }
            let won = passed || t.kind == "duel" ? Int((m.quality * 100).rounded()) + (t.kind == "solo" ? min(chain - 1, 10) * 10 : 0) : 0
            points[id, default: 0] += max(0, won)
            results.append(ShowTurnResult(index: index, playerID: id, passed: passed, accuracy: Int((m.quality * 100).rounded()), points: max(0, won)))
        }
        return closeStage(after: index)
    }

    /// At the end of a stage the least accurate leave.
    private mutating func closeStage(after index: Int) -> [String] {
        guard elimination, case .solo(let stage) = slots[index], index + 1 >= slots.count || slots[index + 1] != .solo(stage: stage) else { return [] }
        func mean(_ id: String) -> Double { let q = stageQuality[id] ?? []; return q.isEmpty ? -1 : q.reduce(0, +) / Double(q.count) }
        let gone = Array(alive.sorted { (mean($0), Double(points[$0] ?? 0)) < (mean($1), Double(points[$1] ?? 0)) }.prefix(drops[stage]))
        out += gone
        stageQuality = [:]
        return gone
    }

    // MARK: Results

    /// Elimination: the last one standing first, then by how long each stayed.
    public var finishOrder: [String] {
        guard elimination else { return players.sorted { (points[$0] ?? 0) > (points[$1] ?? 0) } }
        func mean(_ id: String) -> Double { let q = duelQuality[id] ?? []; return q.isEmpty ? 0 : q.reduce(0, +) / Double(q.count) }
        return alive.sorted { mean($0) > mean($1) } + out.reversed()
    }

    /// Points per turn for each player, so nobody gains from being drawn more often.
    public var average: [String: Int] {
        if elimination {
            let order = finishOrder
            return Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, (order.count - $0.offset) * 100) })
        }
        return Dictionary(uniqueKeysWithValues: players.map { id in
            let mine = results.filter { $0.playerID == id }
            return (id, mine.isEmpty ? 0 : mine.reduce(0) { $0 + $1.points } / mine.count)
        })
    }

    public var singing: [String: (sum: Double, count: Int)] {
        results.reduce(into: [:]) { d, r in
            let old = d[r.playerID] ?? (0, 0)
            d[r.playerID] = (old.sum + Double(r.accuracy), old.count + 1)
        }
    }

    public func state(at time: TimeInterval) -> ShowRelayState {
        let begun = turns.last { Double($0.startMs) / 1000 <= time + 0.05 }
        let next = turns.last.flatMap { $0.index == begun?.index ? nil : $0 }
        return ShowRelayState(current: begun, next: next, chain: chain, bestChain: bestChain, points: points.values.reduce(0, +), lives: lives, maxLives: maxLives, elimination: elimination, out: out, last: results.last)
    }
}
