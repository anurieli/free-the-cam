import Document
import Foundation

/// Words, and parts of words, that say nothing.
package enum Fillers {
    /// How much to look for. Each finds what the one before does, and more.
    package enum Strength: Int, CaseIterable, Sendable { case light = 1, normal, tight }

    /// Words `first` to `last`.
    package struct Found: Codable, Equatable, Sendable {
        package var first: Int, last: Int
        package var reason: String
        /// The least `Strength` that cuts it.
        package var level: Int

        package init(first: Int, last: Int, reason: String, level: Int) {
            self.first = first
            self.last = last
            self.reason = reason
            self.level = level
        }
    }

    package static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" } }

    private static let hums: Set = ["um", "umm", "uh", "uhh", "uhm", "erm", "er", "hmm", "mm", "ah", "eh"]
    /// Said twice on purpose.
    private static let twice: Set = ["that", "had", "very", "really", "no", "yes", "yeah", "much", "many", "more", "again", "bye", "so", "far", "long", "never", "way", "ha", "okay", "blah", "in", "on", "is", "do"]
    private static let phrases: [[String]] = [["you", "know"], ["i", "mean"], ["kind", "of"], ["sort", "of"], ["like"], ["basically"], ["literally"]]

    /// What can be told from the words alone: hums, and a word said twice in a row.
    package static func sure(_ words: [Word]) -> [Found] {
        words.indices.compactMap { i in
            let w = plain(words[i].text)
            if hums.contains(w) { return .init(first: i, last: i, reason: "A hum", level: 1) }
            guard !w.isEmpty, i + 1 < words.count, words[i + 1].cut == words[i].cut, plain(words[i + 1].text) == w, !twice.contains(w), !w.contains(where: \.isNumber),
                  !".?!".contains(words[i].text.last ?? " "), words[i + 1].start - words[i].end < 0.8 else { return nil }
            return .init(first: i, last: i, reason: "Said twice in a row", level: 1)
        }
    }

    /// What may be filler, depending on what's around it.
    package static func maybe(_ words: [Word]) -> [Swift.Range<Int>] {
        var out: [Swift.Range<Int>] = [], i = 0
        while i < words.count {
            if let p = phrases.first(where: { p in i + p.count <= words.count && p.indices.allSatisfy { plain(words[i + $0].text) == p[$0] } }) {
                out.append(i..<i + p.count)
                i += p.count
            } else { i += 1 }
        }
        return out
    }

    /// Each word with its number, for a model that reads all of it.
    package static func numbered(_ words: [Word], _ r: Swift.Range<Int>) -> String {
        var out = ""
        for i in r {
            if i > r.lowerBound { out += words[i].start - words[i - 1].end > 0.6 ? "\n" : " " }
            out += "\(i):\(words[i].text)"
        }
        return out
    }

    /// Without what makes no sense, or was found twice. `first` wins.
    package static func join(_ first: [Found], _ more: [Found], in count: Int) -> [Found] {
        var used = Set<Int>()
        return (first + more).filter { f in
            guard f.first >= 0, f.first <= f.last, f.last < count, f.last - f.first < 8, used.isDisjoint(with: f.first...f.last) else { return false }
            used.formUnion(f.first...f.last)
            return true
        }.sorted { $0.first < $1.first }
    }

    /// Between two times, where it's quietest.
    static func quietest(_ from: Double, _ to: Double, near t: Double, _ peaks: [Float], _ rate: Double) -> Double {
        let a = max(0, Int((from * rate).rounded(.up))), b = min(peaks.count, Int(to * rate) + 1)
        guard a < b else { return min(max(t, from), max(from, to)) }
        let best = (a..<b).min { (peaks[$0], abs(Double($0) / rate - t)) < (peaks[$1], abs(Double($1) / rate - t)) }!
        return min(max((Double(best) + 0.5) / rate, from), to)
    }

    static let air = 0.04

    /// Where to cut so that the words around it stay whole. With `breaths`, the silence after it stays.
    package static func edges(_ start: Double, _ end: Double, after before: Double?, until next: Double?, breaths: Bool, peaks: [Float], rate: Double) -> Timeline.Range {
        let low = min(start, max((before ?? 0) + air, start - 0.1)), high = max(end, min((next ?? .infinity) - air, end + (breaths ? 0.1 : 0.8)))
        let a = quietest(low, start, near: start, peaks, rate)
        // Without breaths, right up to the next word.
        let b = !breaths && next != nil && next! - end < 0.8 ? high : quietest(end, min(high, end + 0.1), near: end, peaks, rate)
        return .init(start: a, end: max(b, a))
    }

    /// `sounds` are hums that aren't in the words.
    package static func suggestions(_ found: [Found], sounds: [Timeline.Range], in words: [Word], _ strength: Strength, breaths: Bool, peaks: [Float], rate: Double) -> [Timeline.Suggestion] {
        var out = found.filter { $0.level <= strength.rawValue }.compactMap { f -> Timeline.Suggestion? in
            guard words.indices.contains(f.first), words.indices.contains(f.last), (f.first...f.last).allSatisfy({ words[$0].cut == nil }) else { return nil }
            let before = f.first > 0 && words[f.first - 1].cut == nil ? words[f.first - 1].end : nil, next = f.last + 1 < words.count && words[f.last + 1].cut == nil ? words[f.last + 1].start : nil
            return .init(range: edges(words[f.first].start, words[f.last].end, after: before, until: next, breaths: breaths, peaks: peaks, rate: rate), hint: .init(reason: f.reason))
        }
        if strength != .light {
            for s in sounds where !out.contains(where: { $0.range.start < s.end && $0.range.end > s.start }) {
                let r = edges(s.start, s.end, after: words.last { $0.cut == nil && $0.end <= s.start }?.end, until: words.first { $0.cut == nil && $0.start >= s.end }?.start, breaths: breaths, peaks: peaks, rate: rate)
                out.append(.init(range: r, hint: .init(reason: "Sounds like um")))
            }
        }
        return out.sorted { $0.range.start < $1.range.start }
    }
}
