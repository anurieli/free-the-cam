import Foundation

/// One spoken word. Seconds in the recording.
struct Word: Codable, Equatable {
    var text: String
    var start: Double, end: Double
    /// The cut it was recorded into. nil: the main recording.
    var cut: UUID?
    var middle: Double { (start + end) / 2 }
}

enum Transcript {
    /// Something said that is probably not worth keeping.
    struct Filler: Equatable, Identifiable {
        var id: Int { words.lowerBound }
        let words: Range<Int>
        /// Always filler, rather than a word that can also mean something.
        let sure: Bool
    }

    /// Words share the time of the stretch they were heard in, by length.
    static func split(_ text: String, start: Double, end: Double) -> [Word] {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let total = parts.reduce(0) { $0 + $1.count }
        guard total > 0, end > start else { return [] }
        var at = start
        return parts.map { part in
            let length = (end - start) * Double(part.count) / Double(total)
            defer { at += length }
            return Word(text: part, start: at, end: at + length)
        }
    }

    /// Punctuation on its own joins the word before it.
    static func tidy(_ words: [Word]) -> [Word] {
        var out: [Word] = []
        for word in words.sorted(by: { $0.start < $1.start }) {
            if !word.text.contains(where: { $0.isLetter || $0.isNumber }), !out.isEmpty {
                out[out.count - 1].text += word.text
            } else {
                out.append(word)
            }
        }
        return out
    }

    static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    static func fillers(in words: [Word]) -> [Filler] {
        let sure: Set = ["um", "umm", "uh", "uhh", "uhm", "erm", "er", "hmm", "mm"]
        var out: [Filler] = []
        var i = 0
        while i < words.count {
            let word = plain(words[i].text)
            if sure.contains(word) {
                out.append(.init(words: i..<i + 1, sure: true))
            } else if word == "like" {
                out.append(.init(words: i..<i + 1, sure: false))
            } else if word == "you", i + 1 < words.count, plain(words[i + 1].text) == "know" {
                out.append(.init(words: i..<i + 2, sure: false))
                i += 1
            }
            i += 1
        }
        return out
    }

    /// The first word of each match, in order.
    static func find(_ text: String, in words: [Word]) -> [Range<Int>] {
        let wanted = text.split(whereSeparator: \.isWhitespace).map { plain(String($0)) }.filter { !$0.isEmpty }
        guard !wanted.isEmpty, words.count >= wanted.count else { return [] }
        let all = words.map { plain($0.text) }
        return (0...words.count - wanted.count).filter { i in
            // The last word may still be being typed.
            wanted.indices.allSatisfy { $0 == wanted.count - 1 ? all[i + $0].hasPrefix(wanted[$0]) : all[i + $0] == wanted[$0] }
        }.map { $0..<$0 + wanted.count }
    }

    // MARK: Saved, so each recording is only listened to once

    static func cache(for wav: URL) -> URL {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: wav.path)[.size] as? NSNumber)?.int64Value ?? 0
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recorder/\(wav.deletingPathExtension().lastPathComponent)-\(bytes)-words1.json")
    }

    static func saved(for wav: URL) -> [Word]? {
        (try? Data(contentsOf: cache(for: wav))).flatMap { try? JSONDecoder().decode([Word].self, from: $0) }
    }

    static func save(_ words: [Word], for wav: URL) {
        let url = cache(for: wav)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(words).write(to: url, options: .atomic)
    }
}

extension Timeline {
    /// Words said in `cut`'s fill are in that recording's time.
    private func fill(of word: Word) -> Fill? { word.cut.flatMap { id in cuts.first { $0.id == id }?.fill } }

    func isCut(_ word: Word) -> Bool {
        if word.cut != nil { return fill(of: word)?.parts.contains { $0.contains(word.middle) } != true }
        return cuts.contains { $0.on && $0.start <= word.middle && word.middle < $0.end }
    }

    /// Everything said, in the order it plays. What was recorded over comes just before what replaced it.
    func transcript(_ main: [Word], parts: [String: [Word]]) -> [Word] {
        var all: [(at: Double, rank: Int, word: Word)] = main.filter { w in
            !cuts.contains { $0.on && ($0.gone == true || $0.settled == true) && $0.start <= w.middle && w.middle < $0.end }
        }.map { ($0.middle, 1, $0) }
        for cut in cuts where cut.on {
            for var word in cut.fill.flatMap({ parts[$0.file] }) ?? [] {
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
            if let fill = p.fill, fill == cut.fill {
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
            return words.lastIndex { self.fill(of: $0) == fill && $0.cut != nil && $0.start <= t + 0.001 }
        }
        return nil
    }
}
