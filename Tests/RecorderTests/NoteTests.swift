@testable import Agents
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
import XCTest

final class NoteTests: XCTestCase {
    private let fm = FileManager.default
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: root) }

    func testSaved() throws {
        var t = Timeline()
        XCTAssertNil(t.notes)
        let n = Note("Logo here", tag: .logo, start: 2, end: 4, x: 0.1, y: 0.2, width: 0.25, height: 0.1)
        t.addNote(n)
        t.addNote(Note("Until the end", start: 9, x: 0.5, y: 0.5))
        let movie = root.appendingPathComponent("a.mov")
        try Data().write(to: movie)
        try Edit(timeline: t).save(for: movie)
        let back = try XCTUnwrap(Edit.load(for: movie).timeline)
        XCTAssertEqual(back, t)
        XCTAssertEqual(back.notes?.first, n)
        XCTAssertNil(back.notes?.last?.end)
        // An older file has no notes at all.
        let plain = try JSONEncoder().encode(Timeline())
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("notes"))
        XCTAssertNil(try JSONDecoder().decode(Timeline.self, from: plain).notes)
        t.removeNote(n.id)
        t.removeNote(t.notes![0].id)
        XCTAssertNil(t.notes)
    }

    func testPlaced() {
        var t = Timeline()
        _ = t.addCut(2, 4, why: "Cut", in: 10)
        t.addNote(Note("late", start: 6, end: 8, x: 0, y: 0))
        t.addNote(Note("gone", start: 2.5, end: 3.5, x: 0, y: 0))
        t.addNote(Note("across", start: 1, end: 5, x: 0, y: 0))
        t.addNote(Note("open", start: 9, x: 0, y: 0))
        let placed = t.placedNotes(in: 10)
        XCTAssertEqual(placed.map(\.note.text), ["across", "late", "open"], "Whole notes cut away are left out, the rest by start")
        XCTAssertEqual(placed.map(\.start), [1, 4, 7])
        XCTAssertEqual(placed.map(\.end), [3, 6, 8], "Until the take ends is the end of the edited video")
        XCTAssertEqual(Timeline().placedNotes(in: 10).count, 0)
    }

    private func source(_ name: String) throws -> RawPackage.Source {
        let url = root.appendingPathComponent("src-" + name)
        try Data("x".utf8).write(to: url)
        return .init(file: name, url: url, length: 10, width: 1920, height: 1080)
    }

    private func package(notes: [(note: Note, start: Double, end: Double)]) throws -> RawPackage {
        RawPackage(
            name: "REC_1", title: "Me", fps: 30, size: CGSize(width: 1920, height: 1080), videos: [try source("a.mov")], audios: [], screens: [],
            parts: [.init(video: "a.mov", audio: nil, screen: nil, start: 0, end: 2, at: 0, heard: []), .init(video: "a.mov", audio: nil, screen: nil, start: 4, end: 8, at: 2, heard: [])],
            edit: Timeline(), transcript: nil, notes: notes)
    }

    func testPackage() throws {
        let plain = try package(notes: []).write(in: root.appendingPathComponent("none"))
        let none = try fm.contentsOfDirectory(atPath: plain.path)
        XCTAssertFalse(none.contains("notes.json") || none.contains("shot-list.md"), "No notes, no files")
        XCTAssertFalse(try String(contentsOf: plain.appendingPathComponent("edit.fcpxml"), encoding: .utf8).contains("<marker"))

        let notes = [(note: Note("Show <logo> | now", tag: .logo, start: 1, end: 1.5, x: 0.1, y: 0.2, width: 0.3, height: 0.1), start: 1.0, end: 1.5),
                     (note: Note("Photo of the beach", tag: .photo, start: 5, x: 0.5, y: 0.5), start: 3.0, end: 6.0)]
        let dir = try package(notes: notes).write(in: root.appendingPathComponent("some"))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: dir.path).contains("notes.json"))
        let list = try JSONDecoder().decode(RawPackage.NoteList.self, from: Data(contentsOf: dir.appendingPathComponent("notes.json")))
        XCTAssertEqual(list.schema, "freethecam.notes/1")
        XCTAssertEqual(list.notes.map(\.text), ["Show <logo> | now", "Photo of the beach"])
        XCTAssertEqual(list.notes.map(\.tag), ["logo", "photo"])
        XCTAssertEqual(list.notes[0].start, 1)
        XCTAssertEqual(list.notes[1].end, 6)
        XCTAssertEqual(list.notes[0].w, 0.3)
        let shots = try String(contentsOf: dir.appendingPathComponent("shot-list.md"), encoding: .utf8)
        XCTAssertTrue(shots.contains("| 1 | 0:01.0 | 0:01.5 | Logo | You decide |  | Show <logo> / now |"), shots)
        XCTAssertTrue(shots.contains("| 2 | 0:03.0 | 0:06.0 | Photo | You decide |  | Photo of the beach |"), shots)
        // Markers are in the clip each note starts in, in that file's own time.
        let doc = try XMLDocument(xmlString: String(contentsOf: dir.appendingPathComponent("edit.fcpxml"), encoding: .utf8))
        XCTAssertEqual(try doc.nodes(forXPath: "//spine/asset-clip[1]/marker/@start").map(\.stringValue), ["3000/3000s"])
        XCTAssertEqual(try doc.nodes(forXPath: "//spine/asset-clip[2]/marker/@start").map(\.stringValue), ["15000/3000s"])
        XCTAssertEqual(try doc.nodes(forXPath: "//marker/@value").map(\.stringValue), ["Logo: Show <logo> | now", "Photo: Photo of the beach"])
        XCTAssertNoThrow(try JSONDecoder().decode(RawPackage.CutList.self, from: Data(contentsOf: dir.appendingPathComponent("cuts.json"))))
    }

    func testBesidesAnExport() throws {
        let video = root.appendingPathComponent("My take.mp4")
        try Data("v".utf8).write(to: video)
        try RawPackage.writeNotes([], take: "REC_1", title: "Me", besides: video)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["My take.mp4"], "No notes, no files")
        let notes = [(note: Note("Logo", tag: .logo, start: 1, x: 0, y: 0), start: 1.0, end: 2.0)]
        try RawPackage.writeNotes(notes, take: "REC_1", title: "Me", besides: video)
        let list = try JSONDecoder().decode(RawPackage.NoteList.self, from: Data(contentsOf: root.appendingPathComponent("My take.notes.json")))
        XCTAssertEqual(list.notes.map(\.text), ["Logo"])
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("My take.shot-list.md"), encoding: .utf8).contains("| 1 | 0:01.0 | 0:02.0 | Logo | You decide |  | Logo |"))
        // Never over one that is there.
        try Data("mine".utf8).write(to: root.appendingPathComponent("My take.notes.json"))
        XCTAssertThrowsError(try RawPackage.writeNotes(notes, take: "REC_1", title: "Me", besides: video))
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("My take.notes.json"), encoding: .utf8), "mine")
        // The agent's message mentions them only when there are any.
        let raw = root.appendingPathComponent("REC_1_raw_v1")
        try fm.createDirectory(at: raw, withIntermediateDirectories: true)
        XCTAssertFalse(Handoff.prompt(title: "Me", movie: video, raw: raw).contains("notes.json"))
        try Data("{}".utf8).write(to: raw.appendingPathComponent("notes.json"))
        XCTAssertTrue(Handoff.prompt(title: "Me", movie: video, raw: raw).contains("notes.json"))
    }

    // MARK: Agents

    private var movie = URL(fileURLWithPath: "/")
    private var folder = URL(fileURLWithPath: "/")

    private func takeAndServer(mayCut: Bool) throws -> AgentServer {
        let takes = root.appendingPathComponent("takes"), project = takes.appendingPathComponent("Trip.ftc")
        try fm.createDirectory(at: takes, withIntermediateDirectories: true)
        try Package.create(project)
        movie = project.appendingPathComponent("media/REC_\(UUID().uuidString).mov")
        try Data().write(to: movie)
        try Edit().save(for: movie)
        folder = root.appendingPathComponent("in")
        return AgentServer(library: { AgentLibrary(root: takes) }, folder: folder, mayCut: { mayCut }, patience: 0)
    }

    private func call(_ s: AgentServer, _ tool: String, _ given: [String: Any]) async throws -> (text: String, wrong: Bool) {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": given]]), as: UTF8.self)
        let answer = await s.answer(line)
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(answer).utf8)) as? [String: Any])
        let result = try XCTUnwrap(all["result"] as? [String: Any])
        return (try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String), result["isError"] as? Bool ?? false)
    }

    func testTools() async throws {
        let off = try takeAndServer(mayCut: false), id = AgentLibrary.id(movie), takes = root.appendingPathComponent("takes")
        let refused = try await call(off, "add_note", ["take": id, "text": "Hi", "start": 1])
        XCTAssertTrue(refused.wrong && refused.text.contains("Let agents edit directly"), refused.text)
        XCTAssertEqual(AgentNote.waiting(in: folder).count, 0, "Refused: nothing is left for the app")
        let empty = try await call(off, "get_notes", ["take": id])
        XCTAssertFalse(empty.wrong)
        XCTAssertFalse(empty.text.contains("\"text\""), empty.text)

        let on = AgentServer(library: { AgentLibrary(root: takes) }, folder: folder, mayCut: { true }, patience: 0)
        for bad: [String: Any] in [["text": "", "start": 1], ["text": "Hi"], ["text": "Hi", "start": -1], ["text": "Hi", "start": 2, "end": 1], ["text": "Hi", "start": 1, "tag": "x"], ["text": "Hi", "start": 1, "x": 2]] {
            let r = try await call(on, "add_note", ["take": id].merging(bad) { $1 })
            XCTAssertTrue(r.wrong, "\(bad)")
        }
        XCTAssertEqual(AgentNote.waiting(in: folder).count, 0)
        let ok = try await call(on, "add_note", ["take": id, "text": "  Photo of the beach ", "start": 3, "end": 5, "tag": "photo", "x": 0.6, "y": 0.1, "w": 0.3, "h": 0.2])
        XCTAssertFalse(ok.wrong, ok.text)
        let waiting = AgentNote.waiting(in: folder)
        XCTAssertEqual(waiting.count, 1)
        let note = try XCTUnwrap(waiting.first?.note)
        XCTAssertTrue(note.apply)
        XCTAssertTrue(note.step(cut: true).hasSuffix("Add Note"))

        // The app takes it in. Without the setting, it changes nothing.
        var t = Timeline()
        XCTAssertEqual(note.put(in: &t, length: 10, cut: false), 0)
        XCTAssertNil(t.notes)
        XCTAssertEqual(note.put(in: &t, length: 10, cut: true), 1)
        XCTAssertEqual(note.put(in: &t, length: 10, cut: true), 0, "The same note twice is one")
        XCTAssertEqual(t.notes?.map(\.text), ["Photo of the beach"])
        XCTAssertEqual(t.notes?.first?.tag, .photo)
        let late = AgentNote(take: id, from: "x", apply: true, notes: [Note("past the end", start: 99, x: 0, y: 0), Note("edge", start: 1, x: 0.95, y: 0.99, width: 0.3, height: 0.3)])
        XCTAssertEqual(late.put(in: &t, length: 10, cut: true), 1)
        XCTAssertEqual(try XCTUnwrap(t.notes?.last).x, 0.7, accuracy: 0.0001, "Kept inside the frame")

        var edit = try Edit.load(for: movie)
        edit.timeline = t
        try edit.save(for: movie)
        let read = try await call(on, "get_notes", ["take": id])
        XCTAssertFalse(read.wrong)
        XCTAssertTrue(read.text.contains("Photo of the beach") && read.text.contains("\"tag\" : \"photo\""), read.text)
        let wrong = try await call(on, "get_notes", ["take": "nope"])
        XCTAssertTrue(wrong.wrong)
    }

    /// What version 1.28 reads a note as: a tag it doesn't know would fail the whole edit.
    private struct OldNote: Codable {
        enum Tag: String, Codable { case photo, logo, headline, text, broll }
        var id: UUID, text: String, tag: Tag?, start: Double, end: Double?, x: Double, y: Double, width: Double, height: Double
    }

    func testNewTagsAndOldVersions() throws {
        for tag in Note.Tag.allCases {
            let n = Note("Words", tag: tag, start: 1, end: 2, x: 0.1, y: 0.2)
            let json = try JSONEncoder().encode(n)
            XCTAssertEqual(try JSONDecoder().decode(Note.self, from: json), n, tag.rawValue)
            // The older version opens it, with the older tags only.
            let old = try JSONDecoder().decode(OldNote.self, from: json)
            XCTAssertEqual(old.tag?.rawValue, tag.isOld ? tag.rawValue : nil, tag.rawValue)
            XCTAssertEqual(old.text, "Words")
        }
        XCTAssertEqual(Note.Tag.allCases.count, 10)
        XCTAssertEqual(Set(Note.Tag.allCases.filter { !$0.isOld }.map(\.rawValue)), ["screenshot", "graphic", "sound", "zoom", "transition"])
        // A whole edit with a new tag still opens in the older version.
        var t = Timeline()
        t.addNote(Note("a", tag: .screenshot, start: 0, x: 0, y: 0))
        t.addNote(Note("b", tag: .photo, start: 1, x: 0, y: 0))
        let data = try JSONEncoder().encode(t)
        XCTAssertEqual(try JSONDecoder().decode(Timeline.self, from: data), t)
        // A tag this version doesn't know keeps its id: the person may have added it, or deleted it. The note stays.
        let n = Note("Keep me", tag: .logo, start: 1, x: 0, y: 0)
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(n)) as? [String: Any])
        obj["tag"] = "hologram"
        let unknown = try JSONDecoder().decode(Note.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(unknown.text, "Keep me")
        XCTAssertEqual(unknown.tag?.rawValue, "hologram")
        obj["tag"] = nil
        obj["newTag"] = "teleport"
        XCTAssertEqual(try JSONDecoder().decode(Note.self, from: JSONSerialization.data(withJSONObject: obj)).tag?.rawValue, "teleport")
        // A file with no tag at all, as written by 1.26.
        obj["newTag"] = nil
        XCTAssertNil(try JSONDecoder().decode(Note.self, from: JSONSerialization.data(withJSONObject: obj)).tag)
        // Distinct on screen, and each says something.
        XCTAssertEqual(Set(Note.Tag.allCases.map(\.rawValue)).count, 10)
    }
}
