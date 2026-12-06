import Foundation

/// What the editor changed: in the take's document, or `<take>.edit.json` beside a recording in an ordinary folder. The recording and its take.json are never touched.
struct Edit: Codable, Equatable {
    static let schemaName = "recorder.edit/1"
    var schema = schemaName
    var title: String?
    /// nil until the take is first edited: the marks made while recording are used.
    var timeline: Timeline?
    /// Recorded after it, and played as if it were one recording.
    var more: [More]?
    var history: History?
    /// The take this was recorded into, by name.
    var partOf: String?

    struct More: Codable, Equatable {
        /// The movie file name.
        var file: String
        var length: Double
    }

    static func url(for movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("edit.json") }

    /// Every recording it needs, now or after an undo.
    var files: Set<String> {
        let steps = (history?.past ?? []) + (history?.future ?? [])
        return Set(([state] + steps.map(\.state)).flatMap(\.files))
    }

    // MARK: Undo

    var state: History.State {
        get { .init(timeline: timeline, more: more) }
        set { timeline = newValue.timeline; more = newValue.more }
    }

    /// Call before each change. Saved with the edit, so it lasts until the next 10 changes, not until the app quits.
    mutating func step(_ name: String) {
        var h = history ?? History()
        h.past = (h.past + [.init(name: name, state: state)]).suffix(History.depth)
        h.future = []
        history = h
    }

    /// What was undone.
    mutating func undo() -> String? {
        guard var h = history, let last = h.past.popLast() else { return nil }
        h.future.append(.init(name: last.name, state: state))
        history = h
        state = last.state
        return last.name
    }

    mutating func redo() -> String? {
        guard var h = history, let next = h.future.popLast() else { return nil }
        h.past.append(.init(name: next.name, state: state))
        history = h
        state = next.state
        return next.name
    }

    /// Throws when the file is there but cannot be read, so it is never replaced by mistake.
    static func load(for movie: URL) throws -> Edit {
        if Package.of(movie) != nil { return try TakeStore.read(movie).edit ?? Edit() }
        let url = url(for: movie)
        guard FileManager.default.fileExists(atPath: url.path) else { return Edit() }
        let data = try Data(contentsOf: url)
        struct Header: Decodable { let schema: String }
        guard try JSONDecoder().decode(Header.self, from: data).schema == schemaName else { throw NewerFile() }
        return try JSONDecoder().decode(Edit.self, from: data)
    }

    func save(for movie: URL) throws {
        if Package.of(movie) != nil { return try TakeStore.update(movie) { $0.edit = self } }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url(for: movie), options: .atomic)
    }
}

/// The steps that can be undone and redone. A step keeps the edit as it was on the other side of it.
struct History: Codable, Equatable {
    struct State: Codable, Equatable {
        var timeline: Timeline?
        var more: [Edit.More]?
        var files: [String] { (more ?? []).map(\.file) + (timeline?.cuts ?? []).compactMap { $0.fill?.file } }
    }

    struct Step: Codable, Equatable { var name: String, state: State }

    var past: [Step] = []
    var future: [Step] = []

    static var depth: Int { max(1, UserDefaults.standard.object(forKey: "undoSteps") as? Int ?? 10) }
}

/// The edit of one take. Every time is seconds in the recording.
struct Timeline: Codable, Equatable {
    struct Cut: Codable, Equatable, Identifiable {
        var id = UUID()
        var start: Double, end: Double
        var why: String
        /// false: kept in the list, but not cut.
        var on = true
        /// Plays in place of what was cut. With nothing cut, it is added at `start`.
        var fill: Fill?
        /// Deleted: not on the timeline or in the list any more. Only undo brings it back.
        var gone: Bool?
        /// With a fill: what it replaced is deleted.
        var settled: Bool?
        var isInsert: Bool { fill != nil && start == end }
    }

    /// Part of another take, recorded over this one.
    struct Fill: Codable, Equatable {
        /// The other take's movie file name.
        var file: String
        /// What plays, in that take's own time.
        var parts: [Range]
        var length: Double { parts.reduce(0) { $0 + $1.length } }
    }

    /// One stretch of the edited video.
    struct Piece: Equatable {
        /// What it stands for in the recording.
        var span: Range
        /// How long it plays. The same as the span, unless it is a fill.
        var length: Double
        var fill: Fill?

        init(_ span: Range, fill: Fill? = nil) {
            self.span = span
            self.fill = fill
            length = fill?.length ?? span.length
        }
    }

    struct Range: Codable, Equatable, Hashable {
        var start: Double, end: Double
        var length: Double { end - start }
        func contains(_ t: Double) -> Bool { t >= start && t < end }
    }

    /// Pieces shorter than this are not worth a cut.
    static let shortest = 0.04

    var cuts: [Cut] = []
    var splits: [Double] = []
    /// Where the voice is silent and the picture plays on.
    var quiet: [Range] = []
    var stars: [Double] = []
    var voiceOn = true
    var pictureOn = true
    var volume = 1.0
    var clean = false
    /// nil: as it was recorded.
    var frame: FrameShape?
    /// Parts of the picture that are hidden. See `hidden`.
    var blurs: [Blur]?

    init() {}

    init(marks: [Mark]) {
        for mark in marks {
            switch mark {
            case let .cut(start, end, reason, _):
                let why: String
                switch reason {
                case .scrap: why = "Scrap"
                case .manual: why = "Cut"
                case .retake: why = "Retake"
                }
                cuts.append(.init(start: start, end: end, why: why))
            case let .keeper(at): stars.append(at)
            }
        }
        cuts.sort { $0.start < $1.start }
        stars.sort()
    }

    // MARK: Deleting

    func gone(in length: Double) -> [Range] { Self.merged(cuts.filter { $0.gone == true && $0.on }.map { .init(start: $0.start, end: $0.end) }, in: length) }

    mutating func delete(_ r: Range, in length: Double) {
        // Marks inside it mean nothing now. Added parts go with it.
        cuts.removeAll { $0.start >= r.start - 0.001 && $0.end <= r.end + 0.001 && (!$0.isInsert || ($0.start > r.start + 0.001 && $0.start < r.end - 0.001)) }
        stars.removeAll { r.contains($0) }
        guard let id = addCut(r.start, r.end, why: "Deleted", in: length), let i = cuts.firstIndex(where: { $0.id == id }) else { return }
        cuts[i].gone = true
    }

    /// A part that was recorded in, and what it replaced.
    mutating func deletePart(_ id: UUID, in length: Double) {
        guard let cut = cuts.first(where: { $0.id == id }) else { return }
        cuts.removeAll { $0.id == id }
        if !cut.isInsert { delete(.init(start: cut.start, end: cut.end), in: length) }
    }

    /// The recording's time, with what was deleted taken out.
    struct Axis: Equatable {
        let gone: [Range]
        let length: Double
        var total: Double { gone.reduce(length) { $0 - $1.length } }

        func view(_ t: Double) -> Double { gone.reduce(t) { $0 - min(max(t - $1.start, 0), $1.length) } }

        /// At a seam, after it.
        func time(_ v: Double) -> Double { gone.reduce(v) { $0 >= $1.start ? $0 + $1.length : $0 } }
    }

    // MARK: What is left

    static func merged(_ ranges: [Range], in length: Double) -> [Range] {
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
    static func subtract(_ holes: [Range], from ranges: [Range]) -> [Range] {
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

    func removed(in length: Double) -> [Range] {
        Self.merged(cuts.filter(\.on).map { .init(start: $0.start, end: $0.end) }, in: length)
    }

    func kept(in length: Double) -> [Range] {
        guard length > 0 else { return [] }
        return Self.subtract(removed(in: length), from: [.init(start: 0, end: length)]).filter { $0.length >= Self.shortest }
    }

    /// The kept parts, also divided at the splits.
    func clips(in length: Double) -> [Range] {
        kept(in: length).flatMap { r -> [Range] in
            let points = [r.start] + splits.filter { $0 > r.start && $0 < r.end }.sorted() + [r.end]
            return zip(points, points.dropFirst()).map { Range(start: $0, end: $1) }
        }
    }

    /// Everything that plays, in order. Fills whose file is not in `files` are left out.
    func pieces(in length: Double, files: Set<String> = []) -> [Piece] {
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
    func audible(_ pieces: [Piece], in length: Double) -> [Range] {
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

    /// Puts `fill` over a part. Replaces whatever was recorded over inside it before.
    mutating func recordOver(_ r: Range, with fill: Fill, in length: Double) {
        cuts.removeAll { cut in
            let inside = cut.start >= r.start - 0.001 && cut.end <= r.end + 0.001
            let same = abs(cut.start - r.start) < 0.001 && abs(cut.end - r.end) < 0.001
            return inside && (cut.fill != nil || same)
        }
        guard let id = addCut(r.start, r.end, why: "Recorded over", in: length),
              let i = cuts.firstIndex(where: { $0.id == id }) else { return }
        cuts[i].fill = fill
    }

    /// The marks made in a recording that starts at `offset`.
    mutating func append(_ marks: [Mark], at offset: Double) {
        let new = Timeline(marks: marks)
        for var cut in new.cuts {
            cut.start += offset
            cut.end += offset
            cuts.append(cut)
        }
        cuts.sort { $0.start < $1.start }
        stars += new.stars.map { $0 + offset }
    }

    /// Adds `fill` at a point, cutting nothing.
    mutating func insert(_ fill: Fill, at t: Double) {
        cuts.append(Cut(start: t, end: t, why: "Added", fill: fill))
        cuts.sort { $0.start < $1.start }
    }

    /// What to use of a new recording: without its marked cuts, or the silence before and after the talking.
    static func fillParts(marks: [Mark], peaks: [Float], rate: Double, length: Double) -> [Range] {
        var t = Timeline(marks: marks)
        let heard = Double(peaks.count) / rate
        for r in pauses(in: peaks, rate: rate, atLeast: 0.3) where r.start == 0 || r.end >= heard {
            _ = t.addCut(r.start, r.end >= heard ? length : r.end, why: "", in: length)
        }
        return t.kept(in: length)
    }

    /// Recording time to cut-video time. Inside a cut it is where the cut closes.
    /// On a seam, `atEnd` picks the end of the part before it; both are the same cut-video time.
    static func output(_ t: Double, _ pieces: [Piece], atEnd: Bool = false) -> Double {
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
    static func source(_ t: Double, _ pieces: [Piece]) -> Double {
        var left = max(0, t)
        for p in pieces {
            if left < p.length { return p.span.start + left * (p.fill == nil ? 1 : p.span.length / p.length) }
            left -= p.length
        }
        return pieces.last?.span.end ?? 0
    }

    // MARK: Edits

    mutating func addCut(_ a: Double, _ b: Double, why: String, in length: Double) -> UUID? {
        let start = max(0, min(a, b)), end = min(length, max(a, b))
        guard end - start >= Self.shortest else { return nil }
        let cut = Cut(start: start, end: end, why: why)
        cuts.append(cut)
        cuts.sort { $0.start < $1.start }
        return cut.id
    }

    mutating func moveEdge(of id: UUID, start: Bool, to t: Double, in length: Double) {
        guard let i = cuts.firstIndex(where: { $0.id == id }) else { return }
        if cuts[i].isInsert {
            cuts[i].start = min(max(0, t), length)
            cuts[i].end = cuts[i].start
        } else if start {
            cuts[i].start = max(0, min(t, cuts[i].end - Self.shortest))
        } else {
            cuts[i].end = min(length, max(t, cuts[i].start + Self.shortest))
        }
    }

    /// Silences, or unsilences when the range is silent already.
    mutating func toggleQuiet(_ r: Range, in length: Double) {
        let now = Self.merged(quiet, in: length)
        if now.contains(where: { $0.start <= r.start + 0.001 && $0.end >= r.end - 0.001 }) {
            quiet = Self.subtract([r], from: now)
        } else {
            quiet = Self.merged(now + [r], in: length)
        }
    }

    mutating func toggleStar(at t: Double) {
        if let i = stars.firstIndex(where: { abs($0 - t) < 0.25 }) { stars.remove(at: i) } else { stars = (stars + [t]).sorted() }
    }

    /// Long gaps in speech, with a little air left on both sides. `peaks` are 0 to 1, `rate` a second.
    static func pauses(in peaks: [Float], rate: Double, atLeast: Double, air: Double = 0.15) -> [Range] {
        // Quiet is measured against the loudest speech in the take, so a soft mic works too.
        let sorted = peaks.sorted()
        guard let loud = sorted.isEmpty ? nil : sorted[Int(Double(sorted.count - 1) * 0.95)], loud > 0 else { return [] }
        let floor = max(loud * 0.06, 0.002)
        var out: [Range] = []
        var start: Int?
        for i in 0...peaks.count {
            if i < peaks.count, peaks[i] < floor {
                if start == nil { start = i }
            } else if let s = start {
                let from = Double(s) / rate, to = Double(i) / rate
                if to - from >= atLeast { out.append(.init(start: from + (s == 0 ? 0 : air), end: to - (i == peaks.count ? 0 : air))) }
                start = nil
            }
        }
        return out
    }
}
