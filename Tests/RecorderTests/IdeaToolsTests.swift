@testable import Agents
@testable import Ideas
import XCTest

/// Ideas through MCP, and two programs at once.
final class IdeaToolsTests: XCTestCase {
    private let fm = FileManager.default
    private var root = URL(fileURLWithPath: "/")
    private var store: IdeaStore { IdeaStore(folders: [.idea: at("new"), .inProgress: at("doing"), .published: at("out")]) }
    private func at(_ path: String) -> URL { root.appendingPathComponent(path) }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("idea-tools-" + UUID().uuidString)
        for f in ["new", "doing", "out", "takes"] { try fm.createDirectory(at: at(f), withIntermediateDirectories: true) }
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    private func server(_ mayCut: Bool, _ ideas: IdeaStore?) -> AgentServer {
        let takes = at("takes")
        return AgentServer(library: { AgentLibrary(root: takes) }, folder: at("notes"), mayCut: { mayCut }, patience: 0, ideas: { ideas })
    }

    private static func line(_ method: String, _ params: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]), as: UTF8.self)
    }

    private static func result(_ answer: String) throws -> (text: String, wrong: Bool) {
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any]), result = try XCTUnwrap(all["result"] as? [String: Any])
        return (try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String), result["isError"] as? Bool ?? false)
    }

    private func call(_ s: AgentServer, _ tool: String, _ given: [String: Any] = [:]) async throws -> (text: String, wrong: Bool) {
        let answer = await s.answer(try Self.line("tools/call", ["name": tool, "arguments": given]))
        return try Self.result(try XCTUnwrap(answer))
    }

    private func object(_ text: String) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) }

    func testAddingNeedsNoSwitchAndChangingDoes() async throws {
        let off = server(false, store), on = server(true, store)
        for s in [off, on] { _ = await s.answer(try Self.line("initialize", ["clientInfo": ["name": "claude-code"]])) }
        let added = try await call(off, "add_idea", ["title": "Slow mornings", "thought": "Coffee first.", "source": "A walk", "links": ["https://example.com/a"]])
        XCTAssertFalse(added.wrong, added.text)
        let idea = try object(added.text), id = try XCTUnwrap(idea["id"] as? String), version = try XCTUnwrap(idea["version"] as? String)
        XCTAssertEqual(idea["added_by"] as? String, "Claude")
        XCTAssertEqual(idea["source"] as? String, "A walk")
        XCTAssertLessThan(abs(try store.get(id).added.timeIntervalSinceNow), 60)

        let before = try Data(contentsOf: try store.get(id).file)
        let refused = try await call(off, "update_idea", ["id": id, "stage": "published"])
        XCTAssertTrue(refused.wrong && refused.text.contains("Let agents edit directly"))
        XCTAssertEqual(try Data(contentsOf: try store.get(id).file), before)

        let moved = try await call(on, "update_idea", ["id": id, "stage": "in_progress", "script": "Hello.", "add_clips": ["c1"]])
        XCTAssertFalse(moved.wrong, moved.text)
        XCTAssertEqual(try object(moved.text)["id"] as? String, id)
        XCTAssertEqual(try store.get(id).stage, .inProgress)
        let blind = try await call(on, "update_idea", ["id": id, "thought": "Other."])
        XCTAssertTrue(blind.wrong && blind.text.contains("version"))
        let old = try await call(on, "update_idea", ["id": id, "thought": "Other.", "version": version])
        XCTAssertTrue(old.wrong && old.text.contains("changed"))
        let read = try await call(off, "get_idea", ["id": id])
        let good = try await call(on, "update_idea", ["id": id, "thought": "Other.", "version": try XCTUnwrap(object(read.text)["version"])])
        XCTAssertFalse(good.wrong, good.text)

        let source = try await call(on, "update_idea", ["id": id, "source": "Somewhere else"])
        XCTAssertTrue(source.wrong && source.text.contains("version"))
        XCTAssertEqual(try store.get(id).source, "A walk")

        let listed = try await call(off, "list_ideas", ["stage": "in_progress", "search": "other SLOW"])
        let one = try XCTUnwrap((object(listed.text)["ideas"] as? [[String: Any]])?.first)
        XCTAssertEqual(one["has_script"] as? Bool, true)
        XCTAssertEqual(one["clips"] as? [String], ["c1"])
        let none = try await call(off, "list_ideas", ["search": "nowhere"])
        XCTAssertEqual((try object(none.text)["ideas"] as? [Any])?.count, 0)
    }

    func testWrongThings() async throws {
        let s = server(true, store), nowhere = server(true, nil)
        for tool in IdeaTools.names {
            let r = try await call(nowhere, tool, ["title": "x", "id": "x"])
            XCTAssertTrue(r.wrong && r.text.contains("Settings"), tool)
        }
        let a = try await call(s, "add_idea", ["title": "A"])
        let id = try XCTUnwrap(object(a.text)["id"] as? String), before = try Data(contentsOf: try store.get(id).file)
        for given in [["stage": "gone"], ["add_takes": ["REC_none"]], ["add_links": ["file:///etc/passwd"]], ["add_links": ["javascript:alert(1)"]], ["title": 4], ["title": ""], ["add_clips": "c"]] as [[String: Any]] {
            let r = try await call(s, "update_idea", given.merging(["id": id]) { $1 })
            XCTAssertTrue(r.wrong, "\(given)")
        }
        XCTAssertEqual(try Data(contentsOf: try store.get(id).file), before)
        for given in [[:], ["title": " "], ["title": "x", "links": ["nope"]]] as [[String: Any]] {
            let r = try await call(s, "add_idea", given)
            XCTAssertTrue(r.wrong, "\(given)")
        }
        XCTAssertEqual(try store.list().ideas.count, 1)
        // Nothing here deletes.
        XCTAssertFalse(IdeaTools.list().contains { ($0["name"] as? String)?.contains("delete") == true || ($0["name"] as? String)?.contains("remove") == true })
    }

    /// A take that goes to another project stays linked.
    func testLinkedTakes() throws {
        let id = try store.add(title: "A").id
        func call(_ name: String, _ given: [String: Any], _ takes: [String]) throws -> [String] {
            try IdeaTools.call(name, given.merging(["id": id]) { $1 }, store, from: "x", mayChange: true) { takes }["takes"] as? [String] ?? []
        }
        XCTAssertEqual(try call("update_idea", ["add_takes": ["Trip/REC_1", "Trip/REC_2"]], ["Trip/REC_1", "Trip/REC_2"]), ["Trip/REC_1", "Trip/REC_2"])
        XCTAssertEqual(try store.get(id).linked[.takes], ["REC_1", "REC_2"])
        XCTAssertEqual(try call("get_idea", [:], ["Home/REC_1"]), ["Home/REC_1", "REC_2"])
        XCTAssertEqual(try call("update_idea", ["remove_takes": ["Home/REC_1"]], []), ["REC_2"])
    }

    /// Two copies of the real MCP program, and this one, all changing and adding at once. Everything each of them did is there after.
    func testTwoProgramsAtOnce() throws {
        let program = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("free-the-cam-mcp")
        try XCTSkipUnless(fm.isExecutableFile(atPath: program.path), "No MCP program beside the tests")
        try Data("---\ntitle: Shared\nmine: stays\n---\n\nBefore.\n".utf8).write(to: at("new/shared.md"))
        let id = try store.update("file:idea/shared.md", .init()).id, each = 25
        var programs: [(Process, Pipe, Pipe)] = []
        defer { for (p, _, _) in programs where p.isRunning { p.terminate() } }
        for who in ["one", "two"] {
            let p = Process(), input = Pipe(), output = Pipe()
            p.executableURL = program
            p.environment = ["FREE_THE_CAM_RECORDINGS": at("takes").path, "FREE_THE_CAM_NOTES": at("notes").path, "FREE_THE_CAM_IDEAS": ["new", "doing", "out"].map { at($0).path }.joined(separator: ":"), "HOME": root.path]
            p.standardInput = input
            p.standardOutput = output
            p.standardError = FileHandle.nullDevice
            try p.run()
            programs.append((p, input, output))
            var lines = [try Self.line("initialize", ["clientInfo": ["name": who]])]
            for n in 0..<each {
                lines.append(try Self.line("tools/call", ["name": "update_idea", "arguments": ["id": id, "add_clips": ["\(who)-\(n)"]]]))
                lines.append(try Self.line("tools/call", ["name": "add_idea", "arguments": ["title": "Same title"]]))
                if n % 8 == 0 { lines.append(try Self.line("tools/call", ["name": "update_idea", "arguments": ["id": id, "stage": who == "one" ? "in_progress" : "idea"]])) }
            }
            input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
            try input.fileHandleForWriting.close()
        }
        for n in 0..<each { try store.update(id, .init(add: [.clips: ["here-\(n)"]])) }
        for (p, _, output) in programs {
            let answers = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").dropFirst()
            p.waitUntilExit()
            XCTAssertGreaterThanOrEqual(answers.count, each * 2)
            for a in answers { let r = try Self.result(String(a)); XCTAssertFalse(r.wrong, r.text) }
        }
        let shared = try store.get(id), all = try store.list().ideas
        XCTAssertEqual(Set(shared.linked[.clips] ?? []), Set(["one", "two", "here"].flatMap { w in (0..<each).map { "\(w)-\($0)" } }))
        XCTAssertEqual(shared.thought, "Before.")
        XCTAssertTrue(try String(contentsOf: shared.file, encoding: .utf8).contains("\nmine: stays\n"))
        XCTAssertEqual(all.count, 1 + each * 2)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(all.filter { $0.addedBy == "one" }.count, each)
        for f in ["new", "doing", "out"] { XCTAssertFalse(try fm.contentsOfDirectory(atPath: at(f).path).contains { $0.hasPrefix(".") }, "Nothing is left over") }
    }
}
