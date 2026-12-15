@testable import Document
@testable import Editing
@testable import Render
@testable import Recorder
@testable import Transcription
import AppKit
import XCTest

final class PauseTests: XCTestCase {
    private var lookWords: [Word] = []

    /// Loud, with silences.
    private func sound(_ seconds: Double, _ silences: ClosedRange<Double>...) -> [Float] {
        (0..<Int(seconds * 100)).map { i in silences.contains { $0.contains(Double(i) / 100 + 0.005) } ? 0.001 : 0.5 }
    }

    private func find(_ t: Timeline, _ rule: PauseRule, _ own: [Float], _ others: [String: [Float]] = [:], words: [Word] = [], partWords: [String: [Word]] = [:]) -> [Timeline.Pause] {
        t.pauses(rule, in: Double(own.count) / 100, files: Set(others.keys), rate: 100, words: { fill in fill.map { $0.isHere ? words : partWords[$0.file] ?? [] } ?? words }) { fill in
            fill.map { $0.isHere ? own : others[$0.file] } ?? own
        }
    }

    func testTwoShortSilencesThatMeetAreOnePause() {
        // 0.5 s before a cut, 0.6 s after it.
        let own = sound(10, 2.5...3, 5...5.6)
        var t = Timeline()
        XCTAssertEqual(find(t, .init(atLeast: 1), own), [])
        _ = t.addCut(3, 5, why: "Cut", in: 10)
        let found = find(t, .init(atLeast: 1, leave: 0.2), own)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].length, 0.9, accuracy: 0.03)
        t.cut(found, in: 10)
        XCTAssertEqual(t.pieces(in: 10).reduce(0) { $0 + $1.length }, 7.1, accuracy: 0.03)
        XCTAssertEqual(find(t, .init(atLeast: 1, leave: 0.2), own), [], "looking again finds nothing more")
        XCTAssertEqual(t.cuts.filter { $0.why == "Pause" }.count, 2)
        // Put back, it's found again.
        t.cuts.removeAll { $0.why == "Pause" }
        XCTAssertEqual(find(t, .init(atLeast: 1, leave: 0.2), own), found)
    }

    func testLengthAndWhatStays() {
        let own = sound(10, 2...2.3, 5...6)
        XCTAssertEqual(find(.init(), .init(atLeast: 0.7), own).count, 1)
        XCTAssertEqual(find(.init(), .init(atLeast: 0.2, leave: 0.1), own).count, 2)
        XCTAssertEqual(find(.init(), .init(atLeast: 0.7, leave: 0.4), own)[0].length, 0.6, accuracy: 0.03)
        XCTAssertEqual(find(.init(), .init(atLeast: 0.7, leave: 0), own)[0].length, 0.94, accuracy: 0.03)
        XCTAssertEqual(find(.init(), .init(atLeast: 0.2, leave: 0.2), own).count, 2, "0.3 s can lose 0.1 s")
        XCTAssertEqual(find(.init(), .init(atLeast: 0.2, leave: 1), own), [], "nothing is left to take out")
        XCTAssertEqual(PauseRule(atLeast: 0).atLeast, 0.2)
    }

    func testSilenceInAPartThatWasPutIn() {
        let own = sound(10, 2.6...3), new = sound(4, 0...0.6, 2...3)
        var t = Timeline()
        t.cuts = [.init(start: 3, end: 3, why: "Inserted", fill: .init(file: "b.mov", parts: [.init(start: 0, end: 4)]))]
        let found = find(t, .init(atLeast: 0.7, leave: 0.2), own, ["b.mov": new])
        XCTAssertEqual(found.count, 2, "one across the join, one inside")
        t.cut(found, in: 10)
        XCTAssertEqual(t.pieces(in: 10, files: ["b.mov"]).reduce(0) { $0 + $1.length }, 14 - 0.8 - 0.8, accuracy: 0.05)
        XCTAssertEqual(find(t, .init(atLeast: 0.7, leave: 0.2), own, ["b.mov": new]), [])
        // Its sound isn't known.
        XCTAssertEqual(find(Timeline(), .init(), own, [:]), [])
    }

    func testAClickDoesNotEndASilence() {
        var own = sound(10, 2...3.2)
        for i in 255..<260 { own[i] = 0.5 }
        XCTAssertEqual(find(.init(), .init(atLeast: 1), own).count, 1)
        // A word does, and so does the end of one.
        for i in 255..<275 { own[i] = 0.5 }
        XCTAssertEqual(find(.init(), .init(atLeast: 1), own).count, 0)
        own = sound(10, 2...3)
        for i in 206..<210 { own[i] = 0.5 }
        XCTAssertEqual(find(.init(), .init(atLeast: 0.95), own).count, 0)
    }

    // MARK: Noises where nobody speaks (ARI-622)

    /// Speech to 2 s and from 8 s, and a silence between them with `noises`: where, how many hundredths, how loud.
    private func noisy(_ noises: [(at: Double, count: Int, level: Float)]) -> (sound: [Float], words: [Word]) {
        var own = sound(10, 2...8)
        for n in noises { for i in 0..<n.count { own[Int((n.at * 100).rounded()) + i] = n.level } }
        return (own, [.init(text: "before", start: 1, end: 2), .init(text: "after", start: 8, end: 9)])
    }

    /// Faint ticks close together, as in the take this was found in. Alone each is a click, together they ended the silence.
    private let ticks: [(at: Double, count: Int, level: Float)] = [(3.75, 1, 0.032), (3.85, 1, 0.033), (4.78, 6, 0.07), (4.88, 2, 0.05), (4.91, 5, 0.14), (6, 2, 0.04), (6.1, 1, 0.09), (6.15, 1, 0.05)]

    func testFaintNoisesWithNoWordsDoNotEndASilence() {
        let (own, words) = noisy(ticks), rule = PauseRule(atLeast: 0.3, leave: 0.2)
        XCTAssertGreaterThan(find(.init(), rule, own).count, 1, "by sound alone it is split")
        let found = find(.init(), rule, own, words: words)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].length, 5.8, accuracy: 0.03)
        var t = Timeline()
        t.cut(found, in: 10)
        XCTAssertEqual(t.pieces(in: 10).count, 2, "nothing is left between the words")
    }

    /// The start of REC_20261214_224345 and its 20 seconds without a word: every noise that broke them up, as measured, in hundredths and times the floor.
    func testTheTakeThisWasFoundIn() {
        var own = [Float](repeating: 0.002, count: 7200)
        func put(_ at: Double, _ count: Int, _ level: Float) { for i in 0..<count { own[Int((at * 100).rounded()) + i] = level } }
        let floor: Float = 0.00586
        for (at, count, level) in [(0.91, 1, 1.1), (1.02, 2, 1.2), (1.6, 1, 3.3), (1.72, 1, 1.2), (49.93, 1, 1.02), (49.98, 1, 1.5), (50.13, 2, 1.8), (50.39, 1, 2.2), (50.51, 1, 2.1),
                                   (50.53, 1, 1.1), (50.78, 6, 2.4), (50.88, 2, 1.6), (50.91, 5, 4.8), (53.75, 1, 1.02), (53.85, 1, 1.1), (58.76, 1, 3), (58.86, 1, 1.2), (58.91, 1, 1.6),
                                   (62.76, 1, 1.2), (62.86, 2, 1.1), (64.64, 2, 1.9), (64.67, 1, 1.1)] as [(Double, Int, Float)] { put(at, count, level * floor) }
        // Speech, at the level that makes that floor.
        put(3.48, 4520, floor / 0.06)
        put(69.38, 262, floor / 0.06)
        let words = [Word(text: "AI", start: 3.48, end: 4), Word(text: "report.", start: 48.32, end: 48.68), Word(text: "And", start: 69.38, end: 69.6)], rule = PauseRule(atLeast: 0.3, leave: 0.2)
        func cuts(_ words: [Word]) -> [Timeline.Range] { find(.init(), rule, own, words: words).flatMap(\.places).compactMap { if case let .recording(r) = $0 { return r } else { return nil } } }
        XCTAssertEqual(cuts([]).map { [$0.start, $0.end] }.filter { $0[0] > 48 }.count, 6, "what it did: five slivers left between six cuts")
        let now = cuts(words)
        XCTAssertEqual(now.count, 2)
        for (r, want) in zip(now, [(0, 3.38), (48.78, 69.28)]) {
            XCTAssertEqual(r.start, want.0, accuracy: 0.015)
            XCTAssertEqual(r.end, want.1, accuracy: 0.015)
        }
    }

    func testSoundThatCouldBeAMissedWordIsKept() {
        let rule = PauseRule(atLeast: 0.3, leave: 0.2)
        // Long, loud, and the short end of something long.
        for noises in [[(4.5, 30, 0.1)], [(4.5, 12, 0.4)], [(4.5, 30, 0.1), (4.9, 3, 0.06)]] as [[(at: Double, count: Int, level: Float)]] {
            let (own, words) = noisy(noises), found = find(.init(), rule, own, words: words)
            XCTAssertEqual(found, find(.init(), rule, own), "\(noises)")
            XCTAssertEqual(found.count, 2, "\(noises)")
        }
    }

    func testAFaintNoiseAtAWordIsPartOfIt() {
        let rule = PauseRule(atLeast: 0.3, leave: 0.2)
        // The T in "it", just after the word, and one just before the next.
        let (own, words) = noisy([(2.08, 3, 0.06), (7.9, 3, 0.06)]), found = find(.init(), rule, own, words: words)
        XCTAssertEqual(found, find(.init(), rule, own))
        guard case let .recording(r)? = found.first?.places.first else { return XCTFail("no pause") }
        XCTAssertGreaterThanOrEqual(r.start, 2.11)
        XCTAssertLessThanOrEqual(r.end, 7.9)
        // A word that is faint all through keeps its sound.
        let soft = noisy([(5, 8, 0.06), (5.12, 6, 0.05)]), said = soft.words + [Word(text: "uh", start: 5, end: 5.18)]
        XCTAssertEqual(find(.init(), rule, soft.sound, words: said.sorted { $0.start < $1.start }).count, 2)
    }

    // MARK: Scraps next to a cut (ARI-622)

    /// The pieces a take is left with, once its pauses are cut too.
    private func left(_ t: Timeline, _ rule: PauseRule, _ own: [Float]) -> [Timeline.Range] {
        var t = t
        t.cut(find(t, rule, own), in: Double(own.count) / 100)
        XCTAssertEqual(find(t, rule, own), [], "looking again finds nothing more")
        return t.kept(in: Double(own.count) / 100)
    }

    private func check(_ got: [Timeline.Range], _ want: [(Double, Double)], line: UInt = #line) {
        XCTAssertEqual(got.count, want.count, "\(got)", line: line)
        for (g, w) in zip(got, want) {
            XCTAssertEqual(g.start, w.0, accuracy: 0.011, line: line)
            XCTAssertEqual(g.end, w.1, accuracy: 0.011, line: line)
        }
    }

    func testABreathIsNotLeftByItselfNextToACut() {
        let rule = PauseRule(atLeast: 0.3, leave: 0.2)
        // A silence, then words that are cut: what stays is all at the word before.
        var t = Timeline()
        _ = t.addCut(5, 7, why: "Repeat", in: 10)
        check(left(t, rule, sound(10, 3...5)), [(0, 3.2), (7, 10)])
        // The other way round: cut words, then a silence.
        t = Timeline()
        _ = t.addCut(3, 5, why: "Filler", in: 10)
        check(left(t, rule, sound(10, 5...7)), [(0, 3), (6.8, 10)])
        // Cuts on both sides of it.
        t = Timeline()
        _ = t.addCut(2, 4, why: "Filler", in: 10)
        _ = t.addCut(6, 7, why: "Repeat", in: 10)
        check(left(t, rule, sound(10, 4...6)), [(0, 2), (7, 10)])
        // The cut ends a little before the words do, so their own breath stays with them.
        t = Timeline()
        _ = t.addCut(5, 6.95, why: "Repeat", in: 10)
        check(left(t, rule, sound(10, 3...5, 6.95...7)), [(0, 3.15), (6.95, 10)])
    }

    func testASplitInASilenceChangesNothing() {
        var t = Timeline()
        t.splits = [4.95]
        check(left(t, .init(atLeast: 0.3, leave: 0.2), sound(10, 3...5)), [(0, 3.1), (4.9, 10)])
    }

    func testNothingIsLeftAfterTheLastWord() {
        // The take is a little longer than its measured sound.
        let own = sound(10, 8...10)
        var t = Timeline()
        let found = t.pauses(.init(atLeast: 0.3, leave: 0.2), in: 10.018, files: [], rate: 100) { _ in own }
        t.cut(found, in: 10.018)
        let kept = t.kept(in: 10.018)
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept[0].end, 8.1, accuracy: 0.011)
    }

    func testNoisesInAPartThatWasPutIn() {
        let (part, words) = noisy(ticks), own = sound(4)
        var t = Timeline()
        t.cuts = [.init(start: 2, end: 2, why: "Inserted", fill: .init(file: "b.mov", parts: [.init(start: 0, end: 10)]))]
        let rule = PauseRule(atLeast: 0.3, leave: 0.2), main = [Word(text: "here", start: 1, end: 3)]
        XCTAssertGreaterThan(find(t, rule, own, ["b.mov": part], words: main).count, 1, "its words aren't known")
        XCTAssertEqual(find(t, rule, own, ["b.mov": part], words: main, partWords: ["b.mov": words]).count, 1)
    }

    @MainActor func testCommandScrollZooms() throws {
        let view = Wheel.Catcher()
        var got: [(x: Double, y: Double, pinch: Double)] = []
        view.action = { x, y, pinch, _ in got.append((x, y, pinch)) }
        for flags in [CGEventFlags(), .maskCommand] {
            let e = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0))
            e.flags = flags
            view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: e)))
        }
        XCTAssertEqual(got.count, 2)
        XCTAssertEqual(got[0].pinch, 0)
        XCTAssertNotEqual(got[0].y, 0)
        XCTAssertGreaterThan(got[1].pinch, 0, "up zooms in")
        XCTAssertEqual(got[1].y, 0)
    }

    /// Only looks at a real take: RECORDER_LOOK is its movie.
    func testLookAtARealTake() throws {
        guard let path = ProcessInfo.processInfo.environment["RECORDER_LOOK"] else { throw XCTSkip("no take") }
        let movie = URL(fileURLWithPath: path), t = try Edit.load(for: movie).timeline ?? Timeline()
        func sound(_ url: URL) throws -> [Float] { try EditMedia.peaks(of: EditMedia.wav(of: url) ?? url) }
        let own = try sound(movie), length = Double(own.count) / 100
        var others: [String: [Float]] = [:]
        for file in Set(t.parts) { others[file] = try? sound(movie.deletingLastPathComponent().appendingPathComponent(file)) }
        let before = t.pieces(in: length, files: Set(others.keys)).reduce(0) { $0 + $1.length }
        print("LOOK length \(length) after cuts \(before) cuts \(t.cuts.count) parts \(others.count)")
        func old(_ s: Double) -> [Timeline.Range] {
            let kept = t.kept(in: length)
            return Timeline.pauses(in: own, rate: 100, atLeast: s).filter { r in kept.contains { $0.start <= r.start && $0.end >= r.end } }
        }
        for s in [1, 0.7, 0.5, 0.3] {
            let found = find(t, .init(atLeast: s, leave: 0.2), own, others), was = old(s)
            print("LOOK \(s): now \(found.count) \(found.reduce(0) { $0 + $1.length }) s, at joins \(found.filter { $0.places.count > 1 }.count), before \(was.count) \(was.reduce(0) { $0 + $1.length }) s")
        }
        for p in find(t, .init(atLeast: 1, leave: 0.2), own, others) { print("LOOK pause \(p)") }
        // With the words, from the recording as it was: what is cut now that was not, and what is left with no word in it.
        // Only read, from where the app keeps them.
        let folder = Transcript.folder
        Transcript.folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Recorder")
        defer { Transcript.folder = folder }
        let words = WordTimes.settled(EditMedia.wav(of: movie).flatMap(Transcript.saved) ?? [], peaks: own, rate: 100), rule = PauseRule(atLeast: 0.3, leave: 0.2)
        func cut(_ words: [Word]) -> (seconds: Double, pieces: Int, empty: [Timeline.Range]) {
            // The other cuts stay, and the pauses are found again.
            var t = t
            t.cuts.removeAll { $0.why == Timeline.Cut.pause || $0.gone == true }
            t.cut(find(t, rule, own, others, words: words), in: length)
            let kept = t.kept(in: length)
            return (kept.reduce(0) { $0 + $1.length }, kept.count, kept.filter { k in !self.lookWords.contains { $0.start < k.end - 0.02 && $0.end > k.start + 0.02 } })
        }
        lookWords = words
        let was = cut([]), now = cut(words), floor = Timeline.floor(own)
        print("LOOK words \(words.count): kept \(was.seconds) s in \(was.pieces), with words \(now.seconds) s in \(now.pieces)")
        print("LOOK empty before \(was.empty.count) \(was.empty.reduce(0) { $0 + $1.length }) s, after \(now.empty.count) \(now.empty.reduce(0) { $0 + $1.length }) s")
        for r in now.empty { print("LOOK still \(r.start)-\(r.end) peak \((own[Int(r.start * 100)..<min(own.count, Int(r.end * 100))].max() ?? 0) / floor)") }
        let noise = Timeline.noise(in: own, floor: floor, words: words, rate: 100)
        var i = 0
        while i < noise.count {
            guard noise[i] else { i += 1; continue }
            let a = i
            while i < noise.count, noise[i] { i += 1 }
            print("LOOK noise \(Double(a) / 100) for \((i - a) * 10) ms peak \((own[a..<i].max() ?? 0) / floor)")
        }
    }

    // MARK: Paused mode (ARI-495)

    func testPausedKeys() {
        XCTAssertEqual(AppModel.pausedCommand(key: " ", keyCode: 49, paused: true, over: false), .play)
        XCTAssertEqual(AppModel.pausedCommand(key: "\r", keyCode: 36, paused: true, over: false), .continueRecording)
        XCTAssertEqual(AppModel.pausedCommand(key: "s", keyCode: 1, paused: true, over: false), .split)
        XCTAssertEqual(AppModel.pausedCommand(key: "h", keyCode: 4, paused: true, over: false), .toggleCuts)
    }

    func testPlayOnlyWhilePaused() {
        XCTAssertNil(AppModel.pausedCommand(key: " ", keyCode: 49, paused: false, over: false), "Space while rolling still pauses")
    }

    func testOverKeepsOldKeys() {
        XCTAssertNil(AppModel.pausedCommand(key: " ", keyCode: 49, paused: true, over: true))
        XCTAssertNil(AppModel.pausedCommand(key: "\r", keyCode: 36, paused: true, over: true))
    }

    func testWhatPicksPause() {
        XCTAssertTrue(AppModel.pausesForPick(10...12, last: 20...25, growing: nil))
        XCTAssertFalse(AppModel.pausesForPick(21...22, last: 20...25, growing: nil))
        XCTAssertFalse(AppModel.pausesForPick(12...13, last: 20...25, growing: 11...25))
    }

    func testDeleteCutsAPickAndBringsBackOnlyAClickedCut() {
        XCTAssertEqual(AppModel.deleteCommand(taking: true, picked: true, paused: true, clickedCut: false), .cutPicked)
        XCTAssertEqual(AppModel.deleteCommand(taking: true, picked: true, paused: false, clickedCut: false), .cutPicked)
        XCTAssertEqual(AppModel.deleteCommand(taking: true, picked: false, paused: true, clickedCut: true), .dontCut)
        // The cut Delete just made is selected, but not clicked: a second Delete does nothing.
        XCTAssertNil(AppModel.deleteCommand(taking: true, picked: false, paused: true, clickedCut: false))
        XCTAssertNil(AppModel.deleteCommand(taking: true, picked: false, paused: false, clickedCut: true), "rolling, Delete never brings a cut back")
        XCTAssertNil(AppModel.deleteCommand(taking: false, picked: true, paused: false, clickedCut: false))
    }

    func testOnlyAClickedMarkStaysWhilePaused() {
        XCTAssertTrue(AppModel.keepsSelection(dragging: false, expired: true, paused: true, clicked: true))
        XCTAssertFalse(AppModel.keepsSelection(dragging: false, expired: true, paused: true, clicked: false), "a Scrap selected before the pause goes")
        XCTAssertFalse(AppModel.keepsSelection(dragging: false, expired: true, paused: false, clicked: true))
        XCTAssertTrue(AppModel.keepsSelection(dragging: false, expired: false, paused: true, clicked: false))
        XCTAssertTrue(AppModel.keepsSelection(dragging: true, expired: true, paused: false, clicked: false))
    }

    func testFollowVoiceDoesNotListenToPlayback() {
        XCTAssertFalse(AppModel.followsVoice(playing: true))
        XCTAssertTrue(AppModel.followsVoice(playing: false), "paused and not playing, reading ahead still moves the script")
    }

    func testPlaybackTakesTheCamerasPlaceOnlyWhilePausedWithAPlacePicked() {
        XCTAssertTrue(PreviewNSView.showsPlayback(paused: true, loaded: true, playhead: true))
        XCTAssertFalse(PreviewNSView.showsPlayback(paused: false, loaded: true, playhead: true), "recording again shows the live camera")
        XCTAssertFalse(PreviewNSView.showsPlayback(paused: true, loaded: false, playhead: true), "nothing to show until the take is read")
        XCTAssertFalse(PreviewNSView.showsPlayback(paused: true, loaded: true, playhead: false), "paused with nothing picked shows the live camera")
    }
}
