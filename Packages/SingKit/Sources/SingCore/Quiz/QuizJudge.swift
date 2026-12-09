import Foundation

/// Decides which sung words match the lyrics. Pure, so every rule is unit tested.
public enum QuizJudge {
    /// One verdict per expected word. Answer words are matched in order, and a word may match a split or merged
    /// form ("aujourd'hui" and "aujourd hui"), or a number written in digits ("2" and "deux").
    public static func judge(expected: [String], answered: [String], strictness: QuizStrictness, language: String?) -> [Bool] {
        let lang = Substring((language ?? "en").prefix(2).lowercased())
        let exp = expected.map { compact(expand(normalize($0), language: lang)) }
        let ans = answered.flatMap { normalize($0).split(separator: " ").map(String.init) }
            .flatMap { expand($0, language: lang).split(separator: " ").map(String.init) }
            .filter { !$0.isEmpty }
        let n = exp.count, m = ans.count
        guard n > 0 else { return [] }
        // best[i][j]: most expected words matched using exp[i...] and ans[j...]; step remembers the choice.
        var best = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        var step = Array(repeating: Array(repeating: (0, 0), count: m + 1), count: n + 1)
        for i in stride(from: n, through: 0, by: -1) {
            for j in stride(from: m, through: 0, by: -1) {
                guard i < n else { continue }
                var b = best[i + 1][j], s = (1, 0)
                if j < m, best[i][j + 1] > b { b = best[i][j + 1]; s = (0, 1) }
                for ki in 1...3 where i + ki <= n {
                    for kj in 1...3 where j + kj <= m {
                        let e = exp[i..<(i + ki)].joined(), a = ans[j..<(j + kj)].joined()
                        guard !e.isEmpty, same(e, a, strictness: strictness, language: lang) else { continue }
                        let v = ki + best[i + ki][j + kj]
                        if v > b { b = v; s = (ki, -kj) }
                    }
                }
                best[i][j] = b
                step[i][j] = s
            }
        }
        var verdicts = Array(repeating: false, count: n)
        var i = 0, j = 0
        while i < n {
            let (a, b) = step[i][j]
            if b < 0 {
                for k in i..<(i + a) { verdicts[k] = true }
                i += a
                j += -b
            } else if a == 0 {
                j += b
            } else {
                i += a
            }
        }
        return verdicts
    }

    /// A round is right only when every word is.
    public static func allRight(_ verdicts: [Bool]) -> Bool { !verdicts.isEmpty && verdicts.allSatisfy { $0 } }

    // MARK: Normalization

    /// Lowercase, no accents, one kind of apostrophe, hyphens as spaces, no punctuation.
    public static func normalize(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "ʼ", with: "'")
            .replacingOccurrences(of: "`", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
        t = t.replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "Œ", with: "oe")
            .replacingOccurrences(of: "æ", with: "ae").replacingOccurrences(of: "Æ", with: "ae")
        t = t.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var out = ""
        for ch in t {
            if ch.isLetter || ch.isNumber { out.append(ch) } else if ch == "'" || ch == "-" || ch.isWhitespace { out.append(" ") }
        }
        return out.split(separator: " ").map { synonyms[String($0)] ?? String($0) }.joined(separator: " ")
    }

    static let synonyms = ["ok": "okay", "kay": "okay", "til": "till", "cause": "because", "cuz": "because", "coz": "because", "ya": "you", "yeah": "yeah", "yea": "yeah", "oui": "oui", "ouais": "ouais"]

    /// Digits spelled out in the song's language ("2" is "deux"), the rest unchanged.
    static func expand(_ s: String, language: Substring) -> String {
        s.split(separator: " ").map { w -> String in
            guard w.allSatisfy(\.isNumber), let n = Int(w), n < 1_000_000 else { return String(w) }
            let f = NumberFormatter()
            f.numberStyle = .spellOut
            f.locale = Locale(identifier: language == "fr" ? "fr_FR" : language == "en" ? "en_US" : String(language))
            return f.string(from: NSNumber(value: n)).map(normalize) ?? String(w)
        }.joined(separator: " ")
    }

    static func compact(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "") }

    static func same(_ e: String, _ a: String, strictness: QuizStrictness, language: Substring) -> Bool {
        if e == a { return true }
        guard strictness != .strict else { return false }
        let pe = phonetic(e, language: language), pa = phonetic(a, language: language)
        if !pe.isEmpty, pe == pa { return true }
        guard strictness == .lenient else { return false }
        if e + "s" == a || a + "s" == e { return true }
        if max(e.count, a.count) >= 5, distance(e, a) <= 1 { return true }
        if max(pe.count, pa.count) >= 4, distance(pe, pa) <= 1 { return true }
        return false
    }

    public static func phonetic(_ s: String, language: Substring) -> String {
        language == "fr" ? frenchKey(s) : englishKey(s)
    }

    /// Levenshtein distance.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[y.count]
    }

    // MARK: French

    /// A sound key for French: words that sound the same share it ("vert", "verre", "vers").
    public static func frenchKey(_ word: String) -> String {
        var w = word.filter { $0.isLetter }
        guard !w.isEmpty else { return "" }
        let vowels = Set("aeiouy")
        func replace(_ a: String, _ b: String) { w = w.replacingOccurrences(of: a, with: b) }
        replace("ph", "f")
        replace("qu", "k")
        replace("ch", "$")
        replace("sh", "$")
        replace("gue", "ge")
        replace("gui", "gi")
        replace("ck", "k")
        replace("q", "k")
        replace("w", "v")
        // Soft and hard c.
        var chars = Array(w)
        for (i, ch) in chars.enumerated() where ch == "c" {
            let next = i + 1 < chars.count ? chars[i + 1] : " "
            chars[i] = "eiy".contains(next) ? "s" : "k"
        }
        w = String(chars)
        replace("h", "")
        w = dedupe(w)
        // Silent endings.
        // A consonant m or n that a silent e follows is not nasal ("aime", "bonne"): it is kept apart as M or N.
        func keepConsonant() {
            if let l = w.last, l == "m" || l == "n" { w = String(w.dropLast()) + (l == "m" ? "M" : "N") }
        }
        if w.count > 5, w.hasSuffix("aient") { w = String(w.dropLast(5)) + "E" }
        else if w.count > 4, w.hasSuffix("ent") { w = String(w.dropLast(3)); keepConsonant() }
        var stripped = 0
        while w.count > 2, let last = w.last, "stxde".contains(last), stripped < 3 {
            w.removeLast()
            stripped += 1
            if last == "e" { keepConsonant() }
        }
        if w.count > 3, w.hasSuffix("ng") { w.removeLast() }
        for (end, sound) in [("ai", "E"), ("er", "E"), ("ez", "E"), ("e", "")] where w.count > 2 && w.hasSuffix(end) {
            w = String(w.dropLast(end.count)) + sound
            break
        }
        // Nasal vowels, when no vowel follows.
        func nasal(_ groups: [String], _ sound: String) {
            for g in groups {
                var result = ""
                var rest = Substring(w)
                while let r = rest.range(of: g) {
                    let after = rest[r.upperBound...].first
                    result += rest[..<r.lowerBound]
                    if let a = after, vowels.contains(a) || a == "n" || a == "m" { result += g } else { result += sound }
                    rest = rest[r.upperBound...]
                }
                w = result + rest
            }
        }
        nasal(["ain", "ein", "aim", "in", "im", "un", "um", "yn"], "1")
        nasal(["an", "am", "en", "em"], "@")
        replace("eau", "O")
        replace("au", "O")
        replace("o", "O")
        replace("ai", "E")
        replace("ei", "E")
        replace("et", "E")
        replace("ss", "S")
        replace("s", "S")
        replace("z", "S")
        replace("y", "i")
        replace("x", "kS")
        replace("é", "E")
        return dedupe(w)
    }

    /// Double letters sound single.
    static func dedupe(_ w: String) -> String {
        var out = ""
        for ch in w where out.last != ch { out.append(ch) }
        return out
    }

    // MARK: English

    /// A light Metaphone: consonant skeleton with the first vowel kept.
    public static func englishKey(_ word: String) -> String {
        var w = word.filter { $0.isLetter }
        guard !w.isEmpty else { return "" }
        for (a, b) in [("kn", "n"), ("gn", "n"), ("pn", "n"), ("wr", "r"), ("ps", "s")] where w.hasPrefix(a) {
            w = b + w.dropFirst(a.count)
        }
        if w.hasPrefix("x") { w = "s" + w.dropFirst() }
        if w.hasPrefix("wh") { w = "w" + w.dropFirst(2) }
        if w.hasSuffix("mb") { w.removeLast() }
        for (a, b) in [("tch", "X"), ("sch", "sk"), ("ch", "X"), ("sh", "X"), ("th", "0"), ("ph", "f"), ("ck", "k"), ("dge", "j"), ("dg", "j"), ("gh", ""), ("q", "k"), ("x", "ks"), ("z", "s"), ("v", "f")] {
            w = w.replacingOccurrences(of: a, with: b)
        }
        var chars = Array(w)
        for (i, ch) in chars.enumerated() where ch == "c" {
            let next = i + 1 < chars.count ? chars[i + 1] : " "
            chars[i] = "eiy".contains(next) ? "s" : "k"
        }
        guard let first = chars.first else { return "" }
        var out = String(first)
        for ch in chars.dropFirst() {
            if "aeiouyhw".contains(ch) { continue }
            if out.last != ch { out.append(ch) }
        }
        return out.uppercased()
    }
}
