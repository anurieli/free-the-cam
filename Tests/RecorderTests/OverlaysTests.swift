import SwiftUI
import XCTest
@testable import Document
@testable import Recorder

final class OverlaysTests: XCTestCase {
    private let fm = FileManager.default

    func testFilesAreMadeOnceAndNeverWrittenOver() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("overlays-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let training = TrainingFolder(root: root, trash: { try FileManager.default.removeItem(at: $0) })
        XCTAssertTrue(training.ensureOverlays())
        XCTAssertEqual(try String(contentsOf: training.overlayInstructions, encoding: .utf8), TrainingFolder.instructionsText)
        XCTAssertEqual(try String(contentsOf: training.overlayLessons, encoding: .utf8), TrainingFolder.lessonsText)
        // The person's words, and Claude's lessons, stay.
        try Data("Mine".utf8).write(to: training.overlayInstructions)
        try Data("2026-12-13: captions smaller".utf8).write(to: training.overlayLessons)
        XCTAssertTrue(training.ensureOverlays())
        XCTAssertEqual(try String(contentsOf: training.overlayInstructions, encoding: .utf8), "Mine")
        XCTAssertEqual(try String(contentsOf: training.overlayLessons, encoding: .utf8), "2026-12-13: captions smaller")
        XCTAssertTrue(TrainingFolder.readmeText.contains("## overlays/"))
        for text in [TrainingFolder.instructionsText, TrainingFolder.lessonsText] { XCTAssertNil(text.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{2013}\u{2014}"))) }
    }

    /// A click never goes quiet, and never makes a finished video instead.
    func testWhatAClickDoes() {
        XCTAssertEqual(AppModel.overlayStep(wait: nil, noClaude: false), .check)
        XCTAssertEqual(AppModel.overlayStep(wait: nil, noClaude: true), .noClaude)
        for noClaude in [true, false] { XCTAssertEqual(AppModel.overlayStep(wait: "Later", noClaude: noClaude), .wait("Later")) }
    }

    private var movie: URL { URL(fileURLWithPath: "/tmp/REC_1.mov") }

    private var noted: Timeline {
        var t = Timeline()
        t.cuts = [.init(start: 0, end: 10, why: "Mine")]
        var logo = Note(" Logo of the shop ", start: 12.5, end: 15, x: 0.02, y: 0.02)
        logo.tag = .logo
        logo.link = "https://example.com/logo"
        logo.placement = .beside
        var bare = Note("", start: 18, end: 19, x: 0, y: 0)
        bare.tag = .zoom
        t.notes = [Note("Second", start: 20.25, x: 0, y: 0), logo, bare, Note("", start: 25, x: 0, y: 0), Note("Gone", start: 1, end: 3, x: 0, y: 0)]
        t.generalNotes = "Keep it calm"
        return t
    }

    func testClaudeGetsEveryPartOfEveryNote() throws {
        let brief = OverlayBrief(noted, take: movie, length: 30), s = brief.sentence
        XCTAssertTrue(s.contains("12.5 to 15.0 seconds: Logo of the shop\n"), "in the recording, whatever is cut: \(s)")
        XCTAssertEqual(brief.sent.count, 3)
        for item in brief.sent {
            for part in [item.times, item.text, item.id.uuidString, item.tagName, item.meaning, item.link, item.placement?.name, item.place].compactMap({ $0 }) where !part.isEmpty { XCTAssertTrue(s.contains(part), part) }
        }
        for part in ["Tag: Logo. Show a logo here.", "Link: https://example.com/logo", "Beside me", "top left (x 0.02", "Tag: Zoom", "20.2", "Keep it calm", "set_layers", "only what is asked for"] { XCTAssertTrue(s.contains(part), part) }
        XCTAssertLessThan(try XCTUnwrap(s.range(of: "Logo of")).lowerBound, try XCTUnwrap(s.range(of: "Second")).lowerBound)
    }

    func testNotesClaudeCantUseAreShownAndNotSent() {
        let brief = OverlayBrief(noted, take: movie, length: 30)
        XCTAssertEqual(brief.items.map(\.skip), [.cut, nil, nil, nil, .empty])
        XCTAssertFalse(brief.sentence.contains("Gone"))
        XCTAssertTrue(brief.sentence.contains("Leave those"))
    }

    func testNothingWrittenIsNothingToStart() {
        // The template nobody filled in isn't words of the person's.
        let none = OverlayBrief(Timeline(), take: movie, length: 30)
        XCTAssertTrue(none.isEmpty)
        XCTAssertFalse(none.sentence.contains("Captions:"))
        var t = Timeline()
        t.generalNotes = "Captions all the way through"
        let whole = OverlayBrief(t, take: movie, length: 30)
        XCTAssertFalse(whole.isEmpty)
        XCTAssertTrue(whole.sentence.contains("For the whole video:\nCaptions all the way through"))
    }

    /// Pictures of the page, when a folder for them is given. No window is ever shown.
    @MainActor func testPicturesOfThePage() async throws {
        guard let out = ProcessInfo.processInfo.environment["OVERLAY_SHOTS"] else { throw XCTSkip("OVERLAY_SHOTS is not set") }
        var opened = noted
        var door = Note("Like a black bar door", tag: .transition, start: 0, end: 5, x: 0, y: 0)
        door.transition = .barDoor
        opened.notes?.append(door)
        for (name, brief) in [("notes", OverlayBrief(opened, take: movie, length: 30)), ("none", OverlayBrief(Timeline(), take: movie, length: 30))] {
            let view = OverlaySheet(brief: brief, kit: .standard, turnsOn: name == "notes", start: {}, close: {})
                .foregroundStyle(.white).buttonStyle(.pill).background(Color(white: 0.13)).fixedSize()
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("overlays-\(name).png"))
            XCTAssertFalse(window.isVisible)
            window.close()
        }
    }

    func testPromptPointsAtTheFilesAndWhereTheResultGoes() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("overlays-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let training = TrainingFolder(root: root.appendingPathComponent("Training"), trash: { try FileManager.default.removeItem(at: $0) })
        let exports = root.appendingPathComponent("exports", isDirectory: true)
        let folder = exports.appendingPathComponent("REC_1_for-claude_v2 - My title", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = Handoff.finishedPrompt(title: "My video", folder: folder, training: training)
        XCTAssertTrue(text.contains(training.overlayInstructions.path))
        XCTAssertTrue(text.contains(training.overlayLessons.path))
        XCTAssertTrue(text.contains("new folder in \(exports.path) named REC_1_overlays_vN"))
        XCTAssertTrue(text.contains("caption.md"))
        // What Claude saves that way is listed with the take's exports, with its caption.
        let made = exports.appendingPathComponent("REC_1_overlays_v1", isDirectory: true)
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        try Data().write(to: made.appendingPathComponent("final.mp4"))
        try Data("Post this".utf8).write(to: made.appendingPathComponent("caption.md"))
        let found = try XCTUnwrap(Exports.list(take: "REC_1", in: exports).first { $0.kind == "overlays" })
        XCTAssertEqual(found.label, "Overlays v1")
        XCTAssertEqual(found.videos.count, 1)
        XCTAssertEqual(found.caption.flatMap(Exports.captionText), "Post this")
    }
}
