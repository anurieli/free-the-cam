@testable import Agents
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
import XCTest

/// Notes for the whole video, the template, and the person's tags. Never touches the person's own settings.
@MainActor
final class GeneralNotesTests: XCTestCase {
    private let fm = FileManager.default
    private var root = URL(fileURLWithPath: "/")
    private var suites: [String] = []

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(at: root)
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
    }

    private func defaults() -> UserDefaults {
        let name = "test-general-" + UUID().uuidString
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    // MARK: Saved

    func testSavedAndOldFiles() throws {
        var t = Timeline()
        let plain = String(decoding: try JSONEncoder().encode(t), as: UTF8.self)
        XCTAssertFalse(plain.contains("generalNotes"), "Left out when nil")
        t.generalNotes = "Cut the ums.\nWarm music."
        let back = try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back.generalNotes, "Cut the ums.\nWarm music.")
        // Own and empty is not the same as none.
        t.generalNotes = ""
        XCTAssertEqual(try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(t)).generalNotes, "")
        // A file from before has no key, and loads.
        XCTAssertNil(try JSONDecoder().decode(Timeline.self, from: Data(plain.utf8)).generalNotes)
        // Through the edit file.
        let movie = root.appendingPathComponent("a.mov")
        try Data().write(to: movie)
        t.generalNotes = "Hello"
        try Edit(timeline: t).save(for: movie)
        XCTAssertEqual(try Edit.load(for: movie).timeline?.generalNotes, "Hello")
        // An older version ignores a key it doesn't know.
        struct Old: Codable { var cuts: [Timeline.Cut] }
        XCTAssertNoThrow(try JSONDecoder().decode(Old.self, from: JSONEncoder().encode(t)))
    }

    // MARK: Template

    func testTemplateAndOwnCopy() {
        var kit = NoteKit.standard
        XCTAssertEqual(kit.generalText(nil), NoteKit.starter, "A take with none shows the template")
        XCTAssertTrue(NoteKit.starter.contains("Style") && NoteKit.starter.contains("Captions") && NoteKit.starter.contains("Music") && NoteKit.starter.contains("B-roll") && NoteKit.starter.contains("Always") && NoteKit.starter.contains("Never"))
        kit.template = "Always burn captions."
        XCTAssertEqual(kit.generalText(nil), "Always burn captions.")
        XCTAssertEqual(kit.generalText("My own"), "My own", "Its own copy is not the template's")
        XCTAssertEqual(kit.generalText(""), "", "Own and empty means none")
        // Changing the template never changes a take that has its own.
        let own = kit.generalText("My own")
        kit.template = "Something else"
        XCTAssertEqual(kit.generalText("My own"), own)
        XCTAssertEqual(kit.generalText(nil), "Something else")
    }

    func testUntouchedStarterIsNotExported() {
        var kit = NoteKit.standard
        XCTAssertTrue(kit.templateIsStarter)
        XCTAssertEqual(kit.exportedGeneral(nil), "", "Nothing for a take that shows the untouched starter")
        kit.template = NoteKit.starter
        XCTAssertEqual(kit.exportedGeneral(nil), "", "The same words are still the starter")
        kit.template = "Style: calm\n\n"
        XCTAssertEqual(kit.exportedGeneral(nil), "Style: calm", "A template the person edited is")
        XCTAssertEqual(kit.exportedGeneral(""), "")
        XCTAssertEqual(kit.exportedGeneral("  \n "), "", "Blank is none")
        XCTAssertEqual(NoteKit.standard.exportedGeneral("My own"), "My own", "Their own words are exported whatever the template is")
        var t = Timeline()
        XCTAssertEqual(NoteKit.standard.exportedGeneral(t), "")
        t.generalNotes = "x"
        XCTAssertEqual(NoteKit.standard.exportedGeneral(t), "x")
    }

    // MARK: Tags

    func testTagsRenameDeleteReset() throws {
        var kit = NoteKit.standard
        XCTAssertEqual(kit.tags.map(\.id), Note.Tag.allCases.map(\.rawValue), "The standard ones keep the ids notes already store")
        let note = Note("x", tag: .logo, start: 0, x: 0, y: 0)
        let saved = try JSONEncoder().encode(note)
        // Renaming changes what is shown, not what is stored.
        kit.tags[kit.tags.firstIndex { $0.id == "logo" }!].name = "Brand mark"
        XCTAssertEqual(kit.name("logo"), "Brand mark")
        XCTAssertEqual(try JSONDecoder().decode(Note.self, from: saved).tag?.rawValue, "logo")
        // Deleting a tag that is in use: the id stays, the last name shows, and it is hidden.
        kit.deleteTag("logo")
        XCTAssertFalse(kit.tags.contains { $0.id == "logo" })
        XCTAssertEqual(kit.name("logo"), "Brand mark")
        XCTAssertEqual(kit.used(by: ["logo"]).map(\.id), ["logo"])
        XCTAssertEqual(kit.retired.map(\.id), ["logo"], "Kept out of sight, in storage")
        XCTAssertEqual(kit.name("nobody"), "nobody", "An id nothing knows shows as it is")
        // A new one has a color and an icon, and an id nobody had.
        let a = kit.addTag(name: "Lower third"), b = kit.addTag(name: "Lower third")
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertFalse(a.color.isEmpty || a.symbol.isEmpty)
        XCTAssertNotEqual(a.color, b.color)
        XCTAssertEqual(kit.addTag(name: "Logo").id == "logo", false, "Not the id of a standard tag, deleted or not")
        // Order.
        kit.moveTag(from: kit.tags.count - 1, to: 0)
        XCTAssertEqual(kit.tags.first?.name, "Logo")
        // Reset: the standard tags with their own words, and the added ones are hidden.
        kit.tags[0].meaning = "changed"
        kit.resetTags()
        XCTAssertEqual(kit.tags, NoteKit.standardTags)
        XCTAssertEqual(kit.name("logo"), "Logo")
        XCTAssertEqual(kit.name(a.id), "Lower third", "A note with an added tag keeps its name")
        XCTAssertEqual(Set(kit.retired.map(\.id)).intersection(NoteKit.standardTags.map(\.id)), [])
        // A tag the person added is saved under the key that older versions skip.
        let custom = Note("c", tag: Note.Tag(a.id), start: 0, x: 0, y: 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(custom)) as? [String: Any])
        XCTAssertNil(json["tag"])
        XCTAssertEqual(json["newTag"] as? String, a.id)
        XCTAssertEqual(try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(custom)), custom)
    }

    func testStorageIsIsolated() {
        let mine = defaults()
        let store = NoteKitStore(defaults: mine)
        XCTAssertEqual(store.kit, .standard)
        store.add()
        store.setTemplate("Mine")
        store.move(store.kit.tags[2].id, by: -1)
        let again = NoteKitStore(defaults: mine)
        XCTAssertEqual(again.kit, store.kit)
        XCTAssertEqual(again.kit.templateText, "Mine")
        store.resetTags()
        XCTAssertEqual(NoteKit.load(mine).tags, NoteKit.standardTags)
        XCTAssertEqual(NoteKit.load(mine).retired.count, 1, "The tag that was added is hidden, not lost")
        let fresh = defaults(), other = NoteKitStore(defaults: fresh)
        other.setTemplate("x")
        XCTAssertNotNil(fresh.data(forKey: NoteKit.defaults))
        other.setTemplate(nil)
        XCTAssertNil(fresh.data(forKey: NoteKit.defaults), "Standard is saved as nothing")
        XCTAssertTrue(NoteKitStore.shared.defaults !== UserDefaults.standard, "Under test the app's own store is never the real one")
        XCTAssertNil(UserDefaults.standard.data(forKey: NoteKit.defaults))
    }

    // MARK: Exports

    private func notes() -> [(note: Note, start: Double, end: Double)] {
        [(note: Note("Show the logo", tag: .logo, start: 1, end: 2, x: 0, y: 0), start: 1.0, end: 2.0), (note: Note("Plain", start: 4, x: 0, y: 0), start: 4.0, end: 6.0)]
    }

    private func read(_ name: String) throws -> RawPackage.NoteList {
        try JSONDecoder().decode(RawPackage.NoteList.self, from: Data(contentsOf: root.appendingPathComponent(name)))
    }

    func testExports() throws {
        var kit = NoteKit.standard
        kit.tags[kit.tags.firstIndex { $0.id == "logo" }!].name = "Brand mark"
        kit.tags[kit.tags.firstIndex { $0.id == "logo" }!].meaning = "Put our brand mark here."
        func video(_ n: String) throws -> URL {
            let v = root.appendingPathComponent(n + ".mp4")
            try Data("v".utf8).write(to: v)
            return v
        }
        // General only: the files are there, with no timed notes.
        try RawPackage.writeNotes([], take: "REC_1", title: "Me", besides: video("g"), general: "Keep it calm.", kit: kit)
        var list = try read("g.notes.json")
        XCTAssertEqual(list.general, "Keep it calm.")
        XCTAssertEqual(list.notes.count, 0)
        XCTAssertEqual(list.tags.count, 0)
        var shots = try String(contentsOf: root.appendingPathComponent("g.shot-list.md"), encoding: .utf8)
        XCTAssertTrue(shots.hasPrefix("# Shot list: Me\n\n## Notes for the whole video\n\nKeep it calm.\n"), shots)
        XCTAssertFalse(shots.contains("| From |") || shots.contains("What the tags mean"), shots)
        // Timed only: no general heading, and the tags used.
        try RawPackage.writeNotes(notes(), take: "REC_1", title: "Me", besides: video("t"), kit: kit)
        list = try read("t.notes.json")
        XCTAssertEqual(list.general, "")
        XCTAssertEqual(list.tags, [.init(id: "logo", name: "Brand mark", meaning: "Put our brand mark here.")], "Only the tags the notes use")
        XCTAssertEqual(list.notes.map(\.tag), ["logo", nil])
        shots = try String(contentsOf: root.appendingPathComponent("t.shot-list.md"), encoding: .utf8)
        XCTAssertFalse(shots.contains("Notes for the whole video"), shots)
        XCTAssertTrue(shots.contains("- Brand mark: Put our brand mark here.") && shots.contains("| 1 | 0:01.0 |"), shots)
        // Both, in order: general, then the tags, then the notes as before.
        try RawPackage.writeNotes(notes(), take: "REC_1", title: "Me", besides: video("b"), general: "Keep it calm.", kit: kit)
        shots = try String(contentsOf: root.appendingPathComponent("b.shot-list.md"), encoding: .utf8)
        let at = ["Notes for the whole video", "Keep it calm.", "What the tags mean", "Put our brand mark here.", "| # | From | To | Tag | Placement | Link | Note |", "| 2 | 0:04.0 |"].map { shots.range(of: $0)?.lowerBound }
        XCTAssertFalse(at.contains { $0 == nil }, shots)
        XCTAssertEqual(at.compactMap { $0 }, at.compactMap { $0 }.sorted())
        // A tag deleted while a note has it: the last known name and meaning stay in the export.
        var gone = kit
        gone.deleteTag("logo")
        try RawPackage.writeNotes(notes(), take: "REC_1", title: "Me", besides: video("d"), kit: gone)
        XCTAssertEqual(try read("d.notes.json").tags.map(\.name), ["Brand mark"])
        // Nothing at all, nothing written.
        try RawPackage.writeNotes([], take: "REC_1", title: "Me", besides: video("n"), general: "", kit: kit)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("n.notes.json").path))
        // The old call, with no new words, still works the way it did.
        try RawPackage.writeNotes(notes(), take: "REC_1", title: "Me", besides: video("o"))
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("o.shot-list.md"), encoding: .utf8).contains(" | Logo | You decide |  | Show the logo |"))
    }

    func testRawPackage() throws {
        let src = root.appendingPathComponent("a.mov")
        try Data("x".utf8).write(to: src)
        func package(_ general: String, _ notes: [(note: Note, start: Double, end: Double)]) -> RawPackage {
            RawPackage(name: "REC_1", title: "Me", fps: 30, size: CGSize(width: 1920, height: 1080), videos: [.init(file: "a.mov", url: src, length: 10, width: 1920, height: 1080)], audios: [], screens: [],
                       parts: [.init(video: "a.mov", audio: nil, screen: nil, start: 0, end: 5, at: 0, heard: [])], edit: Timeline(), transcript: nil, notes: notes, general: general)
        }
        let only = try package("Be brief.", []).write(in: root.appendingPathComponent("a"))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: only.path).contains("notes.json"), "General notes alone write the files")
        XCTAssertTrue(try String(contentsOf: only.appendingPathComponent("README.txt"), encoding: .utf8).contains("whole video"))
        let none = try package("", []).write(in: root.appendingPathComponent("b"))
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: none.path).contains("notes.json"))
    }

    // MARK: Agents

    func testAgentsReadThem() async throws {
        let takes = root.appendingPathComponent("takes"), project = takes.appendingPathComponent("Trip.ftc")
        try fm.createDirectory(at: takes, withIntermediateDirectories: true)
        try Package.create(project)
        let movie = project.appendingPathComponent("media/REC_1.mov")
        try Data().write(to: movie)
        var t = Timeline()
        t.addNote(Note("Show the logo", tag: .logo, start: 1, x: 0, y: 0))
        try Edit(timeline: t).save(for: movie)
        var kit = NoteKit.standard
        kit.tags[kit.tags.firstIndex { $0.id == "logo" }!].name = "Brand mark"
        kit.template = "From the template."
        let server = AgentServer(library: { AgentLibrary(root: takes) }, folder: root.appendingPathComponent("in"), mayCut: { true }, patience: 0, kit: { kit })
        func call(_ line: [String: Any]) async throws -> [String: Any] {
            let answer = await server.answer(String(decoding: try JSONSerialization.data(withJSONObject: line), as: UTF8.self))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(answer).utf8)) as? [String: Any])
        }
        let id = AgentLibrary.id(movie)
        func text(_ all: [String: Any]) throws -> String { try XCTUnwrap(((all["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) }
        var got = try text(try await call(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "get_notes", "arguments": ["take": id]]]))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any])
        XCTAssertEqual(json["general"] as? String, "From the template.", "A take with none shows the template")
        XCTAssertEqual((json["tags"] as? [[String: Any]])?.first?["name"] as? String, "Brand mark")
        t.generalNotes = ""
        try Edit(timeline: t).save(for: movie)
        got = try text(try await call(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "get_notes", "arguments": ["take": id]]]))
        json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any])
        XCTAssertEqual(json["general"] as? String, "", "Own and empty is none")
        // The tags it may write are the person's.
        kit.deleteTag("zoom")
        _ = kit.addTag(name: "Lower third")
        let listed = try await call(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        let list = try XCTUnwrap((listed["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let add = try XCTUnwrap(list.first { $0["name"] as? String == "add_note" })
        let tag = try XCTUnwrap(((add["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["tag"] as? [String: Any])
        let ids = try XCTUnwrap(tag["enum"] as? [String])
        XCTAssertFalse(ids.contains("zoom"))
        XCTAssertTrue(ids.contains("lower-third"))
    }

    // MARK: The editor

    private func open(_ store: NoteKitStore) async throws -> EditorModel {
        let project = root.appendingPathComponent("Test.ftc")
        try Package.create(project)
        let movie = project.appendingPathComponent("media/REC_1.mov")
        try Data().write(to: movie)
        try Edit().save(for: movie)
        return EditorModel(await TakeLibrary.item(movie), kits: store)
    }

    func testTypingIsOneUndoStepAndNothingIsLost() async throws {
        let store = NoteKitStore(defaults: defaults())
        let edit = try await open(store)
        defer { edit.close() }
        edit.openGeneral()
        XCTAssertEqual(edit.general.text, NoteKit.starter, "A take with none shows the template")
        XCTAssertFalse(edit.general.own)
        XCTAssertNil(edit.timeline.generalNotes)
        // Typing letter by letter.
        var typed = NoteKit.starter
        for c in "Warm music" {
            typed.append(c)
            edit.typeGeneral(typed)
        }
        XCTAssertTrue(edit.general.own, "The first change makes it this take's own copy")
        XCTAssertEqual(store.kit.templateText, NoteKit.starter, "The template is never changed by it")
        let steps = edit.history.past.count
        edit.endGeneral()
        XCTAssertEqual(edit.timeline.generalNotes, typed)
        XCTAssertEqual(edit.history.past.count, steps + 1, "One step for the whole session, not one a letter")
        XCTAssertEqual(edit.undoName, "General Notes")
        XCTAssertEqual(edit.undo(), "General Notes")
        XCTAssertNil(edit.timeline.generalNotes, "Undone, it uses the template again")
        XCTAssertEqual(edit.general.text, NoteKit.starter)
        XCTAssertFalse(edit.general.own)
        edit.redo()
        XCTAssertEqual(edit.timeline.generalNotes, typed)
        // Closing the editor keeps what is typed, even before the autosave.
        edit.typeGeneral(typed + " and more")
        XCTAssertEqual(try Edit.load(for: edit.take.movie).timeline?.generalNotes, typed, "Not saved yet")
        edit.close()
        XCTAssertEqual(try Edit.load(for: edit.take.movie).timeline?.generalNotes, typed + " and more")
        // Another take opened from the file has it.
        let again = EditorModel(await TakeLibrary.item(edit.take.movie), kits: store)
        defer { again.close() }
        again.openGeneral()
        XCTAssertEqual(again.general.text, typed + " and more")
        XCTAssertTrue(again.general.own)
    }

    func testAutosaveAndStartOver() async throws {
        let store = NoteKitStore(defaults: defaults())
        let edit = try await open(store)
        defer { edit.close() }
        edit.openGeneral()
        edit.typeGeneral("Only mine")
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(try Edit.load(for: edit.take.movie).timeline?.generalNotes, "Only mine", "Typing saves by itself")
        edit.endGeneral()
        // The template changes, and a take with its own is not changed.
        store.setTemplate("New template")
        edit.syncGeneral()
        XCTAssertEqual(edit.general.text, "Only mine")
        // Start over is one undo step.
        edit.startOverGeneral()
        XCTAssertNil(edit.timeline.generalNotes)
        XCTAssertEqual(edit.general.text, "New template")
        XCTAssertFalse(edit.general.own)
        XCTAssertEqual(edit.undoName, "Start Over from Template")
        edit.undo()
        XCTAssertEqual(edit.timeline.generalNotes, "Only mine")
        XCTAssertEqual(edit.general.text, "Only mine")
        // Typed back to the template's own words is still none of its own.
        edit.startOverGeneral()
        edit.typeGeneral("x")
        edit.typeGeneral("New template")
        edit.endGeneral()
        XCTAssertNil(edit.timeline.generalNotes)
        // Own and empty is none, and stays so.
        edit.typeGeneral("")
        edit.endGeneral()
        XCTAssertEqual(edit.timeline.generalNotes, "")
        XCTAssertEqual(store.kit.exportedGeneral(edit.timeline), "")
    }
}
