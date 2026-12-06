import Foundation

/// What the editor changed, as `<take>.edit.json` beside the recording. The recording and its take.json are never touched.
struct Edit: Codable, Equatable {
    var schema = "recorder.edit/1"
    var title: String?
    /// nil until the take is first edited: the marks made while recording are used.
    var timeline: Timeline?

    static func url(for movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("edit.json") }

    /// Throws when the file is there but cannot be read, so it is never replaced by mistake.
    static func load(for movie: URL) throws -> Edit {
        let url = url(for: movie)
        guard FileManager.default.fileExists(atPath: url.path) else { return Edit() }
        return try JSONDecoder().decode(Edit.self, from: Data(contentsOf: url))
    }

    func save(for movie: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url(for: movie), options: .atomic)
    }
}

/// The edit of one take. Every time is seconds in the recording.
struct Timeline: Codable, Equatable {
    struct Cut: Codable, Equatable, Identifiable {
        var id = UUID()
        var start: Double, end: Double
        var why: String
        /// false: kept in the list, but not cut.
        var on = true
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

    /// Where the voice is heard, as times in the cut video.
    func audible(kept: [Range], in length: Double) -> [Range] {
        let quiet = Self.merged(quiet, in: length)
        return kept.flatMap { r in
            Self.subtract(quiet, from: [r]).map {
                Range(start: Self.output($0.start, kept), end: Self.output($0.end, kept, atEnd: true))
            }
        }
    }

    /// Recording time to cut-video time. Inside a cut it is where the cut closes.
    /// On a seam, `atEnd` picks the end of the part before it; both are the same cut-video time.
    static func output(_ t: Double, _ kept: [Range], atEnd: Bool = false) -> Double {
        var before = 0.0
        for r in kept {
            if t < r.start { return before }
            if t < r.end || (atEnd && t == r.end) { return before + t - r.start }
            before += r.length
        }
        return before
    }

    /// Cut-video time to recording time.
    static func source(_ t: Double, _ kept: [Range]) -> Double {
        var left = max(0, t)
        for r in kept {
            if left < r.length { return r.start + left }
            left -= r.length
        }
        return kept.last?.end ?? 0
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
        if start {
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
