import Foundation
import Transcription

/// Decides which script line the speaker is on from what the recogniser has heard.
/// Pure logic: no audio, no UI.
///
/// Feed it every partial transcript with `update`. Words are consumed once: after a move,
/// only words past the ones that caused it can cause the next.
struct LineMatcher {
    static let maxSkip = 3

    private(set) var line = 0

    private let script: [[Token]]
    /// Latest transcript of the running request, normalised.
    private var words: [String] = []
    /// How many of `words` are used up.
    private var consumed = 0
    /// Unused words from a transcript that has since been replaced.
    private var carry: [String] = []

    struct Token: Equatable {
        let text: String
        let weight: Int
        var isContent: Bool { weight > 1 }
        init(_ text: String) {
            self.text = text
            weight = LineMatcher.common.contains(text) ? 1 : 4
        }
    }

    init(lines: [String], line: Int = 0) {
        script = lines.map { Self.normalize($0).map(Token.init) }
        self.line = lines.isEmpty ? 0 : min(max(line, 0), lines.count - 1)
    }

    /// The user moved by hand. Everything heard so far is spent.
    mutating func reset(to line: Int) {
        self.line = script.isEmpty ? 0 : min(max(line, 0), script.count - 1)
        consumed = words.count
        carry = []
    }

    /// A new recognition request starts from an empty transcript.
    mutating func beginTranscript() {
        carry = Array(heard.suffix(20))
        words = []
        consumed = 0
    }

    /// Takes the full transcript so far. Returns the new line, or nil to stay.
    mutating func update(transcript: String) -> Int? {
        let new = Self.normalize(transcript)
        guard !new.isEmpty, !script.isEmpty else { return nil }
        if isRestart(new) { beginTranscript() }
        words = new
        // A revision can shorten the transcript.
        consumed = min(consumed, words.count)

        let start = line
        for _ in 0..<Self.maxSkip {
            guard line < script.count - 1, let move = decide(heard) else { break }
            guard move.line - start <= Self.maxSkip else { break }
            line = move.line
            consume(move.used)
        }
        return line == start ? nil : line
    }

    // MARK: Transcript bookkeeping

    private var heard: [String] { carry + words[consumed...] }

    private mutating func consume(_ count: Int) {
        let fromCarry = min(count, carry.count)
        carry.removeFirst(fromCarry)
        consumed = min(words.count, consumed + count - fromCarry)
    }

    /// The on-device recogniser drops earlier text after a long pause without saying so.
    /// A normal revision keeps most of the beginning.
    private func isRestart(_ new: [String]) -> Bool {
        guard words.count >= 4 else { return false }
        let window = min(4, new.count)
        let kept = new.prefix(window).filter { words.prefix(window + 2).contains($0) }.count
        if new.count < words.count { return kept * 2 < window || (new.count * 2 < words.count && kept < window) }
        return window == 4 && kept == 0
    }

    // MARK: Deciding

    private struct Move { let line: Int; let used: Int }

    private func decide(_ all: [String]) -> Move? {
        guard !all.isEmpty else { return nil }
        let current = script[line]
        if current.isEmpty { return Move(line: line + 1, used: 0) }

        let window = max(24, current.count * 3)
        let dropped = max(0, all.count - window)
        let heard = Array(all.suffix(window))

        let pairs = Self.align(current, heard)
        if let used = finished(current, heard, pairs) { return Move(line: line + 1, used: dropped + used) }
        if let move = skip(current, heard, pairs) { return Move(line: move.line, used: dropped + move.used) }
        return nil
    }

    /// Has the speaker reached the end of the line? Returns how many heard words that took.
    private func finished(_ tokens: [Token], _ heard: [String], _ pairs: [Pair]) -> Int? {
        guard let lastContent = tokens.lastIndex(where: \.isContent) else {
            // Only common words ("That's it."): they must come together and right away.
            let texts = tokens.map(\.text)
            guard heard.count >= texts.count else { return nil }
            for i in 0...min(heard.count - texts.count, 2) where Array(heard[i..<(i + texts.count)]) == texts {
                return i + texts.count
            }
            return nil
        }
        guard let lastPair = pairs.last else { return nil }
        let total = tokens.reduce(0) { $0 + $1.weight }
        let got = pairs.reduce(0) { $0 + tokens[$1.token].weight }
        let contentHits = pairs.filter { tokens[$0.token].isContent }.count
        guard contentHits > 0 else { return nil }
        let covered = Double(got) / Double(total)

        // The final words, said one after the other, are enough even if the start was ad-libbed.
        let strongTail = endsWithRun(tokens, heard, pairs)

        if pairs.contains(where: { $0.token == lastContent }) {
            let closeEnough = tokens.count - 1 - lastPair.token <= 1
            if closeEnough && (covered >= 0.5 || strongTail) { return lastPair.heard + 1 }
        }
        // The last word or two were misheard, but that many words were spoken.
        let left = tokens.count - 1 - lastPair.token
        if covered >= 0.6, contentHits >= 2, left <= 2, heard.count - 1 - lastPair.heard >= left {
            return lastPair.heard + 1 + left
        }
        return nil
    }

    private func endsWithRun(_ tokens: [Token], _ heard: [String], _ pairs: [Pair]) -> Bool {
        let run = pairs.suffix(3)
        guard tokens.count >= 4, run.count == 3, let a = run.first, let b = run.last else { return false }
        return b.token == tokens.count - 1 && b.token - a.token == 2 && b.heard - a.heard == 2
            && run.filter { tokens[$0.token].isContent }.count >= 2
    }

    /// Is the speaker clearly already inside one of the next lines?
    private func skip(_ current: [Token], _ heard: [String], _ currentPairs: [Pair]) -> Move? {
        let total = current.reduce(0) { $0 + $1.weight }
        let got = currentPairs.reduce(0) { $0 + current[$1.token].weight }
        let wellInto = got * 10 >= total * 4
        let overdue = heard.count >= current.count + 5

        for distance in 1...Self.maxSkip {
            let index = line + distance
            guard index < script.count else { break }
            let target = script[index]
            // Recent words only, so scattered matches in a long ad-lib do not add up.
            let recentCount = min(heard.count, 14)
            let offset = heard.count - recentCount
            let recent = Array(heard.suffix(recentCount))
            let goal = distance == 1 ? Array(target.prefix(7)) : target
            guard let pairs = Self.compact(Self.align(goal, recent)), let first = pairs.first, let last = pairs.last
            else { continue }

            let content = pairs.filter { goal[$0.token].isContent }.count
            let weight = pairs.reduce(0) { $0 + goal[$1.token].weight }
            let goalWeight = goal.reduce(0) { $0 + $1.weight }
            let unbroken = last.heard - first.heard == pairs.count - 1
            // A short line said in full, word for word.
            let whole = pairs.count == goal.count && unbroken && content >= 1
            var strong: Bool
            if distance == 1 {
                strong = (pairs.count >= 3 && content >= 2)
                    || (wellInto && pairs.count >= 2 && content >= 1 && first.token <= 1 && unbroken)
                    || (wellInto && whole)
            } else {
                strong = pairs.count >= 4 && content >= 3 && weight * 10 >= goalWeight * 6
            }
            // The speaker has said far more than this line holds, so we are probably lost
            // on it: accept a little less, or following never recovers.
            if !strong && overdue {
                strong = (pairs.count >= 3 && content >= 2 && weight * 10 >= goalWeight * 5)
                    || (whole && (content >= 2 || pairs.count >= 3))
            }
            guard strong else { continue }

            // The same words must not be explained just as well by a line the speaker would pass.
            let span = Array(recent[first.heard...last.heard])
            let rival = (line..<index).map { i in
                Self.align(script[i], span).reduce(0) { $0 + script[i][$1.token].weight }
            }.max() ?? 0
            guard rival * 2 < weight else { continue }
            // Leave the matched words unused, so they also count toward finishing that line.
            return Move(line: index, used: offset + first.heard)
        }
        return nil
    }

    // MARK: Alignment

    struct Pair: Equatable { let token: Int; let heard: Int }

    /// Best in-order matching by weight (weighted longest common subsequence).
    /// Ties go to the earliest script word, so a repeated word does not look like the line's end.
    static func align(_ tokens: [Token], _ heard: [String]) -> [Pair] {
        let n = tokens.count, m = heard.count
        guard n > 0, m > 0 else { return [] }
        var f = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        var same = [[Bool]](repeating: [Bool](repeating: false, count: m), count: n)
        for i in 0..<n {
            for j in 0..<m {
                same[i][j] = similar(tokens[i], heard[j])
                f[i + 1][j + 1] = max(f[i][j + 1], f[i + 1][j], same[i][j] ? f[i][j] + tokens[i].weight : 0)
            }
        }
        var pairs: [Pair] = []
        var i = n, j = m
        while i > 0, j > 0 {
            if f[i - 1][j] == f[i][j] { i -= 1 }
            else if f[i][j - 1] == f[i][j] { j -= 1 }
            else { pairs.append(Pair(token: i - 1, heard: j - 1)); i -= 1; j -= 1 }
        }
        return pairs.reversed()
    }

    /// The longest stretch of pairs with at most one stray heard word between neighbours.
    private static func compact(_ pairs: [Pair]) -> [Pair]? {
        var best: [Pair] = [], run: [Pair] = []
        for p in pairs {
            if let last = run.last, p.heard - last.heard > 2 { run = [] }
            run.append(p)
            if run.count >= best.count { best = run }
        }
        return best.isEmpty ? nil : best
    }

    static func similar(_ token: Token, _ word: String) -> Bool {
        if token.text == word { return true }
        guard token.isContent, !common.contains(word) else { return false }
        let a = token.text, b = word
        let shorter = min(a.count, b.count), longer = max(a.count, b.count)
        guard shorter >= 4, longer - shorter <= 3 else { return false }
        if stem(a) == stem(b) { return true }
        // Short words that differ by a letter are usually different words (hard, card).
        let allowed = longer >= 8 ? 2 : (longer >= 6 ? 1 : 0)
        return allowed > 0 && distance(Array(a), Array(b)) <= allowed
    }

    private static func stem(_ w: String) -> String {
        for suffix in ["ing", "ed", "es", "s"] where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            return String(w.dropLast(suffix.count))
        }
        return w
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let next = min(row[j] + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = row[j]
                row[j] = next
            }
        }
        return row[b.count]
    }

    // MARK: Words

    static func normalize(_ text: String) -> [String] {
        var s = text.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
        for mark in ["'", "\u{2019}", "\u{2018}"] { s = s.replacingOccurrences(of: mark, with: "") }
        return s.split { !($0.isLetter || $0.isNumber) }.map { numbers[String($0)] ?? String($0) }
    }

    private static let numbers: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7",
        "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12", "fifteen": "15", "twenty": "20",
        "thirty": "30", "forty": "40", "fifty": "50", "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90",
    ]

    static let common: Set<String> = Set("""
    a an the and or but so if then than as at by for from in into of off on onto out over to up down with about after \
    before i im ive id ill me my mine you your youre youve youll we were weve our us he hes she shes her him his it its \
    they theyre them their this that thats these those there theres here is isnt am are arent was wasnt be been being do \
    dont does doesnt did didnt have havent has had will wont would can cant could should not no yes just really very too \
    also even all any some more what when where which who why how like get got go going gonna know now well okay ok um uh \
    yeah 1 thing things something anything everything way because
    """.split { $0 == " " || $0 == "\n" }.map(String.init))
}
