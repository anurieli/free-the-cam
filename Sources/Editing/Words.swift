import Document
import Foundation

package extension Timeline {
    /// Words said in `cut`'s fill are in that recording's time.
    private func fill(of word: Word) -> Fill? { word.cut.flatMap { id in cuts.first { $0.id == id }?.fill } }

    func isCut(_ word: Word) -> Bool {
        if word.cut != nil { return fill(of: word)?.parts.contains { $0.contains(word.middle) } != true }
        return cuts.contains { $0.on && !$0.isPause && $0.start <= word.middle && word.middle < $0.end }
    }

    /// Everything said, in the order it plays. What was recorded over comes just before what replaced it.
    func transcript(_ main: [Word], parts: [String: [Word]]) -> [Word] {
        var all: [(at: Double, rank: Int, word: Word)] = main.filter { w in
            !cuts.contains { $0.on && !$0.isPause && ($0.gone == true || $0.settled == true) && $0.start <= w.middle && w.middle < $0.end }
        }.map { ($0.middle, 1, $0) }
        for cut in cuts where cut.on {
            for var word in cut.fill.map({ $0.isHere ? main : parts[$0.file] ?? [] }) ?? [] where cut.fill?.whole?.contains(word.middle) != false {
                word.cut = cut.id
                all.append((cut.end, 0, word))
            }
        }
        return all.enumerated().sorted { ($0.element.at, $0.element.rank, $0.offset) < ($1.element.at, $1.element.rank, $1.offset) }.map(\.element.word)
    }

    /// Next to each other, and from the same recording.
    private static func runs(_ picked: Swift.Range<Int>, of words: [Word]) -> [(cut: UUID?, range: Range)] {
        var out: [(UUID?, Range)] = []
        for i in picked {
            let w = words[i]
            // Up to the next word, so no stray breath is left, but never into it.
            var end = w.end
            if i + 1 < words.count, words[i + 1].cut == w.cut { end = max(end, min(words[i + 1].start, end + 0.15)) }
            if let last = out.last, last.0 == w.cut, i > picked.lowerBound { out[out.count - 1].1.end = end } else { out.append((w.cut, .init(start: w.start, end: end))) }
        }
        return out
    }

    mutating func cutWords(_ picked: Swift.Range<Int>, of words: [Word], why: String, in length: Double) {
        for (id, r) in Self.runs(picked, of: words) {
            if let id {
                guard let i = cuts.firstIndex(where: { $0.id == id }), let parts = cuts[i].fill?.parts else { continue }
                cuts[i].fill?.parts = Self.subtract([r], from: parts).filter { $0.length >= Self.shortest }
            } else {
                _ = addCut(r.start, r.end, why: why, in: length)
            }
        }
    }

    /// Takes these words out of every cut, and keeps the rest of it cut.
    mutating func restoreWords(_ picked: Swift.Range<Int>, of words: [Word]) {
        for (id, keep) in Self.runs(picked, of: words) {
            if let id {
                guard let i = cuts.firstIndex(where: { $0.id == id }), let parts = cuts[i].fill?.parts else { continue }
                cuts[i].fill?.parts = Self.merged(parts + [keep], in: .infinity)
                continue
            }
            cuts = cuts.flatMap { cut -> [Cut] in
                guard cut.on, cut.gone != true, cut.start < keep.end, cut.end > keep.start else { return [cut] }
                // A part recorded over is all or nothing: off plays the original again.
                if cut.fill != nil {
                    var off = cut
                    off.on = cut.isInsert
                    return [off]
                }
                return Self.subtract([keep], from: [.init(start: cut.start, end: cut.end)]).filter { $0.length >= 0.16 }.map {
                    Cut(start: $0.start, end: $0.end, why: cut.why)
                }
            }
        }
    }

    /// Where a word plays in the cut video.
    func output(of word: Word, _ pieces: [Piece]) -> Double {
        var at = 0.0
        guard let id = word.cut, let cut = cuts.first(where: { $0.id == id }) else {
            // After a part added right where the word starts, not before it.
            for p in pieces {
                if p.fill == nil, p.span.start <= word.start, word.start < p.span.end { return at + word.start - p.span.start }
                at += p.length
            }
            return Self.output(word.start, pieces, atEnd: true)
        }
        for p in pieces {
            if let fill = p.fill, p.cut == id {
                for part in fill.parts {
                    if word.start < part.end { return at + max(0, word.start - part.start) }
                    at += part.length
                }
                return at
            }
            at += p.length
        }
        return Self.output(cut.start, pieces, atEnd: true)
    }

    /// The word playing at a place in the cut video, or the last one before it.
    func word(at output: Double, _ pieces: [Piece], in words: [Word]) -> Int? {
        var left = output
        for p in pieces {
            guard left < p.length else { left -= p.length; continue }
            guard let fill = p.fill else { return words.lastIndex { $0.cut == nil && $0.start <= p.span.start + left + 0.001 } }
            var t = 0.0
            for part in fill.parts {
                t = part.start + min(left, part.length)
                if left < part.length { break }
                left -= part.length
            }
            return words.lastIndex { $0.cut == p.cut && $0.start <= t + 0.001 }
        }
        return nil
    }
}
