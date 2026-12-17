import Document
import Foundation

/// A clip to lay over the talking: one from the footage library, or one that AI made for a job. Only ever its id, never a copy and never a path.
package struct Cover: Equatable, Sendable {
    package enum Source: Equatable, Sendable { case library(String), made(Layer.Asset) }
    package var source: Source
    package var name: String
    /// Seconds into the clip where it starts.
    package var from: Double
    /// How long the whole clip is. 0: not known.
    package var length: Double

    package init(_ source: Source, name: String, from: Double = 0, length: Double) {
        self.source = source
        self.name = name
        self.from = from
        self.length = length
    }

    /// Where it starts and how long it shows, for a place this long. A moment near the clip's end starts earlier, so the place is filled if the clip is long enough.
    func fit(_ place: Double) -> (from: Double, length: Double) {
        guard length > 0 else { return (max(0, from), place) }
        let shown = max(Layer.shortest, min(place, length))
        return (max(0, min(from, length - shown)), shown)
    }

    func put(in l: inout Layer) {
        let f = fit(l.length)
        (l.clip, l.asset) = (nil, nil)
        switch source {
        case let .library(id): l.clip = id
        case let .made(asset): l.asset = asset
        }
        l.name = name
        l.from = f.from
        l.end = l.start + f.length
    }
}

package extension Timeline {
    /// The sentence a word is in, as it plays: it ends at a full stop, at a pause, or where something was cut out. nil: the word is cut, or it was recorded into a part that was added, where nothing can be laid.
    func sentence(around i: Int, in words: [Word]) -> Swift.Range<Int>? {
        func plays(_ w: Word) -> Bool { w.cut == nil && !isCut(w) }
        guard words.indices.contains(i), plays(words[i]) else { return nil }
        /// Whether a sentence ends between this word and the next one.
        func ends(_ a: Int) -> Bool {
            let w = words[a], next = words[a + 1]
            return !plays(next) || !plays(w) || next.start - w.end > 0.8 || next.start < w.start || w.text.trimmingCharacters(in: .whitespaces).last.map { ".?!".contains($0) } == true
        }
        var a = i, b = i
        while a > 0, !ends(a - 1) { a -= 1 }
        while b < words.count - 1, !ends(b) { b += 1 }
        return a..<b + 1
    }

    /// When these words are said, in the recording, without the ones that are cut. nil: nothing of them plays there.
    func span(of range: Swift.Range<Int>, in words: [Word]) -> Range? {
        let left = range.clamped(to: words.indices).map { words[$0] }.filter { $0.cut == nil && !isCut($0) }
        guard let start = left.map(\.start).min(), let end = left.map(\.end).max(), end > start else { return nil }
        return .init(start: start, end: end)
    }

    /// The B-roll that covers most of this place, when it covers at least half of it.
    func cover(over r: Range) -> Layer? {
        func shared(_ l: Layer) -> Double { min(l.end, r.end) - max(l.start, r.start) }
        return layers(.broll).max { shared($0) < shared($1) }.flatMap { shared($0) >= (r.end - r.start) / 2 ? $0 : nil }
    }

    /// Lays a clip over a place. Where B-roll lies already, the clip takes its place. Returns the layer's id.
    @discardableResult mutating func cover(_ c: Cover, over r: Range) -> String {
        if let old = cover(over: r) {
            swapLayer(old.id, for: c)
            return old.id
        }
        var l = Layer(.broll, start: r.start, end: r.end)
        c.put(in: &l)
        addLayer(l)
        return l.id
    }

    /// Another clip in the same place, as big as it was.
    mutating func swapLayer(_ id: String, for c: Cover) { changeLayer(id) { c.put(in: &$0) } }

    /// The library's clips that lie over this take, or are in it.
    var libraryClips: Set<String> {
        Set((layers ?? []).filter { $0.isUsable && $0.kind == .broll }.compactMap(\.clip) + cuts.filter { $0.on && $0.gone != true }.compactMap { $0.fill.flatMap { Fill.footage($0.file).clip } })
    }
}
