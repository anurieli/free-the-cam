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

    /// A click never goes quiet: it says why not, asks, says it copied, or starts.
    func testWhatAClickDoes() {
        let step = AppModel.overlayStep
        XCTAssertEqual(step(nil, true, false), .start)
        XCTAssertEqual(step(nil, false, false), .ask, "off is never a quiet copy")
        XCTAssertEqual(step(nil, true, true), .copy)
        XCTAssertEqual(step(nil, false, true), .copy, "turning jobs on wouldn't help without Claude Code")
        for isOn in [true, false] { for noClaude in [true, false] { XCTAssertEqual(step("Later", isOn, noClaude), .wait("Later")) } }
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
