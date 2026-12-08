import Document
import Foundation

/// Which silences to cut, and how much of each stays.
package struct PauseRule: Equatable, Sendable {
    /// In seconds. `leave` is how much of the silence stays.
    package var atLeast: Double, leave: Double

    /// Enough that no word loses its first or last sound.
    package static let remove = 0.06
    package static let shortest = 0.2

    package init(atLeast: Double = 0.7, leave: Double = 0.2) {
        self.atLeast = max(Self.shortest, atLeast)
        self.leave = max(Self.remove, leave)
    }
}

package extension Timeline {
    /// A silence in the video as it plays now, and what to take out of it.
    struct Pause: Equatable {
        /// In the recording, or in a part that was put in.
        package enum Place: Equatable { case recording(Range), part(UUID, Range) }
        package var places: [Place]
        /// How much comes out.
        package var length: Double
    }

    /// Silences in what is left. One can go on from one piece into the next.
    /// `peaks` gives a piece's sound, 0 to 1, `rate` a second: the recording's own, or that of what was put in.
    func pauses(_ rule: PauseRule, in length: Double, files: Set<String>, rate: Double, peaks: (Fill?) -> [Float]?) -> [Pause] {
        struct Run { var from: Int, count: Int, start: Double, cut: UUID? }
        var runs: [Run] = [], quiet: [Bool] = [], floors: [String: Float] = [:]
        for p in pieces(in: length, files: files) {
            let sound = peaks(p.fill)
            // Quiet is measured against the loudest speech in that file, so a soft mic works too.
            let name = p.fill.flatMap { $0.isHere ? nil : $0.file } ?? ""
            let floor = floors[name] ?? Self.floor(sound ?? [])
            floors[name] = floor
            var into = 0.0
            for r in p.fill?.parts ?? [p.span] {
                let first = Int((r.start * rate).rounded()), count = max(0, Int((r.end * rate).rounded()) - first)
                runs.append(.init(from: quiet.count, count: count, start: p.cut == nil ? r.start : into, cut: p.cut))
                for i in first..<first + count {
                    // With no sound known, nothing is a pause.
                    quiet.append(sound.map { i < $0.count && $0[i] < floor } ?? false)
                }
                into += r.length
            }
        }
        Self.ignoreClicks(&quiet, rate: rate)
        var out: [Pause] = [], start: Int?, next = 0
        for i in 0...quiet.count {
            if i < quiet.count, quiet[i] {
                if start == nil { start = i }
                continue
            }
            guard let s = start else { continue }
            start = nil
            // Nobody speaks before the first word or after the last one.
            let air = rule.leave / 2
            let from = Double(s) / rate + (s == 0 ? 0 : air), to = Double(i) / rate - (i == quiet.count ? 0 : air)
            guard Double(i - s) / rate >= rule.atLeast - 0.0001, to - from >= Self.shortest else { continue }
            var pause = Pause(places: [], length: 0)
            while next < runs.count, Double(runs[next].from + runs[next].count) / rate <= from { next += 1 }
            var n = next
            while n < runs.count, Double(runs[n].from) / rate < to {
                let run = runs[n], at = Double(run.from) / rate
                let r = Range(start: run.start + max(0, from - at), end: run.start + min(Double(run.count) / rate, to - at))
                if r.length >= Self.shortest {
                    pause.places.append(run.cut.map { .part($0, r) } ?? .recording(r))
                    pause.length += r.length
                }
                n += 1
            }
            if !pause.places.isEmpty { out.append(pause) }
        }
        return out
    }

    /// A click or a lip smack in a silence doesn't end it. A short sound close to a word, like the T in "it", is part of the word.
    private static func ignoreClicks(_ quiet: inout [Bool], rate: Double) {
        let click = Int(0.08 * rate), around = Int(0.15 * rate)
        var runs: [(quiet: Bool, from: Int, count: Int)] = []
        for (i, q) in quiet.enumerated() {
            if runs.last?.quiet == q { runs[runs.count - 1].count += 1 } else { runs.append((q, i, 1)) }
        }
        for i in runs.indices.dropFirst().dropLast() where !runs[i].quiet && runs[i].count <= click && runs[i - 1].count >= around && runs[i + 1].count >= around {
            for k in runs[i].from..<runs[i].from + runs[i].count { quiet[k] = true }
        }
    }

    package static func floor(_ peaks: [Float]) -> Float {
        let sorted = peaks.sorted()
        guard let loud = sorted.isEmpty ? nil : sorted[Int(Double(sorted.count - 1) * 0.95)], loud > 0 else { return 0 }
        return max(loud * 0.06, 0.002)
    }

    mutating func cut(_ pauses: [Pause], in length: Double) {
        // From the end, so what is taken out of a part doesn't move what comes earlier.
        for place in pauses.flatMap(\.places).reversed() {
            switch place {
            case let .recording(r): _ = addCut(r.start, r.end, why: Cut.pause, in: length)
            case let .part(id, r): cutPart(id, from: r.start, to: r.end)
            }
        }
    }
}
