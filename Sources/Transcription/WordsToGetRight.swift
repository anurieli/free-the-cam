import Document
import Foundation
import Speech

/// One word or short phrase the speech model tends to get wrong, and what it writes instead.
package struct WordToGetRight: Codable, Equatable, Identifiable {
    package var id: UUID
    package var word: String
    /// Comma separated.
    package var alsoHeard: String
    /// The person wrote `alsoHeard` themself, so it is replaced wherever it is heard. false: it came with the app, and
    /// only counts where the take's script shows the word is meant.
    package var typed: Bool

    package init(id: UUID = UUID(), word: String, alsoHeard: String = "", typed: Bool = true) {
        self.id = id
        self.word = word
        self.alsoHeard = alsoHeard
        self.typed = typed
    }

    private enum CodingKeys: String, CodingKey { case id, word, alsoHeard, typed }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        word = try c.decode(String.self, forKey: .word)
        alsoHeard = try c.decodeIfPresent(String.self, forKey: .alsoHeard) ?? ""
        typed = try c.decodeIfPresent(Bool.self, forKey: .typed) ?? true
    }

    /// The single words in `alsoHeard`. A phrase is left out: it can't be put on one word without changing a time.
    package var variants: [String] {
        alsoHeard.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.contains(where: \.isWhitespace) }
    }
}

/// Fixes names and words the speech model mishears. It changes the text of a word and nothing else: never its times,
/// never how many words there are. The transcript on disk is not touched, so this is done each time it is read.
package enum WordsToGetRight {
    package static let key = "wordsToGetRight"
    /// Where the list is kept. Tests keep it somewhere of their own.
    package nonisolated(unsafe) static var home = UserDefaults.standard
    /// Posted when the list is saved, so open takes read their words again.
    package static let changed = Notification.Name("WordsToGetRightChanged")

    package static var prefilled: [WordToGetRight] {
        [
            .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, word: "Claude", alsoHeard: "cloth, clod", typed: false),
            .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, word: "phishing", alsoHeard: "fishing", typed: false),
            .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!, word: "Free the Cam", alsoHeard: "", typed: false),
        ]
    }

    // MARK: Saved

    /// The prefilled list until the person changes it.
    package static func load(_ defaults: UserDefaults = home) -> [WordToGetRight] {
        guard let data = defaults.data(forKey: key), let list = try? JSONDecoder().decode([WordToGetRight].self, from: data) else { return prefilled }
        return list
    }

    package static func save(_ list: [WordToGetRight], to defaults: UserDefaults = home) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: key) }
        if defaults === home { NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// For the speech recognizer, when it takes hints.
    package static func hints(_ list: [WordToGetRight] = load()) -> [String] {
        var seen = Set<String>()
        return list.map { $0.word.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Apple's speech model takes the words as hints. Bark has no way to: FluidAudio's word boosting needs a second model
    /// that is not on this Mac, and nothing is downloaded for it.
    @available(macOS 26, *)
    static func give(_ analyzer: SpeechAnalyzer) async {
        let hints = hints()
        guard !hints.isEmpty else { return }
        let context = AnalysisContext()
        context.contextualStrings[.general] = hints
        try? await analyzer.setContext(context)
    }

    /// `words` as the person wants them. Make no change when there is nothing to do.
    package static func apply(_ words: [Word], script: [String]?, defaults: UserDefaults = home) -> [Word] {
        correct(words, list: load(defaults), script: script)
    }

    // MARK: Correcting

    static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The word without the punctuation around it.
    static func parts(_ text: String) -> (lead: String, core: String, trail: String) {
        guard let first = text.firstIndex(where: { $0.isLetter || $0.isNumber }), let last = text.lastIndex(where: { $0.isLetter || $0.isNumber }) else { return ("", text, "") }
        return (String(text[..<first]), String(text[first...last]), String(text[text.index(after: last)...]))
    }

    /// `replacement`, written the way `old` was: SHOUTED, Capitalized or plain. A name that has capitals of its own keeps them.
    static func styled(_ replacement: String, like old: String, keepsCase: Bool) -> String {
        let letters = old.filter(\.isLetter)
        if letters.count > 1, letters.allSatisfy(\.isUppercase) { return replacement.uppercased() }
        if keepsCase { return replacement }
        if let f = old.first, f.isUppercase, let r = replacement.first { return r.uppercased() + replacement.dropFirst() }
        return replacement
    }

    package static func correct(_ words: [Word], list: [WordToGetRight], script: [String]?) -> [Word] {
        guard !words.isEmpty else { return words }
        var out = words
        let tokens = scriptTokens(script)
        let meant = Set(tokens.map(\.plain))

        // What the person asked for.
        var rules: [String: (text: String, always: Bool)] = [:]
        for entry in list {
            let wanted = entry.word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !wanted.isEmpty, !wanted.contains(where: \.isWhitespace) else { continue }
            let key = plain(wanted)
            for variant in entry.variants where plain(variant) != key && !plain(variant).isEmpty {
                // With the script, the word is known to be meant. Without it, only what the person typed counts.
                guard entry.typed || meant.contains(key) else { continue }
                if let old = rules[plain(variant)], old.always || !entry.typed { continue }
                rules[plain(variant)] = (wanted, entry.typed)
            }
        }
        if !rules.isEmpty {
            for i in out.indices {
                let p = parts(out[i].text)
                guard let rule = rules[plain(p.core)] else { continue }
                out[i].text = p.lead + styled(rule.text, like: p.core, keepsCase: rule.text.contains(where: \.isUppercase)) + p.trail
            }
        }
        if !tokens.isEmpty { fix(&out, by: tokens) }
        return out
    }

    // MARK: The script as evidence

    struct Token {
        let plain: String
        let core: String
        let sentenceStart: Bool
        /// Capitals that are part of the word, not just the start of a sentence.
        var proper: Bool { core.dropFirst().contains(where: \.isUppercase) || (core.first?.isUppercase == true && !sentenceStart) }
    }

    static func scriptTokens(_ lines: [String]?) -> [Token] {
        var out: [Token] = []
        var start = true
        for line in lines ?? [] {
            for raw in line.split(whereSeparator: \.isWhitespace) {
                let p = parts(String(raw))
                let key = plain(p.core)
                if !key.isEmpty { out.append(Token(plain: key, core: p.core, sentenceStart: start)) }
                start = p.trail.contains { ".?!".contains($0) }
            }
            start = true
        }
        return out
    }

    /// Longest alignment this will try, in cells.
    static let most = 30_000_000

    /// Where the transcript and the script line up and one word is a different word that sounds like the script's, with
    /// the same words on both sides, the script's word is used. Nothing else: no word is added, taken out or moved.
    static func fix(_ words: inout [Word], by script: [Token]) {
        let a = words.map { plain($0.text) }, b = script.map(\.plain)
        let n = a.count, m = b.count
        guard n >= 3, m >= 3, n * m <= most else { return }
        let width = m + 1
        // 0 across, 1 from above, 2 from the left. The script may begin and end anywhere: it is a part of it that was read.
        var how = [UInt8](repeating: 0, count: (n + 1) * width)
        var prev = [Int32](repeating: 0, count: width), row = prev
        for i in 1...n {
            row[0] = Int32(i) * 2
            how[i * width] = 1
            for j in 1...m {
                // Another word counts less than one left out and one put in. How words sound is only looked at afterward: here it would take seconds.
                let across = prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 3)
                let above = prev[j] + 2, left = row[j - 1] + 2
                if across <= above, across <= left { row[j] = across; how[i * width + j] = 0 }
                else if above <= left { row[j] = above; how[i * width + j] = 1 }
                else { row[j] = left; how[i * width + j] = 2 }
            }
            swap(&prev, &row)
        }
        var j = (0...m).min { prev[$0] < prev[$1] || (prev[$0] == prev[$1] && $0 > $1) } ?? m
        var at = [Int](repeating: -1, count: n)
        var i = n
        while i > 0 {
            if j == 0 { break }
            switch how[i * width + j] {
            case 0: at[i - 1] = j - 1; i -= 1; j -= 1
            case 1: i -= 1
            default: j -= 1
            }
        }
        for i in 1..<n - 1 {
            let j = at[i]
            guard j > 0, j < m - 1, a[i] != b[j], at[i - 1] == j - 1, at[i + 1] == j + 1, a[i - 1] == b[j - 1], a[i + 1] == b[j + 1],
                  !a[i].contains(where: \.isNumber), !b[j].contains(where: \.isNumber), sounds(a[i], b[j]) else { continue }
            let p = parts(words[i].text), token = script[j]
            let core = token.proper ? token.core : token.core.lowercased()
            words[i].text = p.lead + styled(core, like: p.core, keepsCase: token.proper) + p.trail
        }
    }

    // MARK: Sounds like

    /// Close enough in letters or in sound that one could be heard as the other. Short words never count.
    static func sounds(_ x: String, _ y: String) -> Bool {
        guard x != y, x.count >= 4, y.count >= 4 else { return false }
        let longest = max(x.count, y.count)
        if distance(x, y) <= max(1, longest * 3 / 10) { return true }
        return longest <= 7 && abs(x.count - y.count) <= 2 && x.first == y.first && soundex(x) == soundex(y)
    }

    static func distance(_ x: String, _ y: String) -> Int {
        let a = Array(x), b = Array(y)
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...b.count { row[j] = min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            prev = row
        }
        return prev[b.count]
    }

    /// American Soundex, with "ph" as "f".
    static func soundex(_ text: String) -> String {
        let letters = Array(text.lowercased().replacingOccurrences(of: "ph", with: "f").filter { $0.isLetter && $0.isASCII })
        guard let first = letters.first else { return "" }
        func code(_ c: Character) -> Character? {
            switch c {
            case "b", "f", "p", "v": return "1"
            case "c", "g", "j", "k", "q", "s", "x", "z": return "2"
            case "d", "t": return "3"
            case "l": return "4"
            case "m", "n": return "5"
            case "r": return "6"
            default: return nil
            }
        }
        var out = String(first).uppercased(), last = code(first)
        for c in letters.dropFirst() {
            let k = code(c)
            if let k, k != last { out.append(k) }
            if c != "h", c != "w" { last = k }
            if out.count == 4 { break }
        }
        return out.padding(toLength: 4, withPad: "0", startingAt: 0)
    }
}
