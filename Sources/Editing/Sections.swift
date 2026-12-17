import Document
import Foundation

package extension Timeline {
    /// A block that can be moved, copied and trimmed: a stretch of the recording, or something put in by the cut with this id.
    enum Section: Hashable { case clip(Range), part(UUID) }

    /// Where a section is on the timeline.
    struct Block: Equatable {
        package let section: Section
        package let view: Double, length: Double
        package var end: Double { view + length }
    }

    /// The kept parts, also divided where something was put in.
    func clips(in length: Double, _ axis: Axis) -> [Range] {
        let points = Set(axis.inserts.map(\.at)).sorted()
        return clips(in: length).flatMap { r -> [Range] in
            let at = [r.start] + points.filter { $0 > r.start && $0 < r.end } + [r.end]
            return zip(at, at.dropFirst()).map { .init(start: $0, end: $1) }
        }
    }

    /// Left to right.
    func sections(in length: Double, _ axis: Axis) -> [Block] {
        func span(_ s: Section, _ r: Range) -> Block {
            let from = axis.view(r.start) + axis.added(at: r.start)
            return .init(section: s, view: from, length: max(0, axis.view(r.end) - from))
        }
        let all = clips(in: length, axis).map { span(.clip($0), $0) } + axis.inserts.map { Block(section: .part($0.id), view: $0.view, length: $0.length) }
        return all.filter { $0.length > 0 }.sorted { $0.view < $1.view }
    }

    // MARK: Moving

    /// Parts put in at the same point play in the order of `cuts`.
    private mutating func put(_ cut: Cut, before target: Section?, in length: Double) {
        var cut = cut
        func at(_ t: Double) { cut.start = t; cut.end = t }
        if case let .part(id)? = target, let i = cuts.firstIndex(where: { $0.id == id }), cuts[i].isInsert {
            at(cuts[i].start)
            return cuts.insert(cut, at: i)
        }
        switch target {
        case let .clip(r)?: at(r.start)
        case let .part(id)?: at(cuts.first { $0.id == id }?.start ?? length)
        case nil: at(length)
        }
        cuts.append(cut)
        cuts = cuts.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
    }

    /// Puts footage in before `target`, one after the other, and cuts nothing. nil: at the end. What follows plays later.
    @discardableResult mutating func insert(_ all: [(name: String, fill: Fill)], before target: Section?, in length: Double) -> [UUID] {
        all.map { one in
            let new = Cut(start: 0, end: 0, why: one.name, fill: one.fill)
            put(new, before: target, in: length)
            return new.id
        }
    }

    /// What is put in somewhere else. The recording stays as it is, so it's only shown there.
    private func content(of s: Section) -> Fill? {
        switch s {
        case let .clip(r): return .init(file: Fill.here, parts: [r], whole: r)
        case let .part(id): return cuts.first { $0.id == id }?.fill
        }
    }

    /// nil: to the end.
    @discardableResult mutating func move(_ s: Section, before target: Section?, in length: Double) -> UUID? {
        guard s != target, let fill = content(of: s) else { return nil }
        var new = Cut(start: 0, end: 0, why: "Moved", fill: fill)
        switch s {
        case let .part(id):
            guard let i = cuts.firstIndex(where: { $0.id == id }) else { return nil }
            if cuts[i].isInsert {
                new = cuts.remove(at: i)
            } else {
                cuts[i].fill = nil
                cuts[i].settled = nil
                cuts[i].gone = true
            }
        case let .clip(r):
            cuts.removeAll { !$0.on && $0.fill == nil && $0.start >= r.start && $0.end <= r.end }
            guard let id = addCut(r.start, r.end, why: Self.movedAway, in: length), let i = cuts.firstIndex(where: { $0.id == id }) else { return nil }
            cuts[i].gone = true
        }
        put(new, before: target, in: length)
        return new.id
    }

    /// The hole a moved section left.
    private static let movedAway = "Moved away"

    /// Right after it.
    @discardableResult mutating func duplicate(_ s: Section, in length: Double) -> UUID? {
        guard let fill = content(of: s) else { return nil }
        var new = Cut(start: 0, end: 0, why: "Copy", fill: fill)
        let end: Double
        switch s {
        case let .clip(r): end = r.end
        case let .part(id):
            guard let i = cuts.firstIndex(where: { $0.id == id }) else { return nil }
            end = cuts[i].end
            if cuts[i].isInsert {
                new.start = end
                new.end = end
                cuts.insert(new, at: i + 1)
                return new.id
            }
        }
        if let first = cuts.first(where: { $0.isInsert && $0.start == end }) {
            put(new, before: .part(first.id), in: length)
        } else {
            put(new, before: .clip(.init(start: end, end: end)), in: length)
        }
        return new.id
    }

    // MARK: Inside something that was put in

    @discardableResult mutating func splitPart(_ id: UUID, at seconds: Double) -> UUID? {
        guard let i = cuts.firstIndex(where: { $0.id == id }), let fill = cuts[i].fill,
              seconds >= Self.shortest, fill.length - seconds >= Self.shortest else { return nil }
        var second = cuts[i]
        second.id = UUID()
        second.start = second.end
        (cuts[i].fill, second.fill) = fill.split(at: seconds)
        cuts.insert(second, at: i + 1)
        return second.id
    }

    /// Takes a stretch out of it.
    mutating func cutPart(_ id: UUID, from: Double, to: Double) {
        guard let i = cuts.firstIndex(where: { $0.id == id }), let fill = cuts[i].fill, to - from >= Self.shortest, to > 0, from < fill.length else { return }
        let before = from > 0 ? fill.split(at: from).0.parts : [], after = to < fill.length ? fill.split(at: to).1.parts : []
        let left = (before + after).filter { $0.length >= Self.shortest }
        if !left.isEmpty { cuts[i].fill?.parts = left }
    }

    // MARK: Trimming

    /// Moves one end of a section by `seconds`, to the right if positive. `room` is how long the file behind a part is.
    mutating func trim(_ s: Section, start: Bool, by seconds: Double, in length: Double, room: Double) {
        let least = 0.1
        switch s {
        case let .part(id):
            guard let i = cuts.firstIndex(where: { $0.id == id }), let fill = cuts[i].fill else { return }
            cuts[i].fill = fill.trimmed(start: start, by: seconds, least: least, room: room)
        case let .clip(r):
            guard r.length > least else { return }
            let edge = start ? r.start : r.end
            var t = start ? min(edge + seconds, r.end - least) : max(edge + seconds, r.start + least)
            let shorter = start ? t > edge : t < edge
            let beside = cuts.firstIndex {
                $0.on && $0.end > $0.start && !($0.gone == true && $0.why == Self.movedAway) && abs((start ? $0.end : $0.start) - edge) < 0.0005
            }
            guard let i = beside else {
                if shorter { _ = addCut(min(edge, t), max(edge, t), why: "Trim", in: length) }
                return
            }
            t = start ? max(t, cuts[i].start) : min(t, cuts[i].end)
            let left = start ? t - cuts[i].start : cuts[i].end - t
            // What was put in at this edge stays at it.
            for j in cuts.indices where cuts[j].isInsert && (start ? cuts[j].start > t && cuts[j].start <= edge : cuts[j].start < t && cuts[j].start >= edge) {
                cuts[j].start = t
                cuts[j].end = t
            }
            if left < Self.shortest, cuts[i].fill == nil {
                cuts.remove(at: i)
            } else {
                moveEdge(of: cuts[i].id, start: !start, to: t, in: length)
            }
        }
    }
}

package extension Timeline.Fill {
    func split(at seconds: Double) -> (Timeline.Fill, Timeline.Fill) {
        var a: [Timeline.Range] = [], b: [Timeline.Range] = [], left = seconds
        for p in parts {
            let n = min(max(left, 0), p.length)
            if n > 0 { a.append(.init(start: p.start, end: p.start + n)) }
            if n < p.length { b.append(.init(start: p.start + n, end: p.end)) }
            left -= p.length
        }
        let all = whole ?? .init(start: parts.first?.start ?? 0, end: parts.last?.end ?? 0), middle = time(seconds)
        return (.init(file: file, parts: a, whole: .init(start: all.start, end: middle)), .init(file: file, parts: b, whole: .init(start: middle, end: all.end)))
    }

    func trimmed(start: Bool, by seconds: Double, least: Double, room: Double) -> Timeline.Fill {
        guard length > least, !parts.isEmpty else { return self }
        var new = self
        if start ? seconds > 0 : seconds < 0 {
            let cut = min(abs(seconds), length - least)
            new.parts = start ? split(at: cut).1.parts : split(at: length - cut).0.parts
        } else if start {
            new.parts[0].start = max(0, new.parts[0].start + seconds)
        } else {
            let last = new.parts.count - 1
            new.parts[last].end = max(new.parts[last].end, min(room, new.parts[last].end + seconds))
        }
        if whole != nil { new.whole = .init(start: new.parts[0].start, end: new.parts[new.parts.count - 1].end) }
        return new
    }
}
