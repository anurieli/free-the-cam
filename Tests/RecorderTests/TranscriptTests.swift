@testable import Recorder
import SwiftUI
import XCTest

final class TranscriptTests: XCTestCase {
    /// Half a second a word, the first four fifths of it spoken.
    private func words(_ text: String) -> [Word] {
        text.split(separator: " ").enumerated().map { Word(text: String($1), start: Double($0) / 2, end: Double($0) / 2 + 0.4) }
    }

    func testSplitAndTidy() {
        let w = Transcript.split(" Hello there ", start: 1, end: 2)
        XCTAssertEqual(w.map(\.text), ["Hello", "there"])
        XCTAssertEqual(w[1].start, 1.5, accuracy: 0.001)
        XCTAssertEqual(w[1].end, 2, accuracy: 0.001)
        XCTAssertEqual(Transcript.split(" ", start: 0, end: 1), [])
        XCTAssertEqual(Transcript.tidy([Word(text: ",", start: 1, end: 1.1), Word(text: "So", start: 0, end: 1)]).map(\.text), ["So,"])
    }

    func testFind() {
        let w = words("Um, I like this. You know, uh the THING is, you knew")
        XCTAssertEqual(Transcript.fillers(in: w), [.init(words: 0..<1, sure: true), .init(words: 2..<3, sure: false), .init(words: 4..<6, sure: false), .init(words: 6..<7, sure: true)])
        XCTAssertEqual(Transcript.find("the thi", in: w), [7..<9])
        XCTAssertEqual(Transcript.find("you", in: w).count, 2)
        XCTAssertEqual(Transcript.find("  ", in: w), [])
        XCTAssertNil(Transcript.index(at: -1, in: w))
        XCTAssertEqual(Transcript.index(at: 1.2, in: w), 2)
        XCTAssertEqual(Transcript.index(at: 99, in: w), w.count - 1)
    }

    func testCutAndPutBack() {
        let w = words("a b c d e f g h")
        var t = Timeline()
        t.cutWords(2..<6, of: w, why: "Words", in: 4)
        XCTAssertEqual(w.map(t.isCut), [false, false, true, true, true, true, false, false])
        XCTAssertEqual(t.cuts[0].start, 1)
        XCTAssertEqual(t.cuts[0].end, 3, accuracy: 0.001)  // up to the next word, not into it
        t.restoreWords(3..<4, of: w)
        XCTAssertEqual(w.map(t.isCut), [false, false, true, false, true, true, false, false])
        t.restoreWords(0..<8, of: w)
        XCTAssertEqual(t.cuts, [])
        // Retakes come back whole, and added parts stay.
        t.recordOver(.init(start: 1, end: 3), with: .init(file: "x", parts: [.init(start: 0, end: 1)]), in: 4)
        t.insert(.init(file: "y", parts: [.init(start: 0, end: 1)]), at: 1.5)
        t.restoreWords(2..<3, of: w)
        XCTAssertEqual(t.cuts.map(\.on), [false, true])
    }

    @MainActor
    func testInTheEditor() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["RECORDER_TAKE"] else { throw XCTSkip("no RECORDER_TAKE") }
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let all = await TakeLibrary.scan(URL(fileURLWithPath: path)).0
        let source = try XCTUnwrap(all.first)
        let files = try CaptureEngine.newFiles(root: root, date: Date(), folder: root.appendingPathComponent("Test.ftc/media"))
        try fm.copyItem(at: source.movie, to: files.movie)
        try fm.copyItem(at: XCTUnwrap(source.wav), to: files.wav)
        let w = words("So um this is what I wanted to say today")
        Transcript.save(w, for: files.wav)
        defer { try? fm.removeItem(at: Transcript.cache(for: files.wav)) }
        let edit = EditorModel(await TakeLibrary.item(files.movie))
        defer { edit.close() }
        try await Task.sleep(for: .seconds(3))
        XCTAssertEqual(edit.words, .ready(w))
        edit.wordPick = 1..<2
        edit.deleteSelection()
        XCTAssertNil(edit.wordPick)
        XCTAssertTrue(edit.timeline.isCut(w[1]))
        XCTAssertEqual(try TakeStore.read(files.movie).edit?.timeline?.cuts.map(\.why), ["Words"])
        edit.undo()
        XCTAssertFalse(edit.timeline.isCut(w[1]))
        edit.cut([1..<2, 5..<7], why: "Filler")
        edit.seek(4)
        guard let out = env["RECORDER_SHOTS"] else { return }
        let host = NSHostingView(rootView: TranscriptPanel(model: .shared, edit: edit).padding(12).preferredColorScheme(.dark).background(Color.panel))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .seconds(1))
        edit.seek(3.1)
        try await Task.sleep(for: .seconds(0.5))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("transcript.png"))
    }
}
