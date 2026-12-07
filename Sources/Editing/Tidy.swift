import Document
import Foundation

/// What Clean up reads, and what it makes of the answers. The models that answer are in `Assist`.
package enum Tidy {
    package struct Line: Equatable, Sendable {
        package let text: String
        package let start: Double, end: Double

        package init(text: String, start: Double, end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    /// Lines that would be cut, by number, and why.
    package struct Pick: Equatable, Codable, Sendable {
        package let first: Int, last: Int
        package let reason: String

        package init(first: Int, last: Int, reason: String) {
            self.first = first
            self.last = last
            self.reason = reason
        }
    }

    /// Sentences, and stretches between pauses. Long ones are split.
    package static func lines(_ words: [Word]) -> [Line] {
        var out: [Line] = [], from = 0
        for i in words.indices {
            let last = i + 1 == words.count
            guard last || i - from >= 39 || ".?!\u{2026}".contains(words[i].text.last ?? " ") || words[i + 1].start - words[i].end > 0.7 else { continue }
            out.append(.init(text: words[from...i].map(\.text).joined(separator: " "), start: words[from].start,
                             end: last ? words[i].end : max(words[i].end, min(words[i + 1].start, words[i].end + 0.15))))
            from = i + 1
        }
        return out
    }

    /// The numbers a model made up are left out, and what was picked twice is picked once.
    package static func suggestions(_ picks: [Pick], of lines: [Line]) -> [Timeline.Suggestion] {
        var used = Set<Int>(), out: [Timeline.Suggestion] = []
        for p in picks where p.first >= 0 && p.first <= p.last && p.last < lines.count {
            guard used.isDisjoint(with: p.first...p.last) else { continue }
            used.formUnion(p.first...p.last)
            let why = p.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(.init(range: .init(start: lines[p.first].start, end: lines[p.last].end), hint: .init(reason: why.isEmpty ? "Suggested" : String(why.prefix(160)), keep: nil, group: nil)))
        }
        return out.sorted { $0.range.start < $1.range.start }
    }

    /// `more`, without what `first` mostly has already.
    package static func join(_ first: [Timeline.Suggestion], _ more: [Timeline.Suggestion]) -> [Timeline.Suggestion] {
        let left = more.filter { m in
            let shared = first.reduce(0.0) { $0 + max(0, min($1.range.end, m.range.end) - max($1.range.start, m.range.start)) }
            return shared < (m.range.end - m.range.start) * 0.5
        }
        return (first + left).sorted { $0.range.start < $1.range.start }
    }

    /// Numbers in a row become one pick.
    package static func runs(_ numbers: [Int], reason: String) -> [Pick] {
        var out: [Pick] = []
        for n in numbers.sorted() {
            if let p = out.last, p.last + 1 == n { out[out.count - 1] = .init(first: p.first, last: n, reason: reason) } else { out.append(.init(first: n, last: n, reason: reason)) }
        }
        return out
    }

    // MARK: Without a model

    /// Slips that can be told from the words alone.
    package static func slips(_ lines: [Line]) -> [Pick] {
        lines.indices.compactMap { i in
            let text = lines[i].text.lowercased(), words = text.split { !$0.isLetter && $0 != "'" }.map(String.init)
            guard !words.isEmpty else { return nil }
            let plain = words.joined(separator: " ")
            if words.count <= 10, starts.contains(where: { (" " + plain + " ").contains(" " + $0 + " ") }) || words.count <= 8 && words.last == "sorry" {
                return .init(first: i, last: i, reason: "You started over")
            }
            if words.allSatisfy({ fillers.contains($0) }) { return .init(first: i, last: i, reason: "Only filler words") }
            if text.hasSuffix("...") || text.hasSuffix("\u{2026}"), words.count <= 8, i + 1 < lines.count { return .init(first: i, last: i, reason: "You broke off here") }
            return nil
        }
    }

    private static let starts = ["let me start over", "let me start again", "let me try that again", "let me try again", "let me say that again", "let me redo that", "scratch that", "start over",
                                 "i'll start again", "one more time", "what was i going to say", "what was i saying", "where was i", "i lost my train of thought", "take two"]
    private static let fillers: Set<String> = ["um", "uh", "uhm", "erm", "er", "hmm", "mm", "so", "and", "but", "like", "then", "okay"]

    // MARK: What was asked for

    package enum Wish: Equatable, Sendable {
        case tidy
        case cut(String)
        case keep(String)

        /// "Cut everything about my dog" is to cut "my dog".
        package init(_ text: String) {
            var left = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            func drop(_ pattern: String) -> Bool {
                guard let r = left.range(of: "^(?:\(pattern))(?:\\s+|$)", options: [.regularExpression, .caseInsensitive]) else { return false }
                left.removeSubrange(r)
                return true
            }
            while drop("please|can you|could you|just(?= (?:cut|remove|delete))") {}
            let keep = drop("keep only|only keep|keep just|just keep|only leave|leave only|only use|use only")
            if !keep { _ = drop("cut out|cut|remove|delete|take out|drop|get rid of|leave out") }
            _ = drop("everything|anything|all of|all|every time|any|only|the parts?|the bits?|parts?|whatever")
            _ = drop("about|where i(?:'m| am)? (?:talk|talked|talking) about|when i(?:'m| am)? (?:talk|talked|talking) about|i (?:talk|talked) about|that(?:'s| is)? about|i said about|i say about|that mentions?|to do with|on")
            self = left.isEmpty ? .tidy : keep ? .keep(left) : .cut(left)
        }
    }

    // MARK: For a model that reads all of it

    /// Line numbers that go in one request.
    package static func chunks(_ lines: [Line], limit: Int) -> [Range<Int>] {
        var out: [Range<Int>] = [], from = 0, size = 0
        for i in lines.indices {
            let n = lines[i].text.count + 8
            if size + n > limit, i > from {
                out.append(from..<i)
                (from, size) = (i, 0)
            }
            size += n
        }
        if from < lines.count { out.append(from..<lines.count) }
        return out
    }

    package static func numbered(_ lines: [Line], _ r: Range<Int>) -> String { r.map { "\($0): \(lines[$0].text)" }.joined(separator: "\n") }
}
