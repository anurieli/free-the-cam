@testable import Document
@testable import Editing
import XCTest

/// Made-up sound as numbers. Nothing is played.
final class WordTimesTests: XCTestCase {
    private func sound(_ seconds: Double, _ loud: ClosedRange<Double>...) -> [Float] {
        (0..<Int(seconds * 100)).map { i in loud.contains { $0.contains(Double(i) / 100 + 0.005) } ? 0.5 : 0.001 }
    }

    private func word(_ text: String, _ a: Double, _ b: Double) -> Word { Word(text: text, start: a, end: b) }

    private func settle(_ words: [Word], _ peaks: [Float]) -> [Word] { WordTimes.settled(words, peaks: peaks, rate: 100) }

    private func loud(_ w: Word, _ peaks: [Float]) -> Bool {
        let a = max(0, Int(w.start * 100)), b = min(peaks.count, Int((w.end * 100).rounded(.up)))
        let n = (a..<max(a, b)).filter { peaks[$0] > 0.01 }.count
        // A click at the edge of a word is not its sound.
        return n > 2 || (n > 0 && n * 4 >= b - a)
    }

    private func sane(_ before: [Word], _ after: [Word], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(before.map(\.text), after.map(\.text), file: file, line: line)
        for (i, w) in after.enumerated() {
            XCTAssertGreaterThan(w.end - w.start, 0, "\(w.text) has length", file: file, line: line)
            if i > 0 { XCTAssertGreaterThanOrEqual(w.start, after[i - 1].end - 1e-9, "\(w.text) is after \(after[i - 1].text)", file: file, line: line) }
        }
    }

    func testWordInSilenceBeforeAnOnsetMovesToIt() {
        let peaks = sound(6, 2...3, 4...5)
        let words = [word("hello", 1.7, 2.0), word("there", 4.0, 4.5)]
        let out = settle(words, peaks)
        sane(words, out)
        XCTAssertEqual(out[0].start, 2.0, accuracy: 0.011)
        XCTAssertEqual(out[0].end - out[0].start, 0.3, accuracy: 0.011)
        XCTAssertEqual(out[1], words[1], "a word with sound stays")
    }

    func testWordInSilenceAfterAnEndMovesBack() {
        let peaks = sound(6, 1...2, 4...5)
        let words = [word("hello", 1.0, 1.9), word("there", 2.1, 2.3)]
        let out = settle(words, peaks)
        sane(words, out)
        XCTAssertTrue(loud(out[1], peaks))
        XCTAssertGreaterThanOrEqual(out[1].start, out[0].end - 1e-9)
        XCTAssertLessThanOrEqual(out[1].end, 2.011)
        XCTAssertLessThan(out[0].end - out[0].start, 0.9, "it gave up a share of the sound")
    }

    func testTwoInARowShareTheSoundByLetters() {
        let peaks = sound(6, 2...3)
        let words = [word("a", 1.5, 1.7), word("bbb", 1.7, 1.9), word("three", 2.0, 2.4)]
        let out = settle(words, peaks)
        sane(words, out)
        for w in out { XCTAssertTrue(loud(w, peaks), w.text) }
        XCTAssertEqual(out[0].start, 2.0, accuracy: 0.011)
        XCTAssertLessThanOrEqual(out[2].end, 3.011)
        XCTAssertLessThan(out[0].end - out[0].start, out[1].end - out[1].start, "more letters, more of the sound")
    }

    func testStartAndEndOfTheFile() {
        let peaks = sound(5, 0.3...1, 3...4)
        let words = [word("first", 0, 0.2), word("mid", 0.5, 0.9), word("late", 4.2, 4.4), word("far", 4.8, 5.0)]
        let out = settle(words, peaks)
        sane(words, out)
        XCTAssertEqual(out[0].start, 0.3, accuracy: 0.011)
        XCTAssertEqual(out[1].start, 0.5, accuracy: 0.011)
        XCTAssertLessThanOrEqual(out[2].end, 4.011)
        XCTAssertTrue(loud(out[2], peaks))
        XCTAssertEqual(out[3], words[3], "no sound within half a second: it stays")
        XCTAssertEqual(settle(words, []), words)
        XCTAssertEqual(settle([], peaks), [])
    }

    func testPrefersTheFollowingOnsetWhenAboutEquallyNear() {
        let peaks = sound(6, 1...2, 2.5...3.5)
        let out = settle([word("x", 2.1, 2.2)], peaks)
        // 0.1 s after one sound and 0.3 s before the next: the nearer, behind.
        XCTAssertEqual(out[0].end, 2.0, accuracy: 0.011)
        let tie = settle([word("x", 2.2, 2.3)], sound(6, 1...2, 2.5...3.5))
        // 0.2 and 0.2: after wins.
        XCTAssertEqual(tie[0].start, 2.5, accuracy: 0.011)
    }

    func testIdempotentAndSettledWordsStay() {
        var random = Rng(7)
        for _ in 0..<200 {
            let (peaks, words) = random.take()
            let once = settle(words, peaks)
            XCTAssertEqual(settle(once, peaks), once)
        }
    }

    func testRandomTakesKeepOrderCountAndSound() {
        var random = Rng(11)
        var moved = 0
        for _ in 0..<300 {
            let (peaks, words) = random.take()
            let out = settle(words, peaks)
            sane(words, out)
            XCTAssertEqual(out.count, words.count)
            for (a, b) in zip(words, out) where a != b { moved += 1 }
            for (i, (a, b)) in zip(words, out).enumerated() {
                if !loud(a, peaks), a != b { XCTAssertTrue(loud(b, peaks), "\(b) was moved onto sound") }
                // A word with sound whose neighbors were fine is left alone.
                let near = [i - 1, i + 1].filter { words.indices.contains($0) }
                if loud(a, peaks), near.allSatisfy({ loud(words[$0], peaks) }) { XCTAssertEqual(a, b) }
            }
        }
        XCTAssertGreaterThan(moved, 100, "the test did move words")
    }

    func testBigTakeIsFast() {
        let peaks = (0..<360_000).map { Float($0 % 400 < 250 ? 0.5 : 0.001) }
        let words = (0..<12000).map { Word(text: "w\($0)", start: Double($0) * 0.3 + 0.1, end: Double($0) * 0.3 + 0.25) }
        let start = Date()
        let out = settle(words, peaks)
        XCTAssertEqual(out.count, 12000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    // MARK: Cuts and words

    func testPauseCutsStrikeNothing() {
        var t = Timeline()
        _ = t.addCut(1, 2, why: Timeline.Cut.pause, in: 10)
        _ = t.addCut(5, 6, why: "Words", in: 10)
        _ = t.addCut(8, 9, why: "Filler", in: 10)
        let inPause = word("a", 1.4, 1.6), inWords = word("b", 5.4, 5.6), inFiller = word("c", 8.4, 8.6)
        XCTAssertFalse(t.isCut(inPause))
        XCTAssertTrue(t.isCut(inWords))
        XCTAssertTrue(t.isCut(inFiller))
        // A pause that is settled hides nothing either.
        t.cuts[0].settled = true
        t.cuts[0].gone = true
        XCTAssertEqual(t.transcript([inPause, inWords], parts: [:]).map(\.text), ["a", "b"])
        // Deleted is not a pause.
        t.delete(.init(start: 3, end: 4), in: 10)
        XCTAssertEqual(t.transcript([word("d", 3.4, 3.6)], parts: [:]), [])
    }

    func testPutBackTakesAWordOutOfEveryCutOverIt() {
        var t = Timeline()
        _ = t.addCut(1, 3, why: "Words", in: 10)
        _ = t.addCut(1.5, 4, why: "Filler", in: 10)
        _ = t.addCut(2, 2.8, why: Timeline.Cut.pause, in: 10)
        let words = [word("a", 0.5, 0.9), word("b", 2.2, 2.6), word("c", 3.2, 3.6)]
        XCTAssertTrue(t.isCut(words[1]))
        t.restoreWords(1..<2, of: words)
        XCTAssertFalse(t.isCut(words[1]))
        XCTAssertTrue(t.isCut(words[2]), "the next word stays cut")
        XCTAssertFalse(t.cuts.contains { $0.on && $0.start < words[1].end && $0.end > words[1].start && !$0.isPause })
    }

    func testFillerCutsTheSoundOfTheFiller() {
        // The "um" is said at 3.0 to 3.3, and the model put it a little early, in the silence.
        let peaks = sound(6, 2...2.5, 3...3.3, 3.6...4)
        let words = [word("so", 2.0, 2.5), word("um", 2.7, 3.0), word("yes", 3.6, 4.0)]
        let found = [Fillers.Found(first: 1, last: 1, reason: "A hum", level: 1)]
        func cut(_ w: [Word]) -> Timeline.Range { Fillers.suggestions(found, sounds: [], in: w, .light, breaths: true, peaks: peaks, rate: 100)[0].range }
        let late = cut(words), right = cut(settle(words, peaks))
        XCTAssertGreaterThan(late.end, 0) // as it was
        XCTAssertFalse(late.start <= 3.01 && late.end >= 3.29, "without settling, the sound of the um stays")
        XCTAssertLessThanOrEqual(right.start, 3.01)
        XCTAssertGreaterThanOrEqual(right.end, 3.29)
    }

    // MARK: Across a join

    func testACutAcrossAJoinIsSkippedAndItsWordsStruck() {
        var t = Timeline()
        t.splits = [10]
        _ = t.addCut(9, 11, why: "Cut", in: 20)
        _ = t.addCut(14, 16, why: Timeline.Cut.pause, in: 20)
        t.cuts.append(.init(start: 5, end: 5, why: "Added", fill: .init(file: Timeline.Fill.here, parts: [.init(start: 12, end: 13)])))
        t.cuts.sort { $0.start < $1.start }
        let pieces = t.pieces(in: 20)
        for p in pieces where p.fill == nil {
            XCTAssertFalse(p.span.start < 11 && p.span.end > 9, "nothing of 9 to 11 plays: \(p.span)")
        }
        let words = [word("a", 8.8, 8.9), word("b", 9.4, 9.6), word("c", 10.4, 10.6), word("d", 11.1, 11.3), word("e", 14.9, 15.1)]
        XCTAssertEqual(words.map(t.isCut), [false, true, true, false, false])
        func plays(_ x: Double) -> Bool { pieces.contains { $0.fill == nil && $0.span.start <= x && x < $0.span.end } }
        XCTAssertEqual(words.map { plays($0.middle) }, [true, false, false, true, false], "e is in a pause: it is not struck, and its sound is not there")
    }

    func testStruckIsWhatDoesNotPlay() {
        var random = Rng(3)
        for _ in 0..<200 {
            let (peaks, words) = random.take()
            let heard = settle(words, peaks), length = Double(peaks.count) / 100
            var t = Timeline()
            for _ in 0..<random.int(4) {
                let a = random.double(length), b = a + 0.25 + random.double(2)
                if let id = t.addCut(a, b, why: ["Words", "Filler", "Cut", "Repeat"][random.int(4)], in: length), random.int(5) == 0, let i = t.cuts.firstIndex(where: { $0.id == id }) { t.cuts[i].on = false }
            }
            t.cut(t.pauses(.init(atLeast: 0.3, leave: 0.1), in: length, files: [], rate: 100) { _ in peaks }, in: length)
            let pieces = t.pieces(in: length)
            for w in heard {
                // Only words whose middle is in sound: a pause never holds sound.
                let cell = min(peaks.count - 1, Int(w.middle * 100))
                guard peaks[cell] > 0.01 else { continue }
                let plays = pieces.contains { $0.fill == nil && $0.span.start <= w.middle && w.middle < $0.span.end }
                XCTAssertEqual(t.isCut(w), !plays, "\(w) \(t.cuts.map { "\($0.why) \($0.start)-\($0.end) \($0.on)" })")
            }
        }
    }
}

/// The same numbers every time.
private struct Rng {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
    mutating func double(_ top: Double) -> Double { Double(next() % 100_000) / 100_000 * top }
    mutating func int(_ below: Int) -> Int { Int(next() % UInt64(below)) }

    /// Speech with silences, and words that are sometimes in the silence beside the sound they are.
    mutating func take() -> ([Float], [Word]) {
        var peaks: [Float] = [], words: [Word] = []
        var t = 0.0
        for n in 0..<(3 + int(10)) {
            let silence = 0.15 + double(1.2), speech = 0.25 + double(1.5)
            peaks += [Float](repeating: 0.001, count: Int(silence * 100))
            let from = Double(peaks.count) / 100
            peaks += [Float](repeating: 0.5, count: Int(speech * 100))
            let to = Double(peaks.count) / 100
            // Words in the speech, and now and then one that was put just beside it.
            var at = from
            while at + 0.1 < to {
                let end = min(to, at + 0.1 + double(0.3))
                words.append(Word(text: String(repeating: "x", count: 1 + int(6)) + "\(n)", start: at, end: end))
                at = end
            }
            if int(3) == 0 { words.insert(Word(text: "late\(n)", start: max(t, from - 0.2), end: from - 0.01 > max(t, from - 0.2) ? from - 0.01 : from), at: words.endIndex - 1 - (words.count > 1 ? 0 : 0)) }
            t = to
        }
        peaks += [Float](repeating: 0.001, count: 50)
        // Keep them in order, and apart.
        words.sort { ($0.start, $0.end) < ($1.start, $1.end) }
        var last = 0.0
        words = words.compactMap { w in
            guard w.start >= last - 1e-9, w.end > w.start else { return nil }
            last = w.end
            return w
        }
        return (peaks, words)
    }
}
