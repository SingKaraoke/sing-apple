import Foundation

/// A library song the blind test may draw from.
public struct BlindCandidate: Sendable {
    public var song: SongSummary
    public var lyrics: Lyrics?
    public var language: String?
    /// The voice and the instruments are separated.
    public var separated: Bool
    /// Where the four stems are at their best; nil until they are prepared.
    public var layersStart: Double?

    public init(song: SongSummary, lyrics: Lyrics?, language: String? = nil, separated: Bool = true, layersStart: Double? = nil) {
        self.song = song
        self.lyrics = lyrics
        self.language = (language ?? song.language ?? lyrics?.language).map { String($0.prefix(2)).lowercased() }
        self.separated = separated
        self.layersStart = layersStart
    }
}

/// A question with its answer. It never leaves the Mac: screens get `ShowBlindState`.
public struct BlindQuestion: Codable, Sendable, Hashable {
    public var kind: BlindKind
    public var song: QuizSong
    public var choices: [ShowChoice]
    public var correct: Int
    /// Song time the music starts from and stops at.
    public var from: Double
    public var until: Double
    /// Missing words: when the voice goes quiet.
    public var muteFrom: Double?
    public var line: String?
    public var answer: String

    public init(kind: BlindKind, song: QuizSong, choices: [ShowChoice], correct: Int, from: Double, until: Double, muteFrom: Double? = nil, line: String? = nil, answer: String) {
        self.kind = kind
        self.song = song
        self.choices = choices
        self.correct = correct
        self.from = from
        self.until = until
        self.muteFrom = muteFrom
        self.line = line
        self.answer = answer
    }
}

/// Picks songs, passages and wrong answers. Pure and seeded.
public enum BlindPlanner {
    /// The song behind a title, whatever its version: "Song (Live)", "Song - Remastered 2011" and "Song" are the same.
    public static func base(_ title: String) -> String {
        var t = title
        while let open = t.firstIndex(where: { "([".contains($0) }) {
            guard let close = t[open...].firstIndex(where: { ")]".contains($0) }) else { t = String(t[..<open]); break }
            t.removeSubrange(open...close)
        }
        if let dash = t.range(of: " - ") { t = String(t[..<dash.lowerBound]) }
        let n = QuizJudge.normalize(t)
        return n.isEmpty ? QuizJudge.normalize(title) : n
    }

    /// The question kinds this song can carry.
    public static func kinds(for c: BlindCandidate, settings: ShowSettings) -> [BlindKind] {
        let duration = Double(c.song.durationMs) / 1000
        guard c.separated, duration > 40 else { return [] }
        return settings.kinds.filter { k in
            switch k {
            case .layers: c.layersStart != nil
            case .riff: !riffs(c.lyrics, duration: duration, seconds: settings.riffSeconds).isEmpty
            case .intro: (c.lyrics?.lines.first?.start ?? 0) >= 5 && (c.lyrics?.kind ?? .plain) >= .line
            case .helium: chorus(c.lyrics, duration: duration, seconds: 12) != nil
            case .missingWords: !blanks(c.lyrics).isEmpty
            }
        }
    }

    // MARK: Passages

    /// Moments with no one singing, long enough for a riff.
    public static func riffs(_ lyrics: Lyrics?, duration: Double, seconds: Double) -> [Double] {
        guard let lyrics, lyrics.kind >= .line, !lyrics.lines.isEmpty else { return [] }
        var out: [Double] = []
        var end = 1.0
        for l in lyrics.lines + [LyricLine(id: -1, start: duration - 6, end: duration, segments: [])] {
            var t = end + 0.4
            while t + seconds + 0.3 <= l.start { out.append(t); t += 1 }
            end = max(end, l.end)
        }
        return out
    }

    /// A line sung more than once is likely the chorus, the part people know; else a line from the middle.
    public static func chorus(_ lyrics: Lyrics?, duration: Double, seconds: Double) -> Double? {
        guard let lyrics, lyrics.kind >= .line else { return nil }
        let fits = lyrics.lines.filter { $0.start + seconds < duration - 1 && QuizPlanner.words(of: $0).count >= 3 }
        var seen: [String: LyricLine] = [:]
        for l in fits {
            let key = QuizJudge.normalize(l.text)
            if let first = seen[key], l.start - first.start > 15 { return max(0, first.start - 0.3) }
            if seen[key] == nil { seen[key] = l }
        }
        return fits.isEmpty ? nil : max(0, fits[fits.count / 2].start - 0.3)
    }

    static func blanks(_ lyrics: Lyrics?) -> [Int] {
        guard let lyrics, lyrics.kind >= .line, lyrics.lines.count >= 8 else { return [] }
        return lyrics.lines.indices.filter { i in
            guard i >= 2, lyrics.lines[i].end - lyrics.lines[i].start < 12, !QuizJudge.isSpacelessText(lyrics.lines[i].text) else { return false }
            return (4...10).contains(QuizPlanner.words(of: lyrics.lines[i]).count) && QuizPlanner.isUsable(lyrics.lines[i])
        }
    }

    // MARK: Wrong answers

    /// Three other titles, the closest in language, decade and genre first, never another version of the same song.
    public static func titles(for c: BlindCandidate, pool: [BlindCandidate], rng: inout SeededRandom) -> (choices: [ShowChoice], correct: Int)? {
        let mine = base(c.song.title)
        let decade = c.song.year.map { $0 / 10 }
        let genre = c.song.genre?.lowercased()
        func closeness(_ o: BlindCandidate) -> Int {
            (o.language != nil && o.language == c.language ? 4 : 0) + (decade != nil && o.song.year.map { $0 / 10 } == decade ? 2 : 0)
                + (genre != nil && o.song.genre?.lowercased() == genre ? 2 : 0) + (o.song.artist == c.song.artist ? 1 : 0)
        }
        var seen: Set<String> = [mine]
        var wrong: [SongSummary] = []
        for o in pool.shuffled(using: &rng).sorted(by: { closeness($0) > closeness($1) }) where wrong.count < 3 && seen.insert(base(o.song.title)).inserted { wrong.append(o.song) }
        guard wrong.count == 3 else { return nil }
        let all = ([c.song] + wrong).shuffled(using: &rng)
        return (all.enumerated().map { ShowChoice(id: $0.offset, title: $0.element.title, detail: $0.element.artist) }, all.firstIndex { $0.id == c.song.id }!)
    }

    /// A line with words hidden, and three groups of as many words from the same song, or from songs in the same language.
    static func missing(_ c: BlindCandidate, pool: [BlindCandidate], most: Int, rng: inout SeededRandom) -> (line: Int, shown: String, answer: String, choices: [ShowChoice], correct: Int)? {
        guard let lyrics = c.lyrics else { return nil }
        for i in blanks(lyrics).shuffled(using: &rng).prefix(8) {
            let words = QuizPlanner.words(of: lyrics.lines[i])
            let n = min(1 + Int(rng.next() % UInt64(most)), words.count - 2)
            let places = (1...(words.count - n)).filter { p in
                words[p..<(p + n)].allSatisfy { !QuizPlanner.adLibs.contains(QuizJudge.normalize($0)) } && words[p..<(p + n)].contains { $0.count >= 4 }
            }
            guard let p = places.randomElement(using: &rng) else { continue }
            let answer = words[p..<(p + n)].joined(separator: " ")
            var seen: Set<String> = [QuizJudge.normalize(answer)]
            var wrong: [String] = []
            func gather(_ l: Lyrics, skip: Int?) {
                for k in l.lines.indices.shuffled(using: &rng) where k != skip && wrong.count < 3 {
                    let w = QuizPlanner.words(of: l.lines[k])
                    guard w.count >= n else { continue }
                    // The end of a line sounds like the end of a line.
                    let at = p + n == words.count ? w.count - n : Int(rng.next() % UInt64(w.count - n + 1))
                    let pick = w[at..<(at + n)]
                    guard pick.contains(where: { $0.count >= 4 }), !pick.contains(where: { QuizPlanner.adLibs.contains(QuizJudge.normalize($0)) }) else { continue }
                    let text = pick.joined(separator: " ")
                    if seen.insert(QuizJudge.normalize(text)).inserted { wrong.append(text) }
                }
            }
            gather(lyrics, skip: i)
            if wrong.count < 3 { for o in pool where o.song.id != c.song.id && o.language == c.language && wrong.count < 3 { if let l = o.lyrics { gather(l, skip: nil) } } }
            guard wrong.count == 3 else { continue }
            // Same case for all four, so a capital letter does not give the answer away.
            let all = ([answer] + wrong).map { $0.lowercased() }.shuffled(using: &rng)
            var shown = words
            shown.replaceSubrange(p..<(p + n), with: Array(repeating: "___", count: n))
            return (i, shown.joined(separator: " "), answer, all.enumerated().map { ShowChoice(id: $0.offset, title: $0.element) }, all.firstIndex(of: answer.lowercased())!)
        }
        return nil
    }

    // MARK: Plan

    /// Up to `count` questions, kinds in turn, each song once and none of those already heard tonight.
    public static func plan(_ pool: [BlindCandidate], settings: ShowSettings, count: Int, used: Set<SongID>, rng: inout SeededRandom) -> [BlindQuestion] {
        let usedTitles = Set(pool.filter { used.contains($0.song.id) }.map { base($0.song.title) })
        var left: [(c: BlindCandidate, kinds: [BlindKind])] = pool.filter { !used.contains($0.song.id) && !usedTitles.contains(base($0.song.title)) }
            .map { ($0, kinds(for: $0, settings: settings)) }.filter { !$0.kinds.isEmpty }
        left.shuffle(using: &rng)
        var out: [BlindQuestion] = []
        var order = settings.kinds.shuffled(using: &rng)
        var dry = 0
        while out.count < count, !left.isEmpty, dry < order.count {
            let kind = order.removeFirst()
            order.append(kind)
            // Songs that can only carry this kind go first, so the others stay free for the rest.
            guard let i = left.indices.filter({ left[$0].kinds.contains(kind) }).min(by: { left[$0].kinds.count < left[$1].kinds.count }) else { dry += 1; continue }
            let c = left.remove(at: i).c
            guard let q = question(kind, c, pool: pool, settings: settings, rng: &rng) else { continue }
            dry = 0
            out.append(q)
            let title = base(c.song.title)
            left.removeAll { base($0.c.song.title) == title }
        }
        return out
    }

    static func question(_ kind: BlindKind, _ c: BlindCandidate, pool: [BlindCandidate], settings: ShowSettings, rng: inout SeededRandom) -> BlindQuestion? {
        let duration = Double(c.song.durationMs) / 1000
        let song = QuizSong(id: c.song.id, title: c.song.title, artist: c.song.artist, year: c.song.year, hasArtwork: c.song.hasArtwork, palette: c.song.palette)
        if kind == .missingWords {
            guard let m = missing(c, pool: pool, most: settings.missingWordsMax, rng: &rng), let lines = c.lyrics?.lines else { return nil }
            let line = lines[m.line]
            return BlindQuestion(kind: kind, song: song, choices: m.choices, correct: m.correct, from: max(0, max(lines[m.line - 2].start, line.start - 14) - 0.3), until: min(duration, line.end + 0.4),
                                 muteFrom: line.start - 0.12, line: m.shown, answer: m.answer)
        }
        guard let t = titles(for: c, pool: pool, rng: &rng) else { return nil }
        let from: Double, length: Double
        switch kind {
        case .layers:
            guard let s = c.layersStart else { return nil }
            (from, length) = (s, settings.layerSeconds * 4)
        case .riff:
            guard let r = riffs(c.lyrics, duration: duration, seconds: settings.riffSeconds).randomElement(using: &rng) else { return nil }
            (from, length) = (r, settings.riffSeconds)
        case .intro:
            (from, length) = (0, min(settings.introSeconds, (c.lyrics?.lines.first?.start ?? 5) - 0.4))
        case .helium, .missingWords:
            guard let s = chorus(c.lyrics, duration: duration, seconds: 12) else { return nil }
            (from, length) = (s, 12)
        }
        return BlindQuestion(kind: kind, song: song, choices: t.choices, correct: t.correct, from: from, until: min(duration, from + length), answer: c.song.title)
    }
}

/// The rules of the blind test: who answers, who buzzes first, what it is worth. The host gives it the time.
public struct BlindEngine: Codable, Sendable {
    struct Answer: Codable, Sendable, Hashable { var choice: Int; var value: Int; var seconds: Double }
    struct Buzz: Codable, Sendable, Hashable { var player: String; var at: Date }

    public private(set) var questions: [BlindQuestion]
    public private(set) var index = 0
    public private(set) var players: [String]
    public let mode: BlindAnswerMode
    public let aloud: Bool
    let settings: ShowSettings
    public private(set) var scores: [String: Int] = [:]
    public private(set) var streaks: [String: Int] = [:]
    /// The quickest right answer of the game, in seconds.
    public private(set) var fastest: (player: String, seconds: Double)? {
        get { fastestPlayer.flatMap { p in fastestSeconds.map { (p, $0) } } }
        set { fastestPlayer = newValue?.player; fastestSeconds = newValue?.seconds }
    }
    var fastestPlayer: String?
    var fastestSeconds: Double?
    var answers: [String: Answer] = [:]
    var buzzes: [Buzz] = []
    public private(set) var buzzed: String?
    var buzzValue = 0
    var buzzSeconds = 0.0
    public private(set) var lockedOut: [String] = []
    /// Set at the reveal, by player.
    public private(set) var gained: [String: Int]?
    public private(set) var layer = 0
    public private(set) var singer: String?
    public private(set) var doubled: Bool?

    public init(questions: [BlindQuestion], players: [String], settings: ShowSettings, mode: BlindAnswerMode? = nil) {
        self.questions = questions
        self.players = players
        self.settings = settings
        self.mode = mode ?? settings.blindAnswer
        aloud = settings.buzzerAloud && (mode ?? settings.blindAnswer) == .buzzer
    }

    public var question: BlindQuestion? { questions.indices.contains(index) ? questions[index] : nil }
    public var revealed: Bool { gained != nil }

    /// Someone arrives during the game.
    public mutating func add(_ player: String) { if !players.contains(player) { players.append(player) } }

    public mutating func setLayer(_ l: Int) { layer = max(0, min(3, l)) }

    /// What a right answer is worth `elapsed` seconds into the question.
    public func value(at elapsed: Double) -> Int {
        guard let q = question else { return 0 }
        if q.kind == .layers { return settings.layerPoints[layer] }
        let k = max(0, min(1, elapsed / settings.answerSeconds))
        return Int(((1000 - 800 * k) / 10).rounded()) * 10
    }

    // MARK: Choices

    /// One answer each, kept until the reveal.
    @discardableResult
    public mutating func answer(_ player: String, choice: Int, elapsed: Double) -> Bool {
        guard mode == .choices, !revealed, let q = question, players.contains(player), answers[player] == nil, q.choices.contains(where: { $0.id == choice }) else { return false }
        answers[player] = Answer(choice: choice, value: value(at: elapsed), seconds: max(0, elapsed))
        return true
    }

    public func allAnswered(present: Set<String>) -> Bool {
        let expected = players.filter { present.contains($0) }
        return !expected.isEmpty && expected.allSatisfy { answers[$0] != nil }
    }

    // MARK: Buzzer

    public func mayBuzz(_ player: String) -> Bool {
        mode == .buzzer && !revealed && buzzed == nil && players.contains(player) && !lockedOut.contains(player) && question != nil
    }

    /// A buzz, dated by its device on the Mac's clock. A date in the future or before the question is not believed.
    @discardableResult
    public mutating func buzz(_ player: String, at: Date?, openedAt: Date, now: Date) -> Bool {
        guard mayBuzz(player), !buzzes.contains(where: { $0.player == player }) else { return false }
        let claimed = at ?? now
        let believed = claimed >= openedAt && claimed <= now.addingTimeInterval(0.05) && now.timeIntervalSince(claimed) < 1.5
        buzzes.append(Buzz(player: player, at: believed ? min(claimed, now) : now))
        return true
    }

    /// The earliest of the buzzes received wins. Called a moment after the first, so a slow Wi-Fi does not decide.
    public mutating func settleBuzz(elapsed: Double) -> String? {
        guard buzzed == nil, !revealed, let first = buzzes.min(by: { $0.at < $1.at }) else { return nil }
        buzzed = first.player
        buzzValue = value(at: elapsed)
        buzzSeconds = max(0, elapsed)
        buzzes = []
        return first.player
    }

    /// The buzzer's answer: a choice, or the host's word for a spoken one (`right`). Wrong: out for this question.
    public mutating func answerBuzz(_ player: String, choice: Int? = nil, right: Bool? = nil) -> Bool? {
        guard buzzed == player, !revealed, let q = question else { return nil }
        let ok = right ?? (choice == q.correct)
        buzzed = nil
        if ok {
            answers[player] = Answer(choice: q.correct, value: buzzValue, seconds: buzzSeconds)
        } else {
            lockedOut.append(player)
        }
        return ok
    }

    public func everyoneOut(present: Set<String>) -> Bool {
        mode == .buzzer && !players.contains { present.contains($0) && !lockedOut.contains($0) }
    }

    // MARK: Reveal

    public mutating func reveal() {
        guard !revealed, let q = question else { return }
        var won: [String: Int] = [:]
        for p in players {
            guard let a = answers[p], a.choice == q.correct else { streaks[p] = 0; continue }
            let streak = (streaks[p] ?? 0) + 1
            streaks[p] = streak
            won[p] = a.value + (streak > 1 ? settings.streakBonus * min(streak - 1, 5) : 0)
            scores[p, default: 0] += won[p]!
            if a.seconds < fastestSeconds ?? .infinity { fastest = (p, a.seconds) }
        }
        gained = won
        buzzed = nil
    }

    /// The quickest right answer may sing the next line, among those with a mic.
    public mutating func offerSong(to able: Set<String>) -> String? {
        guard settings.singToDouble, let gained, let q = question else { return nil }
        singer = gained.keys.filter { able.contains($0) && answers[$0]?.choice == q.correct }.min { (answers[$0]!.seconds, $0) < (answers[$1]!.seconds, $1) }
        return singer
    }

    public mutating func declineSong() { singer = nil }

    /// Sung right doubles what this question gave; wrong keeps it.
    public mutating func sang(right: Bool) {
        guard let s = singer, doubled == nil, let won = gained?[s] else { return }
        doubled = right
        if right {
            scores[s, default: 0] += won
            gained?[s] = won * 2
        }
    }

    /// Next question; false when that was the last.
    public mutating func next() -> Bool {
        answers = [:]
        buzzes = []
        buzzed = nil
        lockedOut = []
        gained = nil
        layer = 0
        singer = nil
        doubled = nil
        index += 1
        return index < questions.count
    }

    /// The question could not be played: another takes its place, or it is dropped.
    public mutating func dropQuestion() {
        guard questions.indices.contains(index) else { return }
        questions.remove(at: index)
        index -= 1
        _ = next()
    }

    /// The question again from its start, nobody having answered.
    public mutating func restart() {
        guard index < questions.count, !revealed else { return }
        index -= 1
        _ = next()
    }

    // MARK: Screens

    /// What may leave the Mac: the answer only once revealed, the choices only when they can be used.
    public func state(elapsed: Double) -> ShowBlindState? {
        guard let q = question else { return nil }
        var s = ShowBlindState(index: index, total: questions.count, kind: q.kind, mode: mode, aloud: aloud, value: buzzed == nil ? value(at: elapsed) : buzzValue)
        if q.kind == .layers { s.layer = layer; s.layerPoints = settings.layerPoints }
        if q.kind == .missingWords { s.line = q.line; s.lineSong = "\(q.song.title) · \(q.song.artist)" }
        if mode == .choices || (buzzed != nil && !aloud) || revealed { s.choices = q.choices }
        s.answered = players.filter { answers[$0] != nil }
        s.buzzed = buzzed
        s.lockedOut = lockedOut
        s.streaks = streaks.filter { $0.value > 1 }
        if let gained {
            s.correct = q.correct
            s.answer = q.answer
            s.song = q.song
            s.gained = gained
            s.singer = singer
            s.doubled = doubled
        }
        return s
    }
}
