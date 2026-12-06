@testable import Recorder
import XCTest

final class StoreTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private let recorded = """
        {"schema":"recorder.take/1","id":null,"started_at":"2026-12-06T17:14:30-05:00","duration_s":10,"camera":"Cam","script":null,
         "video":{"file":"REC_1.mov","width":3840,"height":2160,"fps":30,"codec":"hevc","dropped_frames":0},
         "audio":{"file":"REC_1.WAV","device":"Mic","sample_rate":48000},"segments":[{"start":0,"end":10,"first_line":null,"last_line":null}],
         "mutes":[],"line_times":[],"marks":[{"type":"cut","start":1,"end":2,"reason":"scrap"},{"type":"keeper","at":5}]}
        """
    /// As the first version of the editor saved it.
    private let edited = """
        {"schema":"recorder.edit/1","title":"Intro","timeline":{"cuts":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","start":1,"end":2,"why":"Scrap","on":true}],
         "splits":[3],"quiet":[{"start":4,"end":5}],"stars":[5],"voiceOn":true,"pictureOn":true,"volume":0.8,"clean":true}}
        """
    private let scened = """
        {"schema":"recorder.scene/1","frame":"tall","changes":[{"at":0,"scene":{"mode":"overlay","box":{"x":0.5,"y":0.2,"width":0.4}}}]}
        """
    /// A project's take document, version 1.
    private var document: String {
        #"{"schema":"freethecam.take/1","id":"REC_1","recording":\#(recorded),"edit":\#(edited),"scene":\#(scened),"media":[{"role":"camera","file":"REC_1.mov","bytes":5,"fingerprint":"ab"}]}"#
    }

    private func make(_ path: String, _ text: String = "video") throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func check(_ movie: URL, project: String?) async throws {
        let takes = await TakeLibrary.scan(root).0
        let take = try XCTUnwrap(takes.first { $0.movie.standardizedFileURL.path == movie.standardizedFileURL.path })
        XCTAssertEqual(take.project, project)
        XCTAssertEqual(take.title, "Intro")
        XCTAssertEqual([take.width, take.cuts, take.stars], [3840, 1, 1])
        XCTAssertEqual(take.length, 10)
        let edit = try Edit.load(for: movie)
        XCTAssertEqual(edit.timeline?.volume, 0.8)
        XCTAssertEqual(SceneFile.load(for: movie)?.frame, .tall)
    }

    func testOldTakesAreReadInPlace() async throws {
        let movie = try make("2026-12-06/REC_1.mov")
        let json = try make("2026-12-06/REC_1.take.json", recorded)
        _ = try make("2026-12-06/REC_1.edit.json", edited)
        _ = try make("2026-12-06/REC_1.scene.json", scened)
        try await check(movie, project: nil)
        var edit = try Edit.load(for: movie)
        edit.title = "Other"
        try edit.save(for: movie)
        XCTAssertEqual(try String(contentsOf: movie, encoding: .utf8), "video")
        XCTAssertEqual(try String(contentsOf: json, encoding: .utf8), recorded)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["2026-12-06"])
    }

    func testProjectTakes() async throws {
        let movie = try make("Course.ftc/media/REC_1.mov")
        let doc = try make("Course.ftc/takes/REC_1.json", document)
        try await check(movie, project: "Course")
        // Each kind of change leaves the rest alone.
        var edit = try Edit.load(for: movie)
        edit.title = "Other"
        try edit.save(for: movie)
        try SceneFile(frame: .wide).save(for: movie)
        XCTAssertEqual(try TakeStore.read(movie).edit?.title, "Other")
        XCTAssertEqual(try TakeStore.read(movie).recording?.duration, 10)
        XCTAssertEqual(try TakeStore.read(movie).media?.first?.fingerprint, "ab")
        XCTAssertEqual(SceneFile.load(for: movie)?.frame, .wide)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Course.ftc/media").path), ["REC_1.mov"])

        // Never replaces what it cannot read.
        for text in ["{", document.replacingOccurrences(of: "freethecam.take/1", with: "freethecam.take/2")] {
            try Data(text.utf8).write(to: doc)
            XCTAssertThrowsError(try Edit().save(for: movie))
            XCTAssertEqual(try String(contentsOf: doc, encoding: .utf8), text)
        }
    }

    func testNewerEditIsRefused() throws {
        let movie = try make("2026-12-06/REC_1.mov")
        _ = try make("2026-12-06/REC_1.edit.json", edited.replacingOccurrences(of: "edit/1", with: "edit/2"))
        XCTAssertThrowsError(try Edit.load(for: movie))
    }

    func testManyWritersLoseNothing() throws {
        let movie = try make("Course.ftc/media/REC_1.mov")
        try Package.create(root.appendingPathComponent("Course.ftc"))
        let take = try JSONDecoder().decode(Take.self, from: Data(recorded.utf8))
        DispatchQueue.concurrentPerform(iterations: 60) { i in
            switch i % 3 {
            case 0: try? TakeStore.update(movie) { $0.recording = take }
            case 1: try? Edit(title: "x").save(for: movie)
            default: try? SceneFile(frame: .tall).save(for: movie)
            }
        }
        let doc = try TakeStore.read(movie)
        XCTAssertEqual(doc.recording, take)
        XCTAssertEqual(doc.edit?.title, "x")
        XCTAssertEqual(doc.scene?.frame, .tall)
    }

    /// From a new recording to the Trash-free end: names, hand-off copy, fingerprints, moving and renaming.
    @MainActor
    func testNewTakes() async throws {
        let library = TakeLibrary(root: root)
        library.current = nil
        let files = try CaptureEngine.newFiles(root: root, date: Date(timeIntervalSince1970: 0), folder: library.folder)
        XCTAssertEqual(files.movie.path, root.appendingPathComponent("Inbox.ftc/media/\(files.baseName).mov").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Inbox.ftc/project.json").path))
        try Data("video".utf8).write(to: files.movie)
        try Data("sound".utf8).write(to: files.wav)
        let take = try JSONDecoder().decode(Take.self, from: Data(recorded.utf8))
        let copy = try TakeFileWriter(files).save(take)
        XCTAssertEqual(copy.deletingLastPathComponent().lastPathComponent, "cache")
        XCTAssertEqual(try JSONDecoder().decode(Take.self, from: Data(contentsOf: copy)), take)
        try TakeStore.register(files.movie)
        XCTAssertEqual(try TakeStore.read(files.movie).media?.map(\.role), [.camera, .mic])
        // The name is taken, even with only the document left.
        XCTAssertNotEqual(try CaptureEngine.newFiles(root: root, date: Date(timeIntervalSince1970: 0), folder: library.folder).baseName, files.baseName)

        try library.addProject("Course")
        XCTAssertThrowsError(try library.addProject("course"))
        library.current = nil
        let item = await TakeLibrary.item(files.movie)
        XCTAssertNil(item.project)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Inbox.ftc/cache"))
        try library.move(item, to: "Course")
        var all = await TakeLibrary.scan(root)
        XCTAssertEqual(all.0.map(\.project), ["Course"])
        XCTAssertEqual(all.0[0].width, 3840)
        _ = try make("Course/REC_OLD.mov")  // an older take in the same project
        try library.renameProject("Course", to: "Class")
        all = await TakeLibrary.scan(root)
        XCTAssertEqual(all.1, ["Class"])
        XCTAssertEqual(Set(all.0.map(\.project)), ["Class"])
        // Parts are found across both kinds of folder.
        let packed = try XCTUnwrap(all.0.first { $0.name != "REC_OLD" }), old = try XCTUnwrap(all.0.first { $0.name == "REC_OLD" })
        XCTAssertNotNil(EditMedia.find("REC_OLD.mov", near: packed.movie))
        XCTAssertNotNil(EditMedia.find(packed.movie.lastPathComponent, near: old.movie))
        UserDefaults.standard.removeObject(forKey: "project")
    }

    /// The parts that must work without a window.
    func testNoInterfaceInTheCore() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Recorder")
        let core = ["Core", "Capture", "Take", "Store", "Editor/Edit.swift", "Editor/EditMedia.swift", "Editor/VoiceCleaner.swift", "Transcript/Transcript.swift", "Editor/Blur.swift", "Interop/RawPackage.swift", "Transcript/Transcriber.swift",
                    "Screen/Scene.swift", "Screen/SceneCompositor.swift", "Screen/ScreenCapture.swift",
                    "Prompter/LineMatcher.swift", "Prompter/PrompterScript.swift", "Prompter/ScriptFile.swift"]
        for path in core {
            let url = source.appendingPathComponent(path)
            let files = path.hasSuffix(".swift") ? [url] : try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            XCTAssertFalse(files.isEmpty)
            for file in files {
                let text = try String(contentsOf: file, encoding: .utf8)
                for banned in ["import SwiftUI", "import AppKit", "AppModel", "EditorModel"] {
                    XCTAssertFalse(text.contains(banned), "\(file.lastPathComponent) uses \(banned)")
                }
            }
        }
    }
}
