import Document
import Foundation

/// Several tries at the same line, found one cut at a time, put together as one group.
/// A find says "cut this, keep that". Cuts that keep the same try, or keep what another cut takes out, are tries at one line.
package enum Retakes {
    /// One try at the line.
    package struct Try: Equatable, Identifiable {
        package var range: Timeline.Range
        /// The cut that takes it out. nil: this is the one that stays.
        package var cut: UUID?
        package var kept: Bool { cut == nil }
        package var id: String { cut?.uuidString ?? "kept \(range.start)" }
    }

    package struct Group: Equatable, Identifiable {
        /// In the order they were said.
        package var tries: [Try]
        /// The cuts that take the other tries out, in the order they were given.
        package var cuts: [Timeline.Cut]
        /// Where the try that stays is, as the cuts say it.
        package var kept: Timeline.Range
        /// What the AI said about an earlier try, if it did.
        package var better: String?

        package var id: UUID { cuts[0].id }
        package var ranges: [Timeline.Range] { tries.map(\.range) }

        /// "Said twice, kept the last", "Said 3 times, kept the 2nd".
        package var title: String {
            let said = tries.count == 2 ? "Said twice" : "Said \(tries.count) times"
            guard let i = tries.firstIndex(where: { $0.kept && $0.range.start == kept.start }) ?? tries.firstIndex(where: \.kept) else { return said }
            return said + ", kept " + (i == tries.count - 1 ? "the last" : i == 0 ? "the first" : "the " + Self.ordinal(i + 1))
        }

        private static func ordinal(_ n: Int) -> String { n == 2 ? "2nd" : n == 3 ? "3rd" : "\(n)th" }
    }

    /// What is listed: a group, or a cut that has no other try to be grouped with.
    package enum Row: Identifiable {
        case one(Timeline.Cut), group(Group)

        package var id: UUID {
            switch self {
            case let .one(c): return c.id
            case let .group(g): return g.id
            }
        }
        package var cuts: [Timeline.Cut] {
            switch self {
            case let .one(c): return [c]
            case let .group(g): return g.cuts
            }
        }
        package var start: Double {
            switch self {
            case let .one(c): return c.start
            case let .group(g): return g.tries[0].range.start
            }
        }
    }

    /// The same stretch, give or take the edges: they share at least half of the shorter one.
    static func same(_ a: Timeline.Range, _ b: Timeline.Range) -> Bool {
        let shared = min(a.end, b.end) - max(a.start, b.start), shorter = min(a.length, b.length)
        return shorter > 0 && shared >= shorter * 0.5
    }

    /// Cuts that keep something, linked into groups. Cuts with nothing to keep, and links that make no sense, are left out.
    package static func groups(_ cuts: [Timeline.Cut]) -> [Group] {
        let all = cuts.filter { $0.fill == nil && $0.gone != true && $0.hint?.keep != nil }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        var parent = Array(all.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        func range(_ c: Timeline.Cut) -> Timeline.Range { .init(start: c.start, end: c.end) }
        for i in all.indices {
            for j in all.indices where j > i {
                let a = all[i], b = all[j], ka = a.hint!.keep!, kb = b.hint!.keep!
                let linked = (a.hint?.group != nil && a.hint?.group == b.hint?.group) || same(ka, kb) || same(ka, range(b)) || same(range(a), kb)
                if linked { parent[root(j)] = root(i) }
            }
        }
        var out: [Group] = []
        for r in Set(all.indices.map(root)).sorted() {
            let members = all.indices.filter { root($0) == r }.map { all[$0] }
            if let g = group(members) { out.append(g) }
        }
        return out.sorted { $0.tries[0].range.start < $1.tries[0].range.start }
    }

    private static func group(_ members: [Timeline.Cut]) -> Group? {
        let cutRanges = members.map { Timeline.Range(start: $0.start, end: $0.end) }
        // Two cuts that are the same stretch are not two tries.
        for i in cutRanges.indices { for j in cutRanges.indices where j > i && same(cutRanges[i], cutRanges[j]) { return nil } }
        // What stays: the kept ranges that no cut takes out. The one most cuts point at is the one that counts.
        var stays: [(range: Timeline.Range, votes: Int)] = []
        for k in members.compactMap({ $0.hint?.keep }) where !cutRanges.contains(where: { same($0, k) }) {
            if let i = stays.firstIndex(where: { same($0.range, k) }) { stays[i].votes += 1 } else { stays.append((k, 1)) }
        }
        guard let main = stays.max(by: { ($0.votes, $0.range.start) < ($1.votes, $1.range.start) }) else { return nil }
        let tries = (members.map { Try(range: .init(start: $0.start, end: $0.end), cut: $0.id) } + stays.map { Try(range: $0.range, cut: nil) }).sorted { $0.range.start < $1.range.start }
        return Group(tries: tries, cuts: members, kept: main.range, better: members.compactMap { $0.hint?.better }.first)
    }

    /// In the order they were said: groups, and the cuts that stand alone.
    package static func rows(_ cuts: [Timeline.Cut]) -> [Row] {
        let made = groups(cuts), inGroup = Set(made.flatMap { $0.cuts.map(\.id) })
        let rows = made.map { Row.group($0) } + cuts.filter { !inGroup.contains($0.id) }.map { Row.one($0) }
        return rows.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    /// How many a list shows: a group is one.
    package static func count(_ cuts: [Timeline.Cut]) -> Int { rows(cuts).count }

    /// This cut's try stays, and the one that stayed is cut in its place. Every cut of the group is told, so all of them keep the same one.
    /// The AI's note about an earlier try is gone: the person decided.
    @discardableResult package static func keep(_ id: UUID, in cuts: inout [Timeline.Cut]) -> Timeline.Range? {
        guard let i = cuts.firstIndex(where: { $0.id == id }), let g = groups(cuts).first(where: { $0.cuts.contains { $0.id == id } }) else { return nil }
        let mine = Timeline.Range(start: cuts[i].start, end: cuts[i].end), shared = cuts[i].hint?.group ?? UUID()
        cuts[i].start = g.kept.start
        cuts[i].end = g.kept.end
        for j in cuts.indices where g.cuts.contains(where: { $0.id == cuts[j].id }) {
            guard var hint = cuts[j].hint else { continue }
            hint.keep = mine
            hint.group = shared
            hint.better = nil
            if hint.reason.hasPrefix("Said again at ") { hint.reason = "Said again at " + Timeline.clock(mine.start) }
            cuts[j].hint = hint
        }
        cuts.sort { $0.start < $1.start }
        return g.kept
    }
}
