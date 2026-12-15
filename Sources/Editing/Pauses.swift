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
    /// `peaks` gives a piece's sound, 0 to 1, `rate` a second: the recording's own, or that of what was put in. `words` are what is said in
    /// that sound, in its time, so a faint noise where nobody speaks is silence too. None: only the sound is known.
    func pauses(_ rule: PauseRule, in length: Double, files: Set<String>, rate: Double, words: (Fill?) -> [Word] = { _ in [] }, peaks: (Fill?) -> [Float]?) -> [Pause] {
        struct Run { var from: Int, count: Int, start: Double, length: Double, cut: UUID? }
        var runs: [Run] = [], quiet: [Bool] = [], floors: [String: Float] = [:], noises: [String: [Bool]] = [:]
        // Where the sound jumps: a cut, or a part that was put in.
        var joins: [Int] = [], last: (cut: UUID?, end: Double)?
        for p in pieces(in: length, files: files) {
            let sound = peaks(p.fill)
            // Quiet is measured against the loudest speech in that file, so a soft mic works too.
            let name = p.fill.flatMap { $0.isHere ? nil : $0.file } ?? ""
            let floor = floors[name] ?? Self.floor(sound ?? [])
            floors[name] = floor
            let noise = noises[name] ?? Self.noise(in: sound ?? [], floor: floor, words: words(p.fill), rate: rate)
            noises[name] = noise
            var into = 0.0
            for r in p.fill?.parts ?? [p.span] {
                let first = Int((r.start * rate).rounded()), count = max(0, Int((r.end * rate).rounded()) - first)
                if let last, last.cut != p.cut || abs(last.end - r.start) > 0.001 { joins.append(quiet.count) }
                last = (p.cut, r.end)
                runs.append(.init(from: quiet.count, count: count, start: p.cut == nil ? r.start : into, length: r.length, cut: p.cut))
                for i in first..<first + count {
                    // With no sound known, nothing is a pause. The sound can end a moment before the take does.
                    quiet.append(sound.map { sound in
                        guard !sound.isEmpty, i < sound.count + Int(0.1 * rate) else { return false }
                        let k = min(i, sound.count - 1)
                        return sound[k] < floor || noise[k]
                    } ?? false)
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
            var from = Double(s) / rate + (s == 0 ? 0 : air), to = Double(i) / rate - (i == quiet.count ? 0 : air)
            guard Double(i - s) / rate >= rule.atLeast - 0.0001, to - from >= Self.shortest else { continue }
            // What stays at a word must not be cut off from it: next to a cut it would be a silent scrap by itself. It goes to the other side.
            let here = joins.filter { $0 >= s && $0 <= i }.map { Double($0) / rate }
            let before = s == 0 ? nil : here.first { $0 < from - 0.0001 }, after = i == quiet.count ? nil : here.last { $0 > to + 0.0001 }
            let early = before.map { from - $0 } ?? 0, late = after.map { $0 - to } ?? 0
            from = before ?? from
            to = after ?? to
            if early > 0, after == nil, i < quiet.count, to - early - from >= Self.shortest, !here.contains(where: { $0 > to - early && $0 <= to }) { to -= early }
            if late > 0, before == nil, s > 0, to - late - from >= Self.shortest, !here.contains(where: { $0 >= from && $0 < from + late }) { from += late }
            var pause = Pause(places: [], length: 0)
            while next < runs.count, Double(runs[next].from + runs[next].count) / rate <= from { next += 1 }
            var n = next
            while n < runs.count, Double(runs[n].from) / rate < to {
                let run = runs[n], at = Double(run.from) / rate
                // To the very end of it, which can be between two measures.
                let r = Range(start: run.start + max(0, from - at), end: run.start + (to - at >= Double(run.count) / rate - 0.0001 ? run.length : to - at))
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

    /// Which of `peaks` are a faint, short noise where nobody speaks: a tick, a chair, lips. Speech to text can miss a word, so anything long
    /// or loud is never one, nor is what is close to it or to a word: that can be the end of it. Without words, there are none.
    package static func noise(in peaks: [Float], floor: Float, words: [Word], rate: Double) -> [Bool] {
        var out = [Bool](repeating: false, count: peaks.count)
        guard !words.isEmpty, floor > 0 else { return out }
        // Sounds this near each other are one, so a soft voice that comes and goes is long.
        let bridge = Int(0.05 * rate), longest = Int(0.2 * rate), around = Int(0.15 * rate), loudest = floor * 6
        var sounds: [(from: Int, to: Int, top: Float)] = []
        for (i, p) in peaks.enumerated() where p >= floor {
            if let last = sounds.last, i - last.to < bridge { sounds[sounds.count - 1] = (last.from, i + 1, max(last.top, p)) } else { sounds.append((i, i + 1, p)) }
        }
        // What has to stay, and room around it.
        var near = [Bool](repeating: false, count: peaks.count)
        func keep(_ from: Int, _ to: Int) { for i in max(0, from - around)..<max(0, from - around, min(peaks.count, to + around)) { near[i] = true } }
        for w in words { keep(Int((w.start * rate).rounded(.down)), Int((w.end * rate).rounded(.up))) }
        for s in sounds where s.to - s.from > longest || s.top >= loudest { keep(s.from, s.to) }
        for s in sounds where !(s.from..<s.to).contains(where: { near[$0] }) { for i in s.from..<s.to { out[i] = true } }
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
