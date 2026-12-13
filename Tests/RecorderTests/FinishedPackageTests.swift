import XCTest
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render

final class FinishedPackageTests: XCTestCase {
    private let fm = FileManager.default

    /// Ten seconds with 2.8 to 4.0 cut away. No camera.
    private func sample(words: Bool = true, notes: Bool = true) -> FinishedPackage {
        var t = Timeline()
        _ = t.addCut(2.8, 4.0, why: "Cut", in: 10)
        if notes {
            t.addNote(Note("Logo here", tag: .logo, start: 1, end: 2, x: 0.1, y: 0.1))
            t.addNote(Note("Gone with the cut", tag: .graphic, start: 3, end: 3.5, x: 0.5, y: 0.5))
            t.addNote(Note("Over the cut | and more", tag: .broll, start: 2, end: 5, x: 0.4, y: 0.7, width: 0.5, height: 0.2))
            t.addNote(Note("Chart", tag: .graphic, start: 6, end: 8, x: 0.8, y: 0.8))
        }
        let w = [("Hello", 0.0, 0.4), ("there.", 0.5, 0.9), ("um", 3.0, 3.4), ("Next", 5.0, 5.4), ("bit", 5.5, 5.9)].map { Word(text: $0.0, start: $0.1, end: $0.2) }
        return FinishedPackage(
            name: "REC_1", title: "My video", timeline: t, pieces: t.pieces(in: 10), words: words ? w : nil, notes: t.placedNotes(in: 10))
    }

    private func temp() throws -> URL {
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testWordsAreInFinishedTime() {
        let said = sample().spoken
        XCTAssertEqual(said.map(\.text), ["Hello", "there.", "Next", "bit"], "The cut word is not there, and no brackets")
        XCTAssertEqual(said.map(\.start), [0, 0.5, 3.8, 4.3])
        XCTAssertEqual(said.map(\.end), [0.4, 0.9, 4.2, 4.7])
        XCTAssertEqual(FinishedPackage.readable(said), "00:00  Hello there.\n\n00:03  Next bit\n")
        XCTAssertTrue(sample(words: false).spoken.isEmpty)
    }

    func testNotesAreInFinishedTime() {
        let notes = sample().notes
        XCTAssertEqual(notes.map(\.note.text), ["Logo here", "Over the cut | and more", "Chart"], "The note inside the cut is left out")
        XCTAssertEqual(notes.map(\.start), [1, 2, 4.8])
        XCTAssertEqual(notes.map(\.end), [2, 3.8, 6.8])
        let text = FinishedPackage.notesText(title: "My video", notes)
        XCTAssertTrue(text.contains("| 1 | 0:01.0 | 0:02.0 | Logo | You decide |  |  | Logo here | top left"), text)
        XCTAssertTrue(text.contains("Over the cut / and more"), text)
        XCTAssertTrue(text.contains("bottom right"), text)
    }

    func testFolderContents() throws {
        let place = try temp()
        defer { try? fm.removeItem(at: place) }
        func make(_ package: FinishedPackage) throws -> URL {
            let work = try FinishedPackage.makeWork(in: place)
            try Data("video".utf8).write(to: work.appendingPathComponent("REC_1_edit_v1.mp4"))
            return try package.finish(work, in: place)
        }
        let one = try make(sample()), two = try make(sample(words: false, notes: false))
        XCTAssertEqual(one.lastPathComponent, "REC_1_for-claude_v1")
        XCTAssertEqual(two.lastPathComponent, "REC_1_for-claude_v2", "A new version, the first one stays")
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: one.path)), ["REC_1_edit_v1.mp4", "notes.md", "notes.json", "transcript.txt", "transcript.json"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: two.path), ["REC_1_edit_v1.mp4"], "No notes and no transcript, no files")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: place.path).filter { $0.hasPrefix(".") }, [], "No half folder")
        let list = try JSONDecoder().decode(RawPackage.NoteList.self, from: Data(contentsOf: one.appendingPathComponent("notes.json")))
        XCTAssertEqual(list.notes.map(\.start), [1, 2, 4.8])
        XCTAssertEqual(list.notes.first?.tag, "logo")
        let words = try JSONDecoder().decode(FinishedPackage.WordList.self, from: Data(contentsOf: one.appendingPathComponent("transcript.json")))
        XCTAssertEqual(words.words.map(\.text), ["Hello", "there.", "Next", "bit"])
        let readable = try String(contentsOf: one.appendingPathComponent("transcript.txt"), encoding: .utf8)
        XCTAssertFalse(readable.contains("[") || readable.contains("um"))
    }

    func testFailureLeavesNothing() throws {
        let place = try temp()
        defer { try? fm.removeItem(at: place) }
        // Cancelled or failed: the hidden folder goes, and nothing else was made.
        let work = try FinishedPackage.makeWork(in: place)
        try Data("half".utf8).write(to: work.appendingPathComponent("REC_1_edit_v1.mp4"))
        FinishedPackage.discard(work)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: place.path), [])
        // Writing the files fails: the folder is thrown away too.
        let broken = try FinishedPackage.makeWork(in: place)
        try fm.removeItem(at: broken)
        XCTAssertThrowsError(try sample().finish(broken, in: place))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: place.path), [])
        // Something that is not a work folder is never removed.
        let mine = place.appendingPathComponent("REC_1_for-claude_v1")
        try fm.createDirectory(at: mine, withIntermediateDirectories: true)
        FinishedPackage.discard(mine)
        XCTAssertTrue(fm.fileExists(atPath: mine.path))
    }

    func testReuseAndPrompt() throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let place = root.appendingPathComponent("exports"), document = root.appendingPathComponent("REC_1.json")
        try Data().write(to: document)
        func make(_ n: Int, age: Double, notes: Bool = true, words: Bool = true) throws -> URL {
            let folder = place.appendingPathComponent("REC_1_for-claude_v\(n)")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for f in ["REC_1_edit_v\(n).mp4"] + (notes ? ["notes.md", "notes.json"] : []) + (words ? ["transcript.txt", "transcript.json"] : []) {
                try Data().write(to: folder.appendingPathComponent(f))
            }
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: folder.appendingPathComponent("REC_1_edit_v\(n).mp4").path)
            return folder
        }
        func latest(notes: Bool = true, words: Bool = true) -> String? { Handoff.latestFinished("REC_1", in: place, after: document, notes: notes ? "" : nil, transcript: words)?.lastPathComponent }
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -50)], ofItemAtPath: document.path)
        XCTAssertNil(latest())
        _ = try make(1, age: 100)
        XCTAssertNil(latest(), "The take changed after it was made")
        let two = try make(2, age: 10)
        XCTAssertEqual(latest(), "REC_1_for-claude_v2", "Unchanged since: reused")
        XCTAssertNil(Handoff.latestFinished("REC_1", in: place, after: document, notes: "", transcript: true, said: "new words"), "The words changed")
        try fm.removeItem(at: two.appendingPathComponent("transcript.txt"))
        XCTAssertNil(latest(), "A transcript exists now, and it is not in the folder")
        XCTAssertNotNil(latest(words: false))
        XCTAssertNil(latest(notes: false, words: false), "The notes were taken out")
        XCTAssertNil(Handoff.latestFinished("REC_1", in: place, after: document, notes: "new", transcript: false), "The notes changed")
        XCTAssertNotNil(Handoff.video(in: two))

        let full = try make(3, age: 5)
        let all = Handoff.finishedPrompt(title: "My video", folder: full)
        // What follows is about overlays, tested in OverlaysTests.
        let text = all.components(separatedBy: "\n\nBefore you start").first ?? all
        XCTAssertTrue(all.contains("REC_1_overlays_vN"))
        XCTAssertEqual(text.replacingOccurrences(of: "/private/var", with: "/var"), """
            This is my finished video: My video

            - The video: \(full.path)/REC_1_edit_v3.mp4
            - My notes for what to add, with times in this video: \(full.path)/notes.md (same as data: \(full.path)/notes.json)
            - What's said, with times: \(full.path)/transcript.txt (each word: \(full.path)/transcript.json)

            The cuts and color are done. Keep them as they are, and don't change the timing. Add what my notes ask for. Save your version as a new file, and don't change these.
            """)
        for banned in ["cuts.json", "edit.fcpxml", "[", "raw"] { XCTAssertFalse(text.contains(banned), banned) }
        let bare = try make(4, age: 5, notes: false, words: false)
        let plain = Handoff.finishedPrompt(title: "My video", folder: bare).components(separatedBy: "\n\nBefore you start").first ?? ""
        XCTAssertFalse(plain.contains("notes") || plain.contains("said"))
        XCTAssertTrue(plain.contains("Ask me what to add. Save your version"))
        XCTAssertFalse(plain.contains("Add what my notes ask for."))
        let noNotes = try make(5, age: 5, notes: false)
        XCTAssertTrue(Handoff.finishedPrompt(title: "My video", folder: noNotes).contains("- What's said, with times:"))
    }

    func testNamesCarryTheTitle() throws {
        XCTAssertEqual(ExportName.safe("My Title", take: "REC_1"), "My Title")
        XCTAssertEqual(ExportName.safe("  .a/b:c\n\td  ", take: "REC_1"), "a b c d")
        XCTAssertEqual(ExportName.safe("Caf\u{E9} \u{1F600} talk", take: "REC_1"), "Caf\u{E9} \u{1F600} talk")
        XCTAssertEqual(ExportName.safe(String(repeating: "x", count: 100), take: "REC_1")?.count, 60)
        XCTAssertNil(ExportName.safe("rec_1", take: "REC_1"))
        XCTAssertNil(ExportName.safe("  ../ ", take: "REC_1"))
        XCTAssertNil(ExportName.safe(nil, take: "REC_1"))
        let place = try temp()
        defer { try? fm.removeItem(at: place) }
        for name in ["REC_1_raw_v1", "REC_1_raw_v2 - A", "REC_12_raw_v9", "REC_1_raw_v3.txt"] { try fm.createDirectory(at: place.appendingPathComponent(name), withIntermediateDirectories: true) }
        XCTAssertEqual(ExportName.next("REC_1_raw_v", in: place), 4, "Counts across titles, and REC_12 is not REC_1")
        XCTAssertEqual(RawPackage.folder("REC_1", title: "New", in: place).lastPathComponent, "REC_1_raw_v4 - New")
        XCTAssertEqual(RawPackage.folder("REC_1", title: nil, in: place).lastPathComponent, "REC_1_raw_v4")
        XCTAssertEqual(FinishedPackage.folder("REC_1", title: "New", in: place).lastPathComponent, "REC_1_for-claude_v1 - New")
        // Old and new names are both found.
        let document = place.appendingPathComponent("doc.json")
        try Data().write(to: document)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: document.path)
        for n in ["REC_1_raw_v2 - A", "REC_12_raw_v9"] { try Data().write(to: place.appendingPathComponent(n + "/cuts.json")) }
        XCTAssertEqual(Handoff.latest("REC_1", in: place, after: document, transcript: false)?.lastPathComponent, "REC_1_raw_v2 - A")
        XCTAssertEqual(Handoff.latest("REC_12", in: place, after: document, transcript: false)?.lastPathComponent, "REC_12_raw_v9")
        // The video.
        let package = Package.url("Course", in: place)
        try Package.create(package)
        let movie = package.appendingPathComponent("media/REC_1.mov")
        XCTAssertEqual(ExportKind.mp4.target(for: movie).lastPathComponent, "REC_1_edit_v1.mp4")
        try Edit(title: "Intro: part/1").save(for: movie)
        let first = ExportKind.mp4.target(for: movie)
        XCTAssertEqual(first.lastPathComponent, "REC_1_edit_v1 - Intro part 1.mp4")
        try Data().write(to: first)
        XCTAssertEqual(ExportKind.hevc.target(for: movie).lastPathComponent, "REC_1_edit_v2 - Intro part 1.mov")
        try Edit(title: "REC").save(for: movie)  // the name already begins with it
        XCTAssertEqual(ExportKind.mp4.target(for: movie).lastPathComponent, "REC_1_edit_v2.mp4")
    }

    func testGeneralNotesAlone() throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let work = try FinishedPackage.makeWork(in: root)
        try Data().write(to: work.appendingPathComponent("REC_1_edit_v1.mp4"))
        let package = FinishedPackage(name: "REC_1", title: "Me", timeline: Timeline(), pieces: [], words: nil, notes: [], general: "Keep it calm.")
        let folder = try package.finish(work, in: root)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("notes.md"), encoding: .utf8), package.notesFile)
        XCTAssertTrue(try String(contentsOf: folder.appendingPathComponent("notes.json"), encoding: .utf8).contains("Keep it calm."))
        XCTAssertFalse(package.notesFile!.contains("Where each note goes"))
        let prompt = Handoff.finishedPrompt(title: "Me", folder: folder)
        XCTAssertTrue(prompt.contains("Read the notes for the whole video first.") && prompt.contains("Add what my notes ask for."))
    }
}
