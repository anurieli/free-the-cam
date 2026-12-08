import AVFoundation
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render

@MainActor
final class NoteUITests: XCTestCase {
    private func movie(_ url: URL) async throws {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        let w = ScreenWriter(url: url)
        for i in 0..<180 {
            w.append(out!, at: CMTime(seconds: Double(i) / 30, preferredTimescale: 600))
            try await Task.sleep(for: .milliseconds(5))
        }
        let problem: String? = await withCheckedContinuation { c in w.finish(at: 6) { c.resume(returning: $0) } }
        XCTAssertNil(problem)
    }

    private func open() async throws -> (EditorModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("Test.ftc/media/REC_1.mov")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await movie(url)
        try Package.create(dir.appendingPathComponent("Test.ftc"))
        let edit = EditorModel(await TakeLibrary.item(url))
        try await Task.sleep(for: .seconds(2))
        return (edit, dir)
    }

    func testResize() {
        var n = Note("x", start: 0, x: 0.2, y: 0.2, width: 0.3, height: 0.1)
        n.resize(corner: 1, 1, to: CGPoint(x: 0.9, y: 0.5))
        XCTAssertEqual([n.x, n.y, n.width, n.height].map { ($0 * 100).rounded() }, [20, 20, 70, 30])
        n.resize(corner: 0, 0, to: CGPoint(x: 5, y: -1))  // can't pass the other corner
        XCTAssertEqual(n.x, 0.9 - Note.smallest, accuracy: 1e-9)
        XCTAssertEqual(n.y, 0, accuracy: 1e-9)
        XCTAssertEqual(n.x + n.width, 0.9, accuracy: 1e-9)
        XCTAssertEqual(Note.rows([Note(start: 0, end: 2, x: 0, y: 0), Note(start: 1, x: 0, y: 0), Note(start: 3, x: 0, y: 0)], length: 6).map(\.row), [0, 1, 0])
    }

    func testAddEndDeleteUndo() async throws {
        let (edit, dir) = try await open()
        defer { edit.close(); try? FileManager.default.removeItem(at: dir) }
        edit.seek(1)
        edit.addNote(x: 0.5, y: 0.5)
        XCTAssertNotNil(edit.typing)
        XCTAssertNil(edit.timeline.notes, "a new note is only kept once it has words")
        edit.finishNote("   ")
        XCTAssertNil(edit.timeline.notes)
        XCTAssertFalse(edit.canUndo)
        edit.addNote(x: 0.5, y: 0.5)
        edit.cancelNote()
        XCTAssertNil(edit.timeline.notes)
        edit.addNote(x: 0.5, y: 0.5)
        edit.finishNote("Hello")
        let id = try XCTUnwrap(edit.selectedNote?.id)
        XCTAssertEqual(edit.selectedNote?.start, 1)
        XCTAssertNil(edit.selectedNote?.end)
        XCTAssertEqual(try XCTUnwrap(edit.selectedNote).x, 0.35, accuracy: 0.001)
        // A second one is not on top of the first.
        edit.addNote(x: 0.5, y: 0.5)
        edit.finishNote("Again")
        XCTAssertEqual(edit.timeline.notes?.count, 2)
        XCTAssertNotEqual(edit.timeline.notes?[1].x, edit.timeline.notes?[0].x)
        edit.undo()
        XCTAssertEqual(edit.timeline.notes?.count, 1)
        // X after it started sets the end and keeps it.
        edit.seek(3)
        edit.selection = .note(id)
        XCTAssertTrue(edit.endNote(id))
        XCTAssertEqual(try XCTUnwrap(edit.note(id)?.end), 3, accuracy: 0.05)
        XCTAssertNotNil(edit.told)
        edit.undo()
        XCTAssertNil(edit.note(id)?.end)
        // The Delete key does the same.
        edit.selection = .note(id)
        edit.deleteSelection()
        XCTAssertNotNil(edit.note(id)?.end)
        // Right after the start, or before it, it was a mistake and goes.
        edit.seek(1.2)
        XCTAssertTrue(edit.endNote(id))
        XCTAssertNil(edit.note(id))
        XCTAssertNil(edit.timeline.notes)
        XCTAssertNil(edit.selection)
        edit.undo()
        XCTAssertNotNil(edit.note(id))
        edit.deleteNote(id)
        XCTAssertNil(edit.timeline.notes)
        edit.undo()
        edit.tagNote(id, .logo)
        XCTAssertEqual(edit.note(id)?.tag, .logo)
        edit.undo()
        XCTAssertNil(edit.note(id)?.tag)
        XCTAssertEqual(try TakeStore.read(dir.appendingPathComponent("Test.ftc/media/REC_1.mov")).edit?.timeline?.notes?.count, 1)
    }

    func testDrag() async throws {
        let (edit, dir) = try await open()
        defer { edit.close(); try? FileManager.default.removeItem(at: dir) }
        edit.seek(2)
        edit.addNote(x: 0.5, y: 0.5)
        edit.finishNote("Move me")
        let id = try XCTUnwrap(edit.selectedNote?.id)
        edit.dragNote(id) { $0.x += 0.1 }
        edit.dragNote(id) { $0.x += 0.2 }
        edit.endDrag("Move Note")
        XCTAssertEqual(try XCTUnwrap(edit.note(id)).x, 0.55, accuracy: 0.001)
        edit.undo()
        XCTAssertEqual(try XCTUnwrap(edit.note(id)).x, 0.35, accuracy: 0.001)
        // Its edges on the timeline.
        edit.drag { EditorModel.with(note: id, in: &$0) { $0.end = 4 } }
        edit.drag { EditorModel.with(note: id, in: &$0) { $0.start = 1; $0.end = 4 } }
        edit.endDrag("Move Note")
        XCTAssertEqual([edit.note(id)?.start, edit.note(id)?.end], [1, 4])
        edit.undo()
        XCTAssertEqual(edit.note(id)?.start, 2)
        XCTAssertNil(edit.note(id)?.end)
        // Resized with a corner.
        edit.dragNote(id) { $0.resize(corner: 1, 1, to: CGPoint(x: 0.9, y: 0.9)) }
        edit.endDrag("Resize Note")
        XCTAssertEqual(try XCTUnwrap(edit.note(id)).width, 0.55, accuracy: 0.001)
        edit.undo()
        XCTAssertEqual(try XCTUnwrap(edit.note(id)).width, 0.3, accuracy: 0.001)
    }

    func testClearScreen() async throws {
        let (edit, dir) = try await open()
        defer { edit.close(); try? FileManager.default.removeItem(at: dir) }
        edit.seek(1)
        edit.addNote(x: 0.3, y: 0.3); edit.finishNote("One")
        edit.addNote(x: 0.7, y: 0.7); edit.finishNote("Two")
        edit.seek(2)
        XCTAssertEqual(edit.showing.count, 2)
        edit.clearScreen()
        XCTAssertEqual(edit.timeline.notes?.compactMap(\.end).count, 2)
        XCTAssertTrue(edit.showing.isEmpty)
        edit.undo()
        XCTAssertEqual(edit.showing.count, 2)
    }
}
