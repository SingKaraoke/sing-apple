import Foundation

/// SplitMix64: the same seed gives the same game, which the tests rely on.
public struct SeededRandom: RandomNumberGenerator, Codable, Sendable, Hashable {
    public var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

/// A library song the quiz may draw from, with what the planner needs to know about it.
public struct QuizCandidate: Sendable {
    public var song: SongSummary
    public var lyrics: Lyrics
    /// Instrumental stem ready.
    public var ready: Bool
    public var language: String?
    public var lastQuizAt: Date?
    public var sungTonight: Int
    public var favoriteOf: Set<SingerID>

    public init(song: SongSummary, lyrics: Lyrics, ready: Bool = true, language: String? = nil, lastQuizAt: Date? = nil, sungTonight: Int = 0, favoriteOf: Set<SingerID> = []) {
        self.song = song
        self.lyrics = lyrics
        self.ready = ready
        self.language = language ?? song.language ?? lyrics.language
        self.lastQuizAt = lastQuizAt
        self.sungTonight = sungTonight
        self.favoriteOf = favoriteOf
    }
}

public struct QuizThemeChoice: Sendable, Hashable {
    public var theme: QuizTheme
    public var songIDs: [SongID]
}

/// Where the music stops and which words are missing.
public struct QuizBlankPlan: Codable, Sendable, Hashable {
    public var firstLine: Int
    public var lastLine: Int
    public var words: [String]
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    /// Song time the round's music starts from: a line start about the lead-in before the blank.
    public var playFrom: TimeInterval
    /// The blank's line was heard earlier in the song (a chorus).
    public var repeated: Bool

    public init(firstLine: Int, lastLine: Int, words: [String], startTime: TimeInterval, endTime: TimeInterval, playFrom: TimeInterval, repeated: Bool) {
        self.firstLine = firstLine
        self.lastLine = lastLine
        self.words = words
        self.startTime = startTime
        self.endTime = endTime
        self.playFrom = playFrom
        self.repeated = repeated
    }
}

/// Picks songs, themes and blanks. Pure and seeded.
public enum QuizPlanner {
    public static let minimumDuration: TimeInterval = 110

    // MARK: Songs

    public static func eligible(_ songs: [QuizCandidate], settings: QuizSettings, now: Date = .now) -> [QuizCandidate] {
        let langs = Set(settings.languages.map { String($0.prefix(2)).lowercased() })
        let base = songs.filter { c in
            c.ready && c.lyrics.kind >= .word && Double(c.song.durationMs) / 1000 >= minimumDuration && !c.lyrics.lines.isEmpty
                && (langs.isEmpty || langs.contains(String((c.language ?? "").prefix(2)).lowercased()))
        }
        let cutoff = now.addingTimeInterval(-settings.avoidRepeatsDays * 86400)
        let fresh = base.filter { ($0.lastQuizAt ?? .distantPast) < cutoff }
        // A small library plays its songs again rather than running dry.
        return fresh.count >= 6 ? fresh : base
    }

    // MARK: Themes

    static let keywordThemes: [(id: String, name: String, symbol: String, words: [String])] = [
        ("love", "Amour", "heart.fill", ["love", "amour", "aime", "aimer", "lover", "coeur", "heart", "kiss", "baby"]),
        ("night", "La nuit", "moon.stars.fill", ["nuit", "night", "tonight", "soir", "midnight", "minuit", "dark", "moon", "lune"]),
        ("colors", "Couleurs", "paintpalette.fill", ["rouge", "bleu", "noir", "blanc", "vert", "jaune", "rose", "gris", "red", "blue", "black", "white", "green", "yellow", "purple", "gold", "golden", "violet"]),
        ("cities", "Villes", "building.2.fill", ["paris", "london", "londres", "new york", "berlin", "rome", "tokyo", "marseille", "california", "los angeles", "vegas", "amsterdam", "brooklyn", "manhattan", "hollywood", "rio", "madrid", "lyon", "city", "ville"]),
        ("dance", "Danse", "figure.dance", ["dance", "danse", "dancing", "danser", "disco", "party", "fête", "fete", "groove", "boogie"]),
    ]

    static let languageNames = ["fr": "En français", "en": "In English", "es": "En español", "it": "In italiano", "de": "Auf Deutsch", "pt": "Em português", "ja": "日本語で", "ko": "한국어로"]

    /// Every theme the library can carry: at least two eligible songs not used in this game.
    public static func allThemes(_ pool: [QuizCandidate], players: [QuizPlayer], used: Set<SongID>) -> [QuizThemeChoice] {
        let songs = pool.filter { !used.contains($0.song.id) }
        var out: [QuizThemeChoice] = []
        func add(_ id: String, _ name: String, _ kind: String, _ symbol: String, _ list: [QuizCandidate]) {
            guard list.count >= 2 else { return }
            out.append(QuizThemeChoice(theme: QuizTheme(id: id, name: name, kind: kind, symbol: symbol, count: list.count), songIDs: list.map(\.song.id)))
        }
        for (decade, list) in Dictionary(grouping: songs.filter { $0.song.year != nil }, by: { $0.song.year! / 10 * 10 }).sorted(by: { $0.key < $1.key }) {
            let label = decade >= 2000 ? "Les années \(decade)" : "Les années \(decade % 100)"
            add("decade-\(decade)", label, "decade", "calendar", list)
        }
        for (genre, list) in Dictionary(grouping: songs.filter { !($0.song.genre ?? "").isEmpty }, by: { $0.song.genre!.capitalized }).sorted(by: { $0.key < $1.key }) {
            add("genre-\(genre.lowercased())", genre, "genre", "guitars.fill", list)
        }
        for (lang, list) in Dictionary(grouping: songs.filter { $0.language != nil }, by: { String($0.language!.prefix(2)).lowercased() }).sorted(by: { $0.key < $1.key }) {
            add("lang-\(lang)", languageNames[lang] ?? Locale(identifier: "fr").localizedString(forLanguageCode: lang)?.capitalized ?? lang.uppercased(), "language", "globe", list)
        }
        for (artist, list) in Dictionary(grouping: songs, by: { firstArtist($0.song.artist) }).sorted(by: { $0.key < $1.key }) where list.count >= 3 {
            add("artist-\(artist.lowercased())", artist, "artist", "music.mic", list)
        }
        add("duets", "Duos", "duets", "person.2.fill", songs.filter { $0.song.isDuet || $0.lyrics.isDuet })
        add("tonight", "Chantées ce soir", "tonight", "sparkles", songs.filter { $0.sungTonight > 0 })
        let played = songs.filter { $0.song.playCount > 0 }.sorted { $0.song.playCount > $1.song.playCount }
        add("mostSung", "Les plus chantées", "mostSung", "flame.fill", Array(played.prefix(max(2, played.count / 3))))
        add("neverSung", "Jamais chantées", "neverSung", "star.fill", songs.filter { $0.song.playCount == 0 })
        for p in players {
            add("fav-\(p.id)", "Les favoris de \(p.name)", "favorites", "heart.circle.fill", songs.filter { !$0.favoriteOf.isDisjoint(with: p.singerIDs) })
        }
        for k in keywordThemes {
            add("kw-\(k.id)", k.name, "keyword", k.symbol, songs.filter { c in
                let t = " " + QuizJudge.normalize(c.song.title) + " "
                return k.words.contains { t.contains(" " + QuizJudge.normalize($0) + " ") }
            })
        }
        return out
    }

    /// The match board: five themes, worth 10 to 50 in a random order, shown from the smallest value.
    public static func matchBoard(_ pool: [QuizCandidate], players: [QuizPlayer], used: Set<SongID>, rng: inout SeededRandom) -> [QuizThemeChoice] {
        var choices = themes(pool, players: players, used: used, count: QuizEngine.themeValues.count, rng: &rng)
        var values = Array(QuizEngine.themeValues.prefix(choices.count))
        values.shuffle(using: &rng)
        for i in choices.indices { choices[i].theme.points = values[i] }
        return choices.sorted { ($0.theme.points ?? 0) < ($1.theme.points ?? 0) }
    }

    /// Different themes for the board, kinds different when the library allows.
    public static func themes(_ pool: [QuizCandidate], players: [QuizPlayer], used: Set<SongID>, count: Int = 2, rng: inout SeededRandom) -> [QuizThemeChoice] {
        var all = allThemes(pool, players: players, used: used)
        all.shuffle(using: &rng)
        var picked: [QuizThemeChoice] = []
        for t in all where picked.count < count && !picked.contains(where: { $0.theme.kind == t.theme.kind }) { picked.append(t) }
        for t in all where picked.count < count && !picked.contains(where: { $0.theme.id == t.theme.id }) {
            if Set(t.songIDs) != Set(picked.last?.songIDs ?? []) { picked.append(t) }
        }
        if picked.count < count {
            // A thin library: split what is left into "surprise" themes.
            var rest = pool.filter { !used.contains($0.song.id) }.map(\.song.id)
            rest.shuffle(using: &rng)
            let names = ["Surprise", "Au hasard", "Pot-pourri", "Mystère", "Tout et n'importe quoi"]
            let all = rest
            while picked.count < count, !all.isEmpty {
                let i = picked.count
                // A tiny library lets the surprise themes share songs rather than leave the board short.
                if rest.count < 2 { rest = all.shuffled(using: &rng) }
                let share = Array(rest.prefix(max(min(2, rest.count), rest.count / (count - i))))
                rest.removeFirst(share.count)
                picked.append(QuizThemeChoice(theme: QuizTheme(id: "random-\(i)", name: names[i % names.count], kind: "random", symbol: "shuffle", count: share.count), songIDs: share))
            }
        }
        return picked
    }

    /// Low levels lean on songs the room knows; high levels on songs rarely sung.
    public static func pickSong(from ids: [SongID], pool: [QuizCandidate], level: Int?, used: Set<SongID>, rng: inout SeededRandom) -> QuizCandidate? {
        let list = pool.filter { ids.contains($0.song.id) && !used.contains($0.song.id) }.sorted { $0.song.id < $1.song.id }
        guard !list.isEmpty else { return nil }
        let hard = (level ?? 100) >= 30
        let weights = list.map { c -> Double in
            let plays = Double(c.song.playCount + c.sungTonight)
            return hard ? 1 / (plays + 1) : plays + 1
        }
        var r = rng.unit() * weights.reduce(0, +)
        for (c, w) in zip(list, weights) {
            r -= w
            if r <= 0 { return c }
        }
        return list.last
    }

    // MARK: Blanks

    static let adLibs: Set<String> = ["oh", "ooh", "oooh", "ohh", "yeah", "yeh", "la", "na", "nana", "lala", "ah", "aah", "ahh", "hey", "eh", "ouh", "ouais", "wo", "woah", "whoa", "uh", "huh", "mmm", "mm", "hmm", "da", "doo", "dum", "ba", "badaba", "shalala", "yo", "ay", "ayy", "oh-oh", "uh-huh", "hoo", "ha", "haa"]

    /// A lyric word as written, without the punctuation around it.
    public static func cleanWord(_ w: String) -> String {
        let trim = CharacterSet.punctuationCharacters.union(.symbols).union(.whitespaces).subtracting(CharacterSet(charactersIn: "'’-"))
        var s = w.trimmingCharacters(in: trim)
        while let f = s.first, "'’-".contains(f) { s.removeFirst() }
        while let l = s.last, "-".contains(l) { s.removeLast() }
        return s
    }

    public static func words(of line: LyricLine) -> [String] { timedWords(of: line).map(\.text) }

    /// The words of a line with the time each ends: as written, or cut by the tokenizer for scripts without spaces.
    public static func timedWords(of line: LyricLine) -> [(text: String, end: TimeInterval)] {
        let written = line.words.map { (text: cleanWord($0.map(\.text).joined()), end: $0.last?.end ?? line.end) }
            .filter { w in w.text.contains { $0.isLetter || $0.isNumber } }
        let text = line.segments.map(\.text).joined()
        guard QuizJudge.isSpacelessText(text) else { return written }
        // Each character's end time, from the segment it belongs to.
        var ends: [TimeInterval] = []
        for seg in line.segments { ends += Array(repeating: seg.end, count: seg.text.count) }
        var out: [(text: String, end: TimeInterval)] = []
        var offset = 0
        for t in QuizJudge.tokens(text, language: nil) {
            guard let r = text.range(of: t, range: text.index(text.startIndex, offsetBy: offset)..<text.endIndex) else { continue }
            offset = text.distance(from: text.startIndex, to: r.upperBound)
            let w = cleanWord(t)
            guard w.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            out.append((w, ends.indices.contains(offset - 1) ? ends[offset - 1] : line.end))
        }
        return out.isEmpty ? written : out
    }

    static func isUsable(_ line: LyricLine) -> Bool {
        let w = words(of: line)
        guard !w.isEmpty, line.end > line.start, line.segments.allSatisfy({ $0.end >= $0.start }) else { return false }
        let fillers = w.filter { adLibs.contains(QuizJudge.normalize($0).replacingOccurrences(of: " ", with: "")) }.count
        return Double(fillers) / Double(w.count) <= 0.34
    }

    /// One blank, or nil when the song has no line that fits.
    /// `preferRepeated`: true to favour a chorus heard before, false to avoid it, nil for no preference.
    public static func blank(in lyrics: Lyrics, duration: TimeInterval, words range: ClosedRange<Int>, leadIn: TimeInterval, preferRepeated: Bool?, notBefore: TimeInterval = 0, rng: inout SeededRandom) -> QuizBlankPlan? {
        let candidates = self.candidates(in: lyrics, duration: duration, words: range, leadIn: leadIn, notBefore: notBefore).map { c -> (QuizBlankPlan, Int) in
            var score = c.score
            switch preferRepeated {
            case true?: if c.plan.repeated { score += 3 }
            case false?: if c.plan.repeated { score -= 5 }
            case nil: break
            }
            return (c.plan, score)
        }
        guard let top = candidates.map(\.1).max() else { return nil }
        let best = candidates.filter { $0.1 == top }
        return best[Int(rng.next() % UInt64(best.count))].0
    }

    /// Several blanks in one song, in order and apart, one per entry of `counts` (as many as fit).
    public static func blanks(in lyrics: Lyrics, duration: TimeInterval, counts: [Int], leadIn: TimeInterval, gap: TimeInterval = 12, played: [QuizBlankPlan] = []) -> [QuizBlankPlan] {
        var out: [QuizBlankPlan] = []
        var after = played.last.map { $0.endTime + gap } ?? 0
        // A chorus that comes back is not asked twice: its words have just been shown.
        var asked = Set(played.map(key))
        for n in counts {
            let lead = out.isEmpty && played.isEmpty ? leadIn : min(leadIn, 15)
            guard let b = candidates(in: lyrics, duration: duration, words: n...n, leadIn: lead, notBefore: after).first(where: { !asked.contains(key($0.plan)) })?.plan else { break }
            out.append(b)
            asked.insert(key(b))
            after = b.endTime + gap
        }
        return out
    }

    /// Blanks one after the other in one song, one per size range (as many as fit): the finale's steps.
    public static func blanks(in lyrics: Lyrics, duration: TimeInterval, ranges: [ClosedRange<Int>], leadIn: TimeInterval, gap: TimeInterval = 6) -> [QuizBlankPlan] {
        var out: [QuizBlankPlan] = []
        var after: TimeInterval = 0
        var asked = Set<String>()
        for range in ranges {
            let lead = out.isEmpty ? leadIn : min(leadIn, 12)
            let all = candidates(in: lyrics, duration: duration, words: range, leadIn: lead, notBefore: after).filter { !asked.contains(key($0.plan)) }
            guard let b = (all.first { $0.score == 2 } ?? all.first)?.plan else { break }
            out.append(b)
            asked.insert(key(b))
            after = b.endTime + gap
        }
        return out
    }

    static func key(_ p: QuizBlankPlan) -> String { QuizJudge.normalize(p.words.joined(separator: " ")) }

    /// The shared song: after the lead-in every sung line is a blank, in order, until about `maxWords` words.
    /// Each line's music starts at the line before, so the song runs on from one stop to the next.
    public static func segments(in lyrics: Lyrics, duration: TimeInterval, leadIn: TimeInterval, maxWords: Int) -> [QuizBlankPlan] {
        let lines = lyrics.lines
        guard let first = lines.indices.first(where: { lines[$0].start >= max(leadIn, 15) && isUsable(lines[$0]) && words(of: lines[$0]).count <= 12 }) else { return [] }
        var out: [QuizBlankPlan] = []
        var total = 0
        for i in first..<lines.count {
            let line = lines[i]
            let w = words(of: line)
            guard isUsable(line), !w.isEmpty, line.end + 2 < duration else { continue }
            let from = out.last.map { max(0, $0.startTime - 0.5) } ?? playFrom(lines: lines, before: i, blankStart: line.start, leadIn: leadIn)
            out.append(QuizBlankPlan(firstLine: i, lastLine: i, words: w, startTime: line.start, endTime: endOfWords(line, count: w.count),
                                     playFrom: from, repeated: false))
            total += w.count
            if total >= maxWords { break }
        }
        return out.count >= 2 ? out : []
    }

    /// Every line where a blank of the right size could start, in song order, with a score (2 when it ends at a line end).
    static func candidates(in lyrics: Lyrics, duration: TimeInterval, words range: ClosedRange<Int>, leadIn: TimeInterval, notBefore: TimeInterval) -> [(plan: QuizBlankPlan, score: Int)] {
        let lines = lyrics.lines
        let earliest = max(duration * 0.25, leadIn, notBefore)
        var seen = Set<String>()
        var out: [(plan: QuizBlankPlan, score: Int)] = []
        for (i, line) in lines.enumerated() {
            let key = QuizJudge.normalize(line.text)
            defer { seen.insert(key) }
            guard line.start >= earliest, isUsable(line) else { continue }
            let w = words(of: line)
            var chosen: [String] = []
            var last = i
            var score = 0
            if range.contains(w.count) {
                chosen = w
                score = 2
            } else if w.count > range.upperBound {
                chosen = Array(w.prefix(range.upperBound))
            } else if i + 1 < lines.count, lines[i + 1].start - line.end < 2.5, isUsable(lines[i + 1]) {
                let w2 = words(of: lines[i + 1])
                let total = w.count + w2.count
                if range.contains(total) {
                    chosen = w + w2
                    score = 2
                } else if total > range.upperBound {
                    chosen = w + w2.prefix(range.upperBound - w.count)
                    score = 1
                }
                last = i + 1
            }
            guard range.contains(chosen.count) else { continue }
            let end = last == i ? endOfWords(line, count: chosen.count) : endOfWords(lines[last], count: chosen.count - w.count)
            guard end + 3 < duration else { continue }
            let plan = QuizBlankPlan(firstLine: i, lastLine: last, words: chosen, startTime: line.start, endTime: end,
                                     playFrom: playFrom(lines: lines, before: i, blankStart: line.start, leadIn: leadIn), repeated: seen.contains(key))
            out.append((plan, score))
        }
        return out
    }

    /// When the first `count` written words of a line are over.
    static func endOfWords(_ line: LyricLine, count: Int) -> TimeInterval {
        let w = timedWords(of: line)
        return count >= 1 && count <= w.count ? w[count - 1].end : line.end
    }

    static func playFrom(lines: [LyricLine], before i: Int, blankStart: TimeInterval, leadIn: TimeInterval) -> TimeInterval {
        let target = blankStart - leadIn
        guard target > 8 else { return 0 }
        let candidates = lines[..<i].filter { $0.start <= target }
        guard let line = candidates.last else { return max(0, target) }
        return max(0, line.start - 1)
    }

    static func firstArtist(_ a: String) -> String {
        a.components(separatedBy: CharacterSet(charactersIn: ",&;")).first?.replacingOccurrences(of: " feat.", with: "").trimmingCharacters(in: .whitespaces) ?? a
    }
}
