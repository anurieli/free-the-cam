import Document
import Foundation

/// Finds what was said more than once, close together.
package enum Repeats {
    package struct Rule: Equatable {
        /// Seconds between one try and the next.
        package var within: Double
        /// How much of the words have to be the same, from 0 to 1.
        package var alike: Double

        package init(within: Double = 60, alike: Double = 0.7) {
            self.within = within
            self.alike = alike
        }
    }

    /// Word numbers of each try, in order. `keep` is the one worth keeping: the last whole one.
    package struct Found: Equatable {
        package let tries: [Range<Int>]
        package let keep: Int
    }

    static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// `words` are in order, without the ones that are cut already.
    package static func find(in words: [Word], _ rule: Rule = .init()) -> [Found] {
        let all = words.map { plain($0.text) }
        let parts = phrases(words, all)
        var used = Set<Int>(), out: [Found] = []
        for i in parts.indices where !used.contains(i) {
            var tries = [i]
            for j in (i + 1)..<max(i + 1, parts.count) where !used.contains(j) {
                guard words[parts[j].lowerBound].start - words[parts[tries.last!].upperBound - 1].end <= rule.within else { break }
                // Two words are only a stumble if they're said again at once.
                if parts[tries.last!].count == 2 || parts[j].count == 2 {
                    let a = parts[tries.last!], whole = words[a.upperBound - 1].text.last.map { ".?!".contains($0) } ?? false
                    guard a.upperBound == parts[j].lowerBound, !whole, words[parts[j].lowerBound].start - words[a.upperBound - 1].end < 1.5 else { continue }
                }
                if tries.contains(where: { same(all[parts[$0]], all[parts[j]], rule.alike) }) { tries.append(j) }
            }
            guard tries.count > 1 else { continue }
            used.formUnion(tries)
            let longest = tries.map { parts[$0].count }.max()!
            let keep = tries.lastIndex { Double(parts[$0].count) >= Double(longest) * 0.7 }!
            out.append(.init(tries: tries.map { parts[$0] }, keep: keep))
        }
        return out
    }

    /// Sentences, and stretches between pauses. Starting the same words again also starts a new one.
    static func phrases(_ words: [Word], _ all: [String]) -> [Range<Int>] {
        var ends: Set<Int> = [words.count]
        for i in words.indices.dropFirst() {
            let before = words[i - 1]
            if let last = before.text.last, ".?!\u{2026}".contains(last) || words[i].start - before.end > 0.7 || before.cut != words[i].cut { ends.insert(i) }
        }
        let pauses = ends
        for i in words.indices {
            for k in (i + 2)..<max(i + 2, min(i + 14, all.count - 2)) where all[i..<i + 3].elementsEqual(all[k..<k + 3]) || k <= i + 3 && all[i].count + all[i + 1].count > 5 && all[i..<i + 2].elementsEqual(all[k..<k + 2]) {
                // Not "very, very, very", or one that runs into the next sentence.
                guard Set(all[i..<k]).count > 1, !(i + 1...k).contains(where: pauses.contains) else { continue }
                // Where the same words begin, not in the middle of them.
                if i > 0, !pauses.contains(i), all[i - 1] == all[k - 1] { break }
                ends.insert(i)
                ends.insert(k)
                break
            }
        }
        var out: [Range<Int>] = [], from = 0
        for end in ends.sorted() where end > from {
            out.append(from..<end)
            from = end
        }
        return out
    }

    private static func same(_ a: ArraySlice<String>, _ b: ArraySlice<String>, _ alike: Double) -> Bool {
        let (short, long) = a.count <= b.count ? (Array(a), Array(b)) : (Array(b), Array(a))
        guard short.count >= 3 || short.count == 2 && long.count >= 2 && Array(long.prefix(2)) == short && short.joined().count > 5 else { return false }
        // "I think that" starts too much.
        guard short.joined().count >= 8 || short.count == 2 else { return false }
        // Broken off: the start of the other one. Otherwise, all of both.
        if Double(short.count) < Double(long.count) * 0.6 {
            return Double(common(short, Array(long.prefix(short.count + 2)))) >= Double(short.count) * max(alike, short.count < 5 ? 0.99 : 0.75)
        }
        // Few words: "no experts, no managers" is a list, not a second try.
        return Double(common(short, long)) >= Double(short.count) * (short.count < 6 ? max(alike, 0.85) : alike) && Double(common(short, long)) >= Double(long.count) * alike * 0.75
    }

    /// How many words are the same, in the same order.
    private static func common(_ a: [String], _ b: [String]) -> Int {
        var row = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var corner = 0
            for (j, y) in b.enumerated() {
                let up = row[j + 1]
                row[j + 1] = x == y ? corner + 1 : max(up, row[j])
                corner = up
            }
        }
        return row[b.count]
    }
}
