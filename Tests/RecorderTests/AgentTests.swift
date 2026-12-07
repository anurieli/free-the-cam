@testable import Agents
@testable import Document
@testable import Editing
@testable import Recorder
@testable import Transcription
import XCTest

final class AgentTests: XCTestCase {
    private let fm = FileManager.default
    private var root = URL(fileURLWithPath: "/"), notes = URL(fileURLWithPath: "/"), movie = URL(fileURLWithPath: "/"), wav = URL(fileURLWithPath: "/")

    /// A take with a transcript, in a folder of its own. The movie is empty, so nothing plays.
    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        notes = root.appendingPathComponent("Notes.d/in")
        let project = root.appendingPathComponent("takes/Trip.ftc"), name = "REC_" + UUID().uuidString
        try fm.createDirectory(at: project.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Package.create(project)
        movie = project.appendingPathComponent("media/\(name).mov")
        wav = project.appendingPathComponent("media/\(name).WAV")
        try Data().write(to: movie)
        try Data("x".utf8).write(to: wav)
        let text = "Hello there friends. Is this thing on? We went to Spain."
        Transcript.save(text.split(separator: " ").enumerated().map { Word(text: String($1), start: Double($0), end: Double($0) + 0.8) }, for: wav)
    }

    override func tearDown() {
        try? fm.removeItem(at: Transcript.cache(for: wav))
        try? fm.removeItem(at: root)
    }

    private func server(mayCut: Bool = false) -> AgentServer {
        let takes = root.appendingPathComponent("takes")
        return AgentServer(library: { AgentLibrary(root: takes) }, folder: notes, mayCut: { mayCut }, patience: 0)
    }

    private func ask(_ s: AgentServer, _ method: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 7, "method": method, "params": params]), as: UTF8.self)
        let answer = await s.answer(line)
        let text = try XCTUnwrap(answer)
        XCTAssertFalse(text.contains("\n"), "One message is one line")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func call(_ s: AgentServer, _ tool: String, _ given: [String: Any] = [:]) async throws -> (text: String, wrong: Bool) {
        let all = try await ask(s, "tools/call", ["name": tool, "arguments": given])
        let result = try XCTUnwrap(all["result"] as? [String: Any])
        return (try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String), result["isError"] as? Bool ?? false)
    }

    private var id: String { AgentLibrary.id(movie) }
    private var item: TakeItem {
        TakeItem(name: movie.deletingPathExtension().lastPathComponent, movie: movie, wav: wav, project: "Trip", title: "Day one", date: Date(), length: 12, bytes: 1, width: 0, height: 0, marks: [], cuts: 0, stars: 0)
    }

    func testTalking() async throws {
        let s = server()
        let hello = try await ask(s, "initialize", ["protocolVersion": "2024-11-05", "clientInfo": ["name": "claude-code"]])
        XCTAssertEqual((hello["result"] as? [String: Any])?["protocolVersion"] as? String, "2024-11-05")
        XCTAssertEqual(hello["id"] as? Int, 7)
        let quiet = await s.answer(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        XCTAssertNil(quiet)
        let junk = await s.answer("hello")
        XCTAssertTrue(junk?.contains("-32700") == true)
        let odd = try await ask(s, "resources/list")
        XCTAssertEqual((odd["error"] as? [String: Any])?["code"] as? Int, -32601)
        let tools = try await ask(s, "tools/list")
        let names = ((tools["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        XCTAssertEqual(names, ["list_projects", "list_takes", "get_transcript", "suggest_cuts", "apply_cuts", "restore", "add_stars", "rename_take"])
    }

    func testReading() async throws {
        let s = server()
        let projects = try await call(s, "list_projects")
        XCTAssertTrue(projects.text.contains("Trip"))
        let takes = try await call(s, "list_takes", ["project": "Trip"])
        XCTAssertTrue(takes.text.contains(id))
        let none = try await call(s, "list_takes", ["project": "Other"])
        XCTAssertFalse(none.text.contains(id))
        let t = try await call(s, "get_transcript", ["take": id, "words": true])
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(t.text.utf8)) as? [String: Any])
        XCTAssertEqual((all["lines"] as? [[String: Any]])?.compactMap { $0["text"] as? String }, ["Hello there friends.", "Is this thing on?", "We went to Spain."])
        XCTAssertEqual((all["words"] as? [Any])?.count, 11)
        let some = try await call(s, "get_transcript", ["take": id, "from": 8])
        XCTAssertTrue(some.text.contains(#""line":2"#) && !some.text.contains("Hello"), some.text)
        let missing = try await call(s, "get_transcript", ["take": "../x"])
        XCTAssertTrue(missing.wrong)
        XCTAssertFalse(fm.fileExists(atPath: notes.path), "Reading leaves nothing behind")
    }

    func testBadCuts() async throws {
        let s = server()
        for cuts in [[], [["reason": "x"]], [["first_line": 9, "reason": "x"]], [["first_line": -1, "reason": "x"]], [["first_line": 1e300, "reason": "x"]], [["start": 3, "end": 2, "reason": "x"]], [["first_line": 0, "reason": "x"], ["start": 5, "reason": "x"]]] as [[[String: Any]]] {
            let r = try await call(s, "suggest_cuts", ["take": id, "cuts": cuts])
            XCTAssertTrue(r.wrong, "\(cuts)")
        }
        let r = try await call(s, "apply_cuts", ["take": id, "cuts": [["first_line": 1, "reason": "x"]]])
        XCTAssertTrue(r.wrong, "Cutting is off")
        XCTAssertEqual(AgentNote.waiting(in: notes).count, 0)
    }

    @MainActor
    func testSuggesting() async throws {
        let s = server(mayCut: true)
        _ = try await ask(s, "initialize", ["clientInfo": ["name": "claude-code"]])
        let before = try Data(contentsOf: wav)
        func suggest(_ more: [String: Any], _ tool: String = "suggest_cuts") async throws {
            let r = try await call(s, tool, ["take": id].merging(more) { $1 })
            XCTAssertFalse(r.wrong, r.text)
        }
        func pick(mayCut: Bool = false) -> [String] { AppModel.takeNotes(in: notes, for: [item], open: nil, mayCut: mayCut) }

        try await suggest(["cuts": [["first_line": 1, "reason": "About the filming"]]])
        XCTAssertNil(try Edit.load(for: movie).timeline, "Only the app changes a take")
        // Its project isn't there yet: the note waits.
        XCTAssertEqual(AppModel.takeNotes(in: notes, for: [], open: nil, mayCut: false), [])
        XCTAssertEqual(pick(), ["Claude suggested 1 cut for Day one. See Items."])
        XCTAssertEqual(AgentNote.waiting(in: notes).count, 0)
        var cuts = try XCTUnwrap(Edit.load(for: movie).timeline).cuts
        XCTAssertTrue(cuts.count == 1 && cuts[0].isSuggestion)
        XCTAssertEqual([cuts[0].start, cuts[0].end], [3, 6.95])
        XCTAssertEqual(cuts[0].hint?.reason, "About the filming")
        XCTAssertEqual(cuts[0].hint?.by, "Claude")

        // The same again changes nothing. Asked to cut, with that turned off since, it's a suggestion.
        try await suggest(["cuts": [["first_line": 1, "reason": "Again"]]])
        XCTAssertEqual(pick(), [])
        try await suggest(["cuts": [["start": 8, "end": 9, "reason": "Slow"]]], "apply_cuts")
        XCTAssertEqual(pick().count, 1)
        cuts = try XCTUnwrap(Edit.load(for: movie).timeline).cuts
        XCTAssertEqual(cuts.map(\.isSuggestion), [true, true])

        try await suggest(["replace": true, "cuts": [["start": 10, "end": 11, "reason": "End"]]])
        _ = pick()
        cuts = try XCTUnwrap(Edit.load(for: movie).timeline).cuts
        XCTAssertEqual(cuts.map(\.start), [10])

        try await suggest(["cuts": [["first_line": 0, "reason": "Slow"]]], "apply_cuts")
        XCTAssertEqual(pick(mayCut: true), ["Claude cut 1 part of Day one. Undo brings them back."])
        var edit = try Edit.load(for: movie)
        XCTAssertEqual(edit.timeline?.cuts.filter(\.on).map(\.start), [0])
        let t = try await call(s, "get_transcript", ["take": id])
        XCTAssertTrue(t.text.contains(#""cut":"all""#) && t.text.contains(#""line":2"#))
        XCTAssertEqual(edit.undo(), "Claude: Cut 1 Part")
        XCTAssertEqual(edit.timeline?.cuts.filter(\.on).count, 0)
        XCTAssertEqual(try Data(contentsOf: wav), before)

        // What isn't a note goes.
        try Data("{}".utf8).write(to: notes.appendingPathComponent("1.json"))
        XCTAssertEqual(pick(), [])
        XCTAssertEqual(AgentNote.waiting(in: notes).count, 0)
    }

    @MainActor
    func testEditing() async throws {
        let off = try await call(server(), "rename_take", ["take": id, "title": "x"])
        XCTAssertTrue(off.wrong)
        let s = server(mayCut: true)
        _ = try await ask(s, "initialize", ["clientInfo": ["name": "claude-code"]])
        func go(_ tool: String, _ more: [String: Any]) async throws {
            let r = try await call(s, tool, ["take": id].merging(more) { $1 })
            XCTAssertFalse(r.wrong, r.text)
            _ = AppModel.takeNotes(in: notes, for: [item], open: nil, mayCut: true)
        }
        try await go("apply_cuts", ["fillers": true, "cuts": [["first_word": 1, "last_word": 2, "reason": "Filler"]]])
        var edit = try Edit.load(for: movie)
        let cut = try XCTUnwrap(edit.timeline?.cuts.first)
        XCTAssertTrue(cut.on && cut.why == "Filler" && ItemKind(cut) == .agents)
        XCTAssertGreaterThan(cut.start, 0.8)
        XCTAssertLessThan(cut.end, 3)
        try await go("restore", ["parts": [["first_word": 0, "last_word": 4]]])
        try await go("add_stars", ["seconds": [4.5, 4.6, 400]])
        try await go("rename_take", ["title": " Spain "])
        edit = try Edit.load(for: movie)
        XCTAssertEqual(edit.timeline?.cuts.count, 0)
        XCTAssertEqual(edit.timeline?.stars, [4.5])
        XCTAssertEqual(edit.title, "Spain")
        XCTAssertEqual(edit.undo(), "Claude: Star")
        XCTAssertEqual(edit.undo(), "Claude: Put Back")
        XCTAssertEqual(edit.undo(), "Claude: Cut 1 Filler")
        for bad in [["first_word": 99], ["first_word": 3, "last_word": 1]] {
            let r = try await call(s, "restore", ["take": id, "parts": [bad]])
            XCTAssertTrue(r.wrong)
        }
    }

    /// While the take is open in the editor.
    @MainActor
    func testOpenTake() async throws {
        guard let path = ProcessInfo.processInfo.environment["RECORDER_TAKE"] else { throw XCTSkip("no RECORDER_TAKE") }
        let source = try await XCTUnwrapAsync(await TakeLibrary.scan(URL(fileURLWithPath: path)).0.first)
        try fm.removeItem(at: movie)
        try fm.copyItem(at: source.movie, to: movie)
        let take = await TakeLibrary.item(movie), e = EditorModel(take)
        defer { e.close() }
        _ = try AgentNote(take: id, from: "Claude", cuts: [.init(start: 0.2, end: 1, reason: "Slow start")]).leave(in: notes)
        for _ in 0..<100 where !e.isSettled { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(AppModel.takeNotes(in: notes, for: [take], open: e, mayCut: false).count, 1)
        XCTAssertEqual(e.suggestions(.suggested).count, 1)
        XCTAssertEqual(try Edit.load(for: movie).timeline?.cuts.count, 1)
        XCTAssertEqual(e.undo(), "Claude: Suggest 1 Cut")
        XCTAssertEqual(e.timeline.cuts.count, 0)
    }

    private func XCTUnwrapAsync<T>(_ x: T?) async throws -> T { try XCTUnwrap(x) }

    func testSetup() throws {
        // Its own entry comes and goes, and the rest stays.
        try fm.createDirectory(at: notes, withIntermediateDirectories: true)
        let file = notes.appendingPathComponent("settings.json"), was = Data(#"{"other":{"a":[1,true]},"mcpServers":{"x":{"command":"y"}}}"#.utf8)
        try was.write(to: file)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try AgentClient.rewrite(file, program: "/A b/mcp")
        XCTAssertEqual(AgentClient.connected(try Data(contentsOf: file)), "/A b/mcp")
        XCTAssertEqual(try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        let copies = try fm.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains("before-free-the-cam") }
        XCTAssertEqual(try copies.map { try Data(contentsOf: $0) }, [was])
        try AgentClient.rewrite(file, program: nil)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary, try JSONSerialization.jsonObject(with: was) as? NSDictionary)
        // There is none yet.
        let new = notes.appendingPathComponent("new.json")
        try AgentClient.rewrite(new, program: "/m")
        XCTAssertEqual(AgentClient.connected(try Data(contentsOf: new)), "/m")
        // One that can't be read isn't touched.
        for bad in ["{", "[]", #"{"mcpServers":[]}"#] {
            try Data(bad.utf8).write(to: file)
            XCTAssertThrowsError(try AgentClient.rewrite(file, program: "/m"))
            XCTAssertEqual(try Data(contentsOf: file), Data(bad.utf8))
        }
    }
}
