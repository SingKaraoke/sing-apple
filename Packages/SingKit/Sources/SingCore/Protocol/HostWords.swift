import Foundation

/// The Mac sends its messages in English and the quiz speaks French: each screen shows both in its own language.
public enum HostWords {
    /// The language this app is shown in.
    public static let french = (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("fr")

    /// A sentence received from the Mac, in this screen's language; unknown ones are shown as they came.
    public static func show(_ text: String) -> String { show(text, french: french) }

    /// A sentence of the quiz's own screens, written in French.
    public static func quiz(_ text: String) -> String { french ? text : translate(text, quizTable, shortest: 0) }

    public static func show(_ text: String, french: Bool) -> String {
        // Very short patterns such as "{} mots" could match a song title, so they are left to the quiz's own screens.
        french ? translate(text, hostTable, shortest: 4) : translate(text, quizTable, shortest: 10)
    }

    struct Table: Sendable {
        var exact: [String: String]
        /// Longest first, so the most precise sentence wins.
        var patterns: [(parts: [String], out: String, size: Int)]

        init(_ d: [String: String]) {
            exact = d
            patterns = d.filter { $0.key.contains("{}") }
                .map { (parts: $0.key.components(separatedBy: "{}"), out: $0.value, size: $0.key.count) }
                .sorted { ($0.size, $0.parts.joined()) > ($1.size, $1.parts.joined()) }
        }
    }

    static let hostTable = Table(host)
    static let quizTable = Table(quiz)

    static func translate(_ text: String, _ table: Table, shortest: Int) -> String {
        if let t = table.exact[text] { return t }
        for p in table.patterns where p.size - 2 * (p.parts.count - 1) >= shortest {
            guard let args = match(text, p.parts) else { continue }
            var out = p.out
            for a in args {
                guard let r = out.range(of: "{}") else { break }
                // A name stays as it is; a word of ours inside the sentence ("rhythm") is shown in the same language.
                out.replaceSubrange(r, with: (table.exact[a] ?? a).replacingOccurrences(of: "{}", with: "{ }"))
            }
            return out
        }
        return text
    }

    /// The parts of `text` that stand where the pattern has "{}", or nil when it is another sentence.
    static func match(_ text: String, _ parts: [String]) -> [String]? {
        guard let first = parts.first, let last = parts.last, text.count >= parts.reduce(0, { $0 + $1.count }), text.hasPrefix(first), text.hasSuffix(last) else { return nil }
        var rest = text.dropFirst(first.count).dropLast(last.count)
        var args: [String] = []
        for p in parts.dropFirst().dropLast() {
            guard let r = rest.range(of: p) else { return nil }
            args.append(String(rest[..<r.lowerBound]))
            rest = rest[r.upperBound...]
        }
        args.append(String(rest))
        return args.contains("") ? nil : args
    }
}

/// A sentence of the quiz, in the language of the app.
public func say(_ french: String) -> String { HostWords.quiz(french) }
