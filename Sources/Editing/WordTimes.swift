import Document
import Foundation

/// The speech model places some words in a silence, a little before or after the sound they are. This moves them onto it.
package enum WordTimes {
    /// How far from a word to look for its sound, in seconds.
    static let reach = 0.5
    /// Two sounds this near are "about equally near": the one after wins, because a word is more often late than early.
    static let tie = 0.05
    /// A gap in the sound shorter than this is inside a word.
    static let bridge = 0.1
    /// A sound shorter than this is a click, not a word.
    static let click = 0.04
    /// The least a word is left with.
    static let least = 0.02

    private struct Run { var from: Int, to: Int }

    /// `words` with each one that has (nearly) no sound in its own range moved to the sound it belongs to: the nearest edge of sound within `reach`.
    /// Quiet is measured as in `Timeline.pauses`. `peaks` are 0 to 1, `rate` a second, and the words are in the time of the peaks.
    /// Same count, same text, same order, no word over another, none without length. Words with sound keep their times, except for
    /// a share of the sound with a moved neighbor. Words with no sound near stay. The same words in give the same words out, and
    /// settled words settle to themselves.
    package static func settled(_ words: [Word], peaks: [Float], rate: Double) -> [Word] {
        guard !words.isEmpty, !peaks.isEmpty, rate > 0 else { return words }
        let floor = Timeline.floor(peaks)
        guard floor > 0 else { return words }
        let sound = Sound(peaks: peaks, floor: floor, rate: rate)
        var now = words
        // Each round only moves what is still in silence, so it stops by itself.
        for _ in 0..<4 {
            let next = pass(now, sound)
            if next == now { break }
            now = next
        }
        return now
    }

    private struct Sound {
        var runs: [Run] = [], loud: [Int] = [], count: Int, rate: Double

        init(peaks: [Float], floor: Float, rate: Double) {
            count = peaks.count
            self.rate = rate
            loud = [0]
            loud.reserveCapacity(peaks.count + 1)
            for p in peaks { loud.append(loud[loud.count - 1] + (p >= floor ? 1 : 0)) }
            let gap = Int(WordTimes.bridge * rate), shortest = Int(WordTimes.click * rate)
            var found: [Run] = []
            for (i, p) in peaks.enumerated() where p >= floor {
                if let last = found.last, i - last.to < gap { found[found.count - 1].to = i + 1 } else { found.append(.init(from: i, to: i + 1)) }
            }
            runs = found.filter { $0.to - $0.from >= shortest }
        }

        func cell(_ t: Double) -> Int { Int((t * rate).rounded(.down)) }

        /// The last run that starts at or before `i`, and the first that starts after it.
        func around(_ i: Int) -> (before: Run?, after: Run?) {
            var low = 0, high = runs.count
            while low < high {
                let mid = (low + high) / 2
                if runs[mid].from <= i { low = mid + 1 } else { high = mid }
            }
            return (low > 0 ? runs[low - 1] : nil, low < runs.count ? runs[low] : nil)
        }

        /// The end of the run that holds this time.
        func end(of t: Double) -> Double? {
            let i = cell(t)
            guard let run = around(i).before, run.to > i else { return nil }
            return Double(run.to) / rate
        }
    }

    private static func pass(_ words: [Word], _ sound: Sound) -> [Word] {
        // Which words have no sound of their own.
        var silent = [Bool](repeating: false, count: words.count), around = [(before: Run?, after: Run?)](repeating: (nil, nil), count: words.count)
        for (i, w) in words.enumerated() {
            let from = max(0, sound.cell(w.start)), to = max(from + 1, Int((w.end * sound.rate).rounded(.up)))
            // Past what was measured, nothing is known.
            guard to <= sound.count else { continue }
            let loud = sound.loud[to] - sound.loud[from]
            guard loud == 0 || (loud <= 2 && loud * 4 < to - from) else { continue }
            let found = sound.around(from)
            if let before = found.before, before.to >= to { continue }
            silent[i] = true
            around[i] = found
        }
        var out = words, moved = [Bool](repeating: false, count: words.count)
        for i in words.indices where silent[i] {
            let w = words[i], from = max(0, sound.cell(w.start)), to = max(from + 1, Int((w.end * sound.rate).rounded(.up)))
            let (before, after) = around[i]
            let long = max(w.end - w.start, least)
            let behind = before.map { max(0, Double(from - $0.to) / sound.rate) }, ahead = after.map { max(0, Double($0.from - to) / sound.rate) }
            let useAfter: Bool
            switch (behind.map { $0 <= reach }, ahead.map { $0 <= reach }) {
            case (true?, true?): useAfter = ahead! <= behind! + tie
            case (_, true?): useAfter = true
            case (true?, _): useAfter = false
            default: continue
            }
            if useAfter, let run = after {
                let start = Double(run.from) / sound.rate, size = min(long, max(Double(run.to - run.from) / sound.rate, click))
                var end = start + size
                // Over the word that has the onset, and no further.
                if i + 1 < words.count, !silent[i + 1], words[i + 1].end > start + least { end = min(end, words[i + 1].end) }
                out[i].start = start
                out[i].end = max(end, start + least)
            } else if let run = before {
                let end = Double(run.to) / sound.rate, size = min(long, max(Double(run.to - run.from) / sound.rate, click))
                var start = max(0, end - size)
                if i > 0, !silent[i - 1], words[i - 1].start < end - least { start = max(start, words[i - 1].start) }
                out[i].start = min(start, end - least)
                out[i].end = end
            }
            moved[i] = true
        }
        guard moved.contains(true) else { return words }
        return share(out, moved: moved, sound)
    }

    /// Words that now overlap a moved one, or ended up before an earlier word, share the stretch by letter count.
    private static func share(_ words: [Word], moved: [Bool], _ sound: Sound) -> [Word] {
        struct Group { var first: Int, last: Int, start: Double, end: Double, moved: Bool, size: Double }
        var stack: [Group] = []
        for (i, w) in words.enumerated() {
            var now = Group(first: i, last: i, start: w.start, end: w.end, moved: moved[i], size: max(w.end - w.start, least))
            while let top = stack.last, now.start < top.end - 1e-9, now.moved || top.moved {
                stack.removeLast()
                now = .init(first: top.first, last: now.last, start: min(top.start, now.start), end: max(top.end, now.end), moved: true, size: top.size + now.size)
            }
            stack.append(now)
        }
        var out = words
        for g in stack where g.moved && g.last > g.first {
            let next = g.last + 1 < words.count ? words[g.last + 1].start : .infinity
            // Room for them all, as far as the sound goes, and never into the next word.
            var end = g.end
            if let reach = sound.end(of: g.start) { end = max(end, min(g.start + g.size, reach)) }
            end = max(g.end, min(end, next))
            let weights = (g.first...g.last).map { Double(max(1, words[$0].text.filter { $0.isLetter || $0.isNumber }.count)) }
            let total = weights.reduce(0, +)
            var at = g.start
            for (k, i) in (g.first...g.last).enumerated() {
                let to = k == g.last - g.first ? end : at + (end - g.start) * weights[k] / total
                out[i].start = at
                out[i].end = to
                at = to
            }
        }
        return out
    }
}
