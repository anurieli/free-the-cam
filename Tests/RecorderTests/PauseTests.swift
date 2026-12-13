@testable import Document
@testable import Editing
@testable import Render
@testable import Recorder
import AppKit
import XCTest

final class PauseTests: XCTestCase {
    /// Loud, with silences.
    private func sound(_ seconds: Double, _ silences: ClosedRange<Double>...) -> [Float] {
        (0..<Int(seconds * 100)).map { i in silences.contains { $0.contains(Double(i) / 100 + 0.005) } ? 0.001 : 0.5 }
    }

    private func find(_ t: Timeline, _ rule: PauseRule, _ own: [Float], _ others: [String: [Float]] = [:]) -> [Timeline.Pause] {
        t.pauses(rule, in: Double(own.count) / 100, files: Set(others.keys), rate: 100) { fill in fill.map { $0.isHere ? own : others[$0.file] } ?? own }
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
