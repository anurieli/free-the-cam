import Foundation

/// One spoken word. Seconds in the recording.
struct Word: Codable, Equatable {
    var text: String
    var start: Double, end: Double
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

    /// The word being said, or the last one said.
    static func index(at t: Double, in words: [Word]) -> Int? {
        var low = 0, high = words.count
        while low < high {
            let mid = (low + high) / 2
            if words[mid].start <= t + 0.001 { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? low - 1 : nil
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
    func isCut(_ word: Word) -> Bool { cuts.contains { $0.on && $0.start <= word.middle && word.middle < $0.end } }

    mutating func cutWords(_ picked: Swift.Range<Int>, of words: [Word], why: String, in length: Double) {
        guard let first = words[picked].first, let last = words[picked].last else { return }
        // Up to the next word, so no stray breath is left, but never into it.
        var end = last.end
        if picked.upperBound < words.count { end = max(end, min(words[picked.upperBound].start, last.end + 0.15)) }
        _ = addCut(first.start, end, why: why, in: length)
    }

    /// Takes these words out of every cut, and keeps the rest of it cut.
    mutating func restoreWords(_ picked: Swift.Range<Int>, of words: [Word]) {
        guard let first = words[picked].first, let last = words[picked].last else { return }
        let keep = Range(start: first.start, end: picked.upperBound < words.count ? max(last.end, min(words[picked.upperBound].start, last.end + 0.15)) : last.end)
        cuts = cuts.flatMap { cut -> [Cut] in
            guard cut.on, cut.start < keep.end, cut.end > keep.start else { return [cut] }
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
