import Foundation

/// The edit of one take. Every time is seconds in the recording.
package struct Timeline: Codable, Equatable {
    package struct Cut: Codable, Equatable, Identifiable {
        package var id = UUID()
        package var start: Double, end: Double
        package var why: String
        /// false: kept in the list, but not cut.
        package var on = true
        /// Plays in place of what was cut. With nothing cut, it is added at `start`.
        package var fill: Fill?
        /// Deleted: not on the timeline or in the list any more. Only undo brings it back.
        package var gone: Bool?
        /// With a fill: what it replaced is deleted.
        package var settled: Bool?
        package var isInsert: Bool { fill != nil && start == end }

        package init(id: UUID = UUID(), start: Double, end: Double, why: String, on: Bool = true, fill: Fill? = nil, gone: Bool? = nil, settled: Bool? = nil) {
            self.id = id
            self.start = start
            self.end = end
            self.why = why
            self.on = on
            self.fill = fill
            self.gone = gone
            self.settled = settled
        }
    }

    /// Part of another take, recorded over this one.
    package struct Fill: Codable, Equatable {
        /// The other take's movie file name.
        package var file: String
        /// What plays, in that take's own time.
        package var parts: [Range]
        package var length: Double { parts.reduce(0) { $0 + $1.length } }

        /// In that take, what plays this many seconds in.
        package func time(_ seconds: Double) -> Double {
            var left = seconds
            for p in parts {
                if left < p.length { return p.start + left }
                left -= p.length
            }
            return parts.last?.end ?? 0
        }

        package init(file: String, parts: [Range]) {
            self.file = file
            self.parts = parts
        }
    }

    /// One stretch of the edited video.
    package struct Piece: Equatable {
        /// What it stands for in the recording.
        package var span: Range
        /// How long it plays. The same as the span, unless it is a fill.
        package var length: Double
        package var fill: Fill?

        package init(_ span: Range, fill: Fill? = nil) {
            self.span = span
            self.fill = fill
            length = fill?.length ?? span.length
        }
    }

    package struct Range: Codable, Equatable, Hashable {
        package var start: Double, end: Double
        package var length: Double { end - start }
        package func contains(_ t: Double) -> Bool { t >= start && t < end }

        package init(start: Double, end: Double) {
            self.start = start
            self.end = end
        }
    }

    /// Pieces shorter than this are not worth a cut.
    package static let shortest = 0.04

    package var cuts: [Cut] = []
    package var splits: [Double] = []
    /// Where the voice is silent and the picture plays on.
    package var quiet: [Range] = []
    package var stars: [Double] = []
    package var voiceOn = true
    package var pictureOn = true
    package var volume = 1.0
    package var clean = false
    /// nil: as it was recorded.
    package var frame: FrameShape?
    /// Layouts changed after recording, for each video file. The others are as they were recorded.
    package var scenes: [String: [SceneFile.Change]]?
    /// Parts of the picture that are hidden. See `hidden`.
    package var blurs: [Blur]?

    package init() {}

    package init(marks: [Mark]) {
        for mark in marks {
            switch mark {
            case let .cut(start, end, reason, _):
                let why: String
                switch reason {
                case .scrap: why = "Scrap"
                case .manual: why = "Cut"
                case .retake: why = "Redone line"
                }
                cuts.append(.init(start: start, end: end, why: why))
            case let .keeper(at): stars.append(at)
            }
        }
        cuts.sort { $0.start < $1.start }
        stars.sort()
    }

    // MARK: What was deleted

    package func gone(in length: Double) -> [Range] { Self.merged(cuts.filter { $0.gone == true && $0.on }.map { .init(start: $0.start, end: $0.end) }, in: length) }

    /// The recording's time, with what was deleted taken out.
    package struct Axis: Equatable {
        package let gone: [Range]
        let length: Double
        package var total: Double { gone.reduce(length) { $0 - $1.length } + inserts.reduce(0) { $0 + $1.length } }

        /// A part that was added: one point in the recording, but it takes up room.
        package struct Insert: Equatable {
            package let id: UUID
            package let at: Double, length: Double
            /// Where it starts.
            package let view: Double
        }

        /// In order.
        package let inserts: [Insert]

        private func plain(_ t: Double) -> Double { gone.reduce(t) { $0 - min(max(t - $1.start, 0), $1.length) } }

        /// At an added part, its start.
        package func view(_ t: Double) -> Double { inserts.reduce(plain(t)) { $1.at < t ? $0 + $1.length : $0 } }

        /// How much was added at exactly this point.
        package func added(at t: Double) -> Double { inserts.reduce(0) { $1.at == t ? $0 + $1.length : $0 } }

        /// At a seam, after it. In an added part, where that was added.
        package func time(_ v: Double) -> Double {
            var v = v, extra = 0.0
            for i in inserts {
                if v < i.view { break }
                if v < i.view + i.length { return i.at }
                extra += i.length
            }
            v -= extra
            return gone.reduce(v) { $0 >= $1.start ? $0 + $1.length : $0 }
        }

        /// The added part there, and how far into what was added at that point.
        package func inside(_ v: Double) -> (part: Insert, seconds: Double)? {
            guard let part = inserts.first(where: { v >= $0.view && v < $0.view + $0.length }) else { return nil }
            return (part, v - view(part.at))
        }

        package init(gone: [Range], length: Double, inserts: [(id: UUID, at: Double, length: Double)] = []) {
            self.gone = gone
            self.length = length
            var out: [Insert] = [], extra = 0.0
            for i in inserts.enumerated().sorted(by: { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }).map(\.element) {
                out.append(.init(id: i.id, at: i.at, length: i.length, view: gone.reduce(i.at) { $0 - min(max(i.at - $1.start, 0), $1.length) } + extra))
                extra += i.length
            }
            self.inserts = out
        }
    }

    // MARK: What is left

    package static func merged(_ ranges: [Range], in length: Double) -> [Range] {
        var out: [Range] = []
        for r in ranges.sorted(by: { $0.start < $1.start }) {
            let start = max(0, r.start), end = min(length, r.end)
            guard end > start else { continue }
            if let last = out.last, start <= last.end {
                out[out.count - 1].end = max(last.end, end)
            } else {
                out.append(.init(start: start, end: end))
            }
        }
        return out
    }

    /// `ranges` with `holes` taken out. Both sorted and merged.
    package static func subtract(_ holes: [Range], from ranges: [Range]) -> [Range] {
        var out: [Range] = []
        for r in ranges {
            var at = r.start
            for h in holes where h.end > at && h.start < r.end {
                if h.start > at { out.append(.init(start: at, end: h.start)) }
                at = max(at, h.end)
            }
            if r.end > at { out.append(.init(start: at, end: r.end)) }
        }
        return out
    }

    package func removed(in length: Double) -> [Range] {
        Self.merged(cuts.filter(\.on).map { .init(start: $0.start, end: $0.end) }, in: length)
    }

    package func kept(in length: Double) -> [Range] {
        guard length > 0 else { return [] }
        return Self.subtract(removed(in: length), from: [.init(start: 0, end: length)]).filter { $0.length >= Self.shortest }
    }

    /// The kept parts, also divided at the splits.
    package func clips(in length: Double) -> [Range] {
        kept(in: length).flatMap { r -> [Range] in
            let points = [r.start] + splits.filter { $0 > r.start && $0 < r.end }.sorted() + [r.end]
            return zip(points, points.dropFirst()).map { Range(start: $0, end: $1) }
        }
    }

    /// Everything that plays, in order. Fills whose file is not in `files` are left out.
    package func pieces(in length: Double, files: Set<String> = []) -> [Piece] {
        var fills: [Piece] = []
        var end = 0.0
        for cut in cuts.sorted(by: { $0.start < $1.start }) where cut.on {
            guard let fill = cut.fill, files.contains(fill.file), fill.length >= Self.shortest else { continue }
            if cut.isInsert {
                let at = min(max(cut.start, 0), length)
                fills.append(Piece(.init(start: at, end: at), fill: fill))
                continue
            }
            let span = Range(start: max(cut.start, end), end: min(cut.end, length))
            guard span.length >= Self.shortest else { continue }
            fills.append(Piece(span, fill: fill))
            end = span.end
        }
        // An added part divides what it is added to.
        let points = fills.filter { $0.span.length == 0 }.map(\.span.start)
        let main = kept(in: length).flatMap { r -> [Piece] in
            let at = [r.start] + Set(points).filter { $0 > r.start && $0 < r.end }.sorted() + [r.end]
            return zip(at, at.dropFirst()).map { Piece(.init(start: $0, end: $1)) }
        }
        return (fills + main).sorted { ($0.span.start, $0.span.end) < ($1.span.start, $1.span.end) }
    }

    /// Where the voice is heard, as times in the cut video.
    package func audible(_ pieces: [Piece], in length: Double) -> [Range] {
        let quiet = Self.merged(quiet, in: length)
        var at = 0.0
        return pieces.flatMap { piece -> [Range] in
            defer { at += piece.length }
            if let fill = piece.fill {
                var from = at
                return fill.parts.map { part in
                    defer { from += part.length }
                    return Range(start: from, end: from + part.length)
                }
            }
            return Self.subtract(quiet, from: [piece.span]).map {
                Range(start: at + $0.start - piece.span.start, end: at + $0.end - piece.span.start)
            }
        }
    }

    /// Recording time to cut-video time. Inside a cut it is where the cut closes.
    /// On a seam, `atEnd` picks the end of the part before it; both are the same cut-video time.
    package static func output(_ t: Double, _ pieces: [Piece], atEnd: Bool = false) -> Double {
        var before = 0.0
        for p in pieces {
            let r = p.span
            // At an added part, its start.
            if t < r.start || (r.length == 0 && t == r.start) { return before }
            if r.length > 0, t < r.end || (atEnd && t == r.end) { return before + (t - r.start) * (p.fill == nil ? 1 : p.length / r.length) }
            before += p.length
        }
        return before
    }

    /// Cut-video time to recording time.
    package static func source(_ t: Double, _ pieces: [Piece]) -> Double {
        var left = max(0, t)
        for p in pieces {
            if left < p.length { return p.span.start + left * (p.fill == nil ? 1 : p.span.length / p.length) }
            left -= p.length
        }
        return pieces.last?.span.end ?? 0
    }
}
