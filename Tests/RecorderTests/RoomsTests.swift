import AppKit
@testable import Document
@testable import Recorder
import XCTest

/// Going between Record and the Cutting room, and finding your way there with the keys.
final class RoomsTests: XCTestCase {
    @MainActor
    func testRoomsAndKeys() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rooms-\(UUID().uuidString)"), model = AppModel.shared
        defer {
            model.closeEditor(); model.room = .record; model.pickNone()
            try? FileManager.default.removeItem(at: dir)
            UserDefaults.standard.removeObject(forKey: "recordingsFolder")
        }
        for n in 1...5 { _ = try await DrawnTakes.make(dir, n, title: "Take \(n)", wide: false, seconds: 1) }
        model.library.use(dir)
        for _ in 0..<200 where model.library.shown.count < 5 { try await Task.sleep(for: .milliseconds(25)) }
        let shown = model.library.shown
        XCTAssertEqual(shown.count, 5)

        model.go(.record)
        XCTAssertTrue(model.recording)
        XCTAssertFalse(model.showTakes)
        model.go(.cutting)
        XCTAssertFalse(model.recording)
        XCTAssertTrue(model.showTakes)

        model.gridColumns = 3
        model.pickNext(1)
        XCTAssertEqual(model.picked, [shown[0].id], "The first key picks the first take")
        model.pickNext(1)
        XCTAssertEqual(model.picked, [shown[1].id])
        model.pickNext(model.gridColumns)
        XCTAssertEqual(model.picked, [shown[4].id], "Down goes a row")
        model.pickNext(1)
        XCTAssertEqual(model.picked, [shown[4].id], "It stops at the last one")
        model.pick(shown[2])
        model.pickNext(1)
        XCTAssertEqual(model.picked, [shown[3].id], "The arrows go on from the take that was clicked")


        // Opening a take from Record goes to the Cutting room, and back leaves you there.
        model.go(.record)
        XCTAssertTrue(model.picked.isEmpty)
        model.openEditor(shown[0])
        XCTAssertEqual(model.room, .cutting)
        XCTAssertFalse(model.showTakes)
        XCTAssertFalse(model.recording)
        model.closeEditor()
        XCTAssertTrue(model.showTakes)

        // From a take, the Cutting room's row goes back to all takes, and Record closes it.
        model.openEditor(shown[0])
        model.go(.cutting)
        XCTAssertNil(model.edit)
        model.openEditor(shown[0])
        model.go(.record)
        XCTAssertNil(model.edit)
        XCTAssertTrue(model.recording)
    }

    func testVersions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("versions-\(UUID().uuidString)"), project = dir.appendingPathComponent("A.ftc")
        defer { try? FileManager.default.removeItem(at: dir) }
        for folder in ["media", "exports"] { try FileManager.default.createDirectory(at: project.appendingPathComponent(folder), withIntermediateDirectories: true) }
        let takes = ["REC_20261201_101010", "REC_20261201_111111", "REC_20261201_121212"].map { project.appendingPathComponent("media/\($0).mov") }
        for take in takes { try Data().write(to: take) }
        for name in ["REC_20261201_101010_edit_v1.mp4", "REC_20261201_101010_edit_v3 - My title.mp4", "REC_20261201_111111_raw_v2"] {
            try Data().write(to: project.appendingPathComponent("exports/\(name)"))
        }
        XCTAssertEqual(Exports.versions(of: takes), ["REC_20261201_101010": 3], "Only finished videos count, the newest one")
    }
}
