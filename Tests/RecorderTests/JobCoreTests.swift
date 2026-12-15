import Document
import Foundation
@testable import Jobs
import XCTest

final class JobCoreTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!, project: URL!
    private var store: JobStore { JobStore(root: root) }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("ftc-jobs-" + UUID().uuidString).resolvingSymlinksInPath()
        project = root.appendingPathComponent("Course.ftc")
        try Package.create(project)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    // MARK: The folder

    func testAJobIsAFolder() throws {
        let made = try store.make(Job(sentence: "Cut this into a short", skill: .init(name: "short"), inputs: [.init(kind: .take, id: "Course/REC_1", path: project.path + "/media/REC_1.mov")], group: "G"), in: project)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: made.folder.path).sorted(), ["assets", "job.json", "log.jsonl", "raw.jsonl", "summary.md"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: made.folder.appendingPathComponent("job.json"))) as? [String: Any])
        XCTAssertEqual(json["schema"] as? String, "freethecam.job/1")
        XCTAssertEqual(json["state"] as? String, "waiting")
        let found = try XCTUnwrap(store.find(made.id))
        XCTAssertEqual(found.job.sentence, "Cut this into a short")
        XCTAssertEqual(found.job.created.timeIntervalSince(made.job.created), 0, accuracy: 0.002)
        try JobStore.change(found.folder) { $0.state = .needsYou }
        XCTAssertEqual(store.find(made.id)?.job.state, .needsYou)
        // Two at once each keep what the other did.
        DispatchQueue.concurrentPerform(iterations: 40) { _ in _ = try? JobStore.change(found.folder) { $0.money.paid += 1 } }
        XCTAssertEqual(store.find(made.id)?.job.money.paid, 40)
        XCTAssertThrowsError(try store.make(Job(sentence: "x"), in: root.deletingLastPathComponent().appendingPathComponent("Other.ftc")), "only a project in the recordings folder")
        XCTAssertNil(store.find("../../x"))
    }

    /// The list is made by looking, so there is nothing to lose. What can't be read is left alone.
    func testTheListIsTheFolders() throws {
        let a = try store.make(Job(sentence: "old", now: Date(timeIntervalSinceNow: -100)), in: project), b = try store.make(Job(sentence: "new"), in: Package.url("Other", in: root))
        XCTAssertEqual(store.all().map(\.job.sentence), ["new", "old"])
        try Data("{ broken".utf8).write(to: a.folder.appendingPathComponent("job.json"))
        XCTAssertEqual(store.all().map(\.job.sentence), ["new"])
        XCTAssertEqual(try String(contentsOf: a.folder.appendingPathComponent("job.json"), encoding: .utf8), "{ broken")
        XCTAssertThrowsError(try JobStore.change(a.folder) { $0.state = .done })
        // A newer version's, or a link, isn't read either.
        let text = try String(contentsOf: b.folder.appendingPathComponent("job.json"), encoding: .utf8)
        try Data(text.replacingOccurrences(of: "job/1", with: "job/2").utf8).write(to: b.folder.appendingPathComponent("job.json"))
        XCTAssertEqual(store.all(), [])
    }

    func testTheLogGrowsAndSurvives() throws {
        let job = try store.make(Job(sentence: "x"), in: project)
        try JobLog.add(.init(.command, "One", step: "1", asked: "a", open: true), to: job.log)
        let first = JobLog.read(job.log)
        XCTAssertEqual(first.steps.map(\.title), ["One"])
        XCTAssertEqual(first.steps.first?.open, true)
        // Cut off in the middle of a line.
        let file = try FileHandle(forWritingTo: job.log)
        try file.seekToEnd()
        try file.write(contentsOf: Data("{\"half".utf8))
        try file.close()
        XCTAssertEqual(JobLog.read(job.log).steps.count, 1)
        try JobLog.add(.init(.command, "One", step: "1", got: "b\nc", seconds: 2), to: job.log)
        let rest = JobLog.read(job.log, from: first.next)
        XCTAssertEqual(rest.steps.count, 1, "only what's new, and not the half one")
        let merged = JobLog.merged(rest.steps, into: first.steps)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].asked, "a")
        XCTAssertEqual(merged[0].got, "b\nc")
        XCTAssertEqual(merged[0].at, first.steps[0].at)
        XCTAssertNil(merged[0].open)
        // Never through a link: it could point at a recording.
        let recording = project.appendingPathComponent("media/REC_1.mov"), link = job.folder.appendingPathComponent("other.jsonl")
        try Data("whole".utf8).write(to: recording)
        try fm.createSymbolicLink(at: link, withDestinationURL: recording)
        XCTAssertThrowsError(try JobLog.add(.init(.note, "x"), to: link))
        XCTAssertEqual(try Data(contentsOf: recording), Data("whole".utf8))
    }

    func testFilesAndSize() throws {
        let job = try store.make(Job(sentence: "x"), in: project), f = job.folder
        try Data(repeating: 1, count: 100).write(to: f.appendingPathComponent("assets/icon.png"))
        try fm.createDirectory(at: f.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: f.appendingPathComponent(".claude/state"))
        try fm.createSymbolicLink(at: f.appendingPathComponent("assets/hosts"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        try Data("# Done".utf8).write(to: job.summary)
        let files = JobStore.files(f, steps: [.init(.tool, "Got an icon", files: ["assets/icon.png"], from: "https://cdn.simpleicons.org/x")])
        XCTAssertEqual(Set(files.map(\.path)), ["assets/icon.png", "summary.md"], "no links, nothing hidden, nothing empty")
        XCTAssertEqual(files.first { $0.path == "assets/icon.png" }?.from, "https://cdn.simpleicons.org/x")
        XCTAssertGreaterThan(JobStore.size(f), 100)
    }

    // MARK: The result

    func testPublishNeverReplaces() throws {
        let movie = project.appendingPathComponent("media/REC_1.mov"), exports = project.appendingPathComponent("exports")
        try fm.createDirectory(at: exports.appendingPathComponent("REC_1_short_v1 - Old"), withIntermediateDirectories: true)
        var job = try store.make(Job(sentence: "x", inputs: [.init(kind: .take, path: movie.path)]), in: project)
        let result = job.folder.appendingPathComponent("result")
        func fill() throws {
            try fm.createDirectory(at: result, withIntermediateDirectories: true)
            try Data("v".utf8).write(to: result.appendingPathComponent("a.mp4"))
        }
        XCTAssertNil(try JobStore.publish(job, kind: "short", title: nil), "nothing was made")
        try fill()
        let one = try XCTUnwrap(JobStore.publish(job, kind: "Short", title: "My / Title"))
        XCTAssertEqual(one.path, "exports/REC_1_short_v2 - My   Title")
        XCTAssertEqual(one.version, 1)
        XCTAssertEqual(Exports.of(movie).map(\.version), [2, 1])
        XCTAssertFalse(fm.fileExists(atPath: result.path), "moved, so there is one copy")
        job = try JobStore.change(job.folder) { $0.results = [one]; $0.changes = [.init("Less zoom")] }
        try fill()
        let two = try XCTUnwrap(JobStore.publish(job, kind: "raw", title: nil))
        XCTAssertEqual(two.path, "exports/REC_1_claude_v1", "a word the app uses itself isn't taken")
        XCTAssertEqual(two.version, 2)
        XCTAssertEqual(two.note, "Less zoom")
        // A link in it could be a way to have the app touch something else.
        try fill()
        try fm.createSymbolicLink(at: result.appendingPathComponent("b.mp4"), withDestinationURL: movie)
        XCTAssertThrowsError(try JobStore.publish(job, kind: "short", title: nil))
        XCTAssertTrue(fm.fileExists(atPath: result.appendingPathComponent("a.mp4").path), "and nothing is lost")
        // No take: it stays with the job.
        let other = try store.make(Job(sentence: "y"), in: project)
        try fm.createDirectory(at: other.folder.appendingPathComponent("result"), withIntermediateDirectories: true)
        try Data("v".utf8).write(to: other.folder.appendingPathComponent("result/a.mp4"))
        let kept = try XCTUnwrap(JobStore.publish(other, kind: "short", title: nil))
        XCTAssertTrue(fm.fileExists(atPath: other.place(of: kept).appendingPathComponent("a.mp4").path))
    }

    // MARK: Money

    func testFiveDollars() {
        var job = Job(sentence: "x")
        XCTAssertEqual(job.money.limit, 5)
        XCTAssertEqual(job.maySpend(3, on: "picture"), .yes)
        XCTAssertEqual(job.maySpend(2.01, on: "sound"), .ask(5.01), "what was promised counts")
        XCTAssertEqual(job.maySpend(2, on: "sound"), .yes)
        XCTAssertNil(job.spent(2.5, on: "picture"))
        XCTAssertEqual(job.money.promised, ["picture": 0.5, "sound": 2])
        XCTAssertNil(job.spent(0.5, on: "picture"))
        XCTAssertEqual(job.money.promised, ["sound": 2])
        XCTAssertEqual(job.spent(3, on: "sound"), 6, "it cost more than it said")
    }

    // MARK: Secrets

    /// Made up, all of them, and put together here so nothing in this file looks like one.
    private let made: [String] = [
        "sk-" + "ant-api03-" + String(repeating: "Ab1_", count: 8), "gh" + "p_" + String(repeating: "a1B2", count: 9), "github" + "_pat_" + String(repeating: "x9", count: 20),
        "xox" + "b-123456789012-abcdefGHIJKL", "AK" + "IA" + "ABCDEFGHIJ234567", "AI" + "za" + String(repeating: "Zz9", count: 12),
        "ey" + "JhbGciOiJIUzI1NiJ9" + "." + "eyJzdWIiOiIxMjM0NTY3ODkwIn0" + "." + "c2lnbmF0dXJlLWhlcmU",
        "-----BEGIN RSA " + "PRIVATE KEY-----\nMIIabc\ndef\n-----END RSA " + "PRIVATE KEY-----",
    ]

    func testNoSecretIsWritten() throws {
        for s in made { XCTAssertFalse(Secrets.strip("before \(s) after").contains(s), s) }
        for (text, secret) in [
            ("KIE_KEY=hunter2hunter2", nil), ("API_KEY=hunter2hunter2", "hunter2hunter2"), ("export DB_PASSWORD='correct horse'", "correct"), ("{\"password\": \"hunter22\"}", "hunter22"), ("{\\\"api_key\\\": \\\"hunter22\\\"}", "hunter22"),
            ("Authorization: Bearer abcdefghijklmnop", "abcdefghijklmnop"), ("curl -u ann:hunter22 https://x.org", "hunter22"), ("curl -H 'x-api-key: hunter22hunter'", "hunter22hunter"), ("tool --token hunter22xx", "hunter22xx"),
            ("https://ann:hunter22@example.com/x", "hunter22"), ("https://example.com/f?token=hunter22&x=1", "hunter22"), ("https://b.s3.example.com/f?X-Amz-Signature=abcdef123456", "abcdef123456"), ("client_secret: hunter22", "hunter22"),
        ] as [(String, String?)] {
            if let secret { XCTAssertFalse(Secrets.strip(text).contains(secret), "\(text) -> \(Secrets.strip(text))") }
        }
        for fine in ["Read the transcript, 388 words", "Cut 14 fillers and 2 repeats", "https://cdn.simpleicons.org/github?color=white", "The tokens used: 1200", "max_tokens: 4096", "REC_20261206_171430_short_v2", "ls -la ~/x && echo done", "0:47 to 1:02"] {
            XCTAssertEqual(Secrets.strip(fine), fine)
        }
    }

    /// Both files, the way the runner writes them.
    func testBothLogsAreClean() throws {
        let job = try store.make(Job(sentence: "x"), in: project)
        for s in made + ["hunter22plain"] {
            let named = s == "hunter22plain"
            let line = try JSONSerialization.data(withJSONObject: ["type": "user", "session_id": "s", "message": ["content": [["type": "tool_result", "tool_use_id": "t", "content": named ? "password: \(s)" : "found \(s)"]]], "deep": ["password": s, "list": [["auth_token": s]]]] as [String: Any])
            try JobLines.add(Secrets.strip(line: line), to: job.raw)
            try JobLog.add(.init(.command, "title " + (named ? "token=\(s)" : s), asked: named ? "password=\(s)" : s, got: named ? "secret: \(s)" : s, files: [named ? "a?key=\(s)" : s], from: named ? "https://x.org/?key=\(s)" : s), to: job.log)
            try JobLines.add(Secrets.strip(line: Data("not json \(named ? "password=" : "")\(s)".utf8)), to: job.raw)
        }
        for url in [job.raw, job.log] {
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertTrue(text.contains(Secrets.gone))
            for s in made + ["hunter22plain"] {
                XCTAssertFalse(text.contains(s), "\(url.lastPathComponent): \(s)")
                XCTAssertFalse(text.contains(s.replacingOccurrences(of: "\n", with: "\\n")), url.lastPathComponent)
            }
        }
        // Still JSON, with what is needed in it, and without pictures as pages of letters.
        let raw = Secrets.strip(line: Data(#"{"session_id":"abc","usage":{"input_tokens":5},"message":{"content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"AAAA"}}]}}"#.utf8))
        XCTAssertEqual(String(decoding: raw, as: UTF8.self), #"{"message":{"content":[{"source":{"data":"[left out, 4 letters]","media_type":"image/png","type":"base64"},"type":"image"}]},"session_id":"abc","usage":{"input_tokens":5}}"#)
    }

    // MARK: The stream

    func testTheStreamBecomesSteps() throws {
        let folder = URL(fileURLWithPath: "/p/Course.ftc/jobs/J")
        var s = ClaudeStream(folder: folder, skill: .init(name: "short", folder: "/skills/short"))
        func use(_ id: String, _ name: String, _ input: String) -> String { #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]},"session_id":"S"}"# }
        func back(_ id: String, _ text: String, wrong: Bool = false) -> String { #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":[{"type":"text","text":"\#(text)"}],"is_error":\#(wrong)}]}}"# }
        let t = Date(timeIntervalSince1970: 1000)
        func read(_ line: String, _ at: Double = 0) -> [ClaudeStream.Event] { s.read(Data(line.utf8), now: t.addingTimeInterval(at)) }
        func step(_ line: String, _ at: Double = 0) throws -> JobStep {
            guard case let .step(x)? = read(line, at).first else { throw JobTrouble("no step: \(line)") }
            return x
        }
        XCTAssertEqual(read(#"{"type":"system","subtype":"init","session_id":"S","tools":[]}"#), [.session("S")])
        XCTAssertEqual(read("nonsense"), [])
        XCTAssertEqual(read(#"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"hm"}]}}"#), [])
        let skill = try step(use("1", "Read", #"{"file_path":"/skills/short/SKILL.md"}"#))
        XCTAssertEqual(skill.title, "Read the skill short")
        XCTAssertEqual(skill.kind, .skill)
        XCTAssertEqual(skill.open, true)
        let done = try step(back("1", "words"), 4)
        XCTAssertEqual(done.seconds, 4)
        XCTAssertEqual(done.got, "words")
        XCTAssertEqual(done.title, "Read the skill short")
        XCTAssertNil(done.open)
        XCTAssertEqual(try step(use("2", "Bash", #"{"command":"ffmpeg -i a b","description":"Put the video together"}"#)).kind, .render)
        XCTAssertEqual(try step(back("2", "no", wrong: true)).wrong, true)
        XCTAssertEqual(try step(use("3", "mcp__free-the-cam__apply_cuts", #"{"take":"Course/REC_1","cuts":[{},{}]}"#)).title, "Cut 2 parts")
        XCTAssertEqual(try step(use("4", "Write", #"{"file_path":"/p/Course.ftc/jobs/J/assets/plan.json","content":"{}"}"#)).files, ["assets/plan.json"])
        XCTAssertEqual(try step(use("5", "WebSearch", #"{"query":"road"}"#)).title, "Searched the web for \u{201C}road\u{201D}")
        XCTAssertEqual(read(use("6", "mcp__free-the-cam__log_step", "{}")), [], "it writes its own")
        XCTAssertEqual(try step(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Now the cuts."}]}}"#).title, "Now the cuts.")
        XCTAssertEqual(Set(s.rest(now: t).map(\.step)), ["3", "4", "5"])
        XCTAssertEqual(read(#"{"type":"result","subtype":"success","is_error":false,"duration_ms":2500,"total_cost_usd":0.41,"result":"Done.","session_id":"S"}"#), [.end(text: "Done.", wrong: nil, dollars: 0.41, seconds: 2.5)])
        XCTAssertEqual(read(#"{"type":"result","subtype":"error_max_turns","is_error":true,"total_cost_usd":0.1}"#), [.end(text: "", wrong: "error max turns", dollars: 0.1, seconds: 0)])
    }

    // MARK: Renders

    func testOneRenderAtATime() {
        var turn = RenderTurn()
        let t = Date()
        func see(_ a: [RenderTurn.Seen], _ b: [RenderTurn.Seen]) -> [String: [RenderTurn.Seen]] { ["a": a, "b": b] }
        let think = RenderTurn.Seen(pid: 1, name: "claude", busy: 0.3), a = RenderTurn.Seen(pid: 2, name: "ffmpeg"), b = RenderTurn.Seen(pid: 3, name: "chrome-headless-shell"), b2 = RenderTurn.Seen(pid: 4, name: "node", busy: 3)
        var m = turn.look(see([think], [b]), order: ["a", "b"], recording: false, now: t)
        XCTAssertEqual(turn.job, "b")
        XCTAssertEqual(m, .init())
        m = turn.look(see([think, a], [b]), order: ["a", "b"], recording: false, now: t + 1)
        XCTAssertEqual(m, .init(hold: [2], waiting: ["a"]), "a waits, and goes on thinking")
        // A recording starts: both are held, also something else that's busy.
        m = turn.look(see([think, a], [b, b2]), order: ["a", "b"], recording: true, now: t + 2)
        XCTAssertEqual(m, .init(hold: [3, 4], waiting: ["b"]))
        m = turn.look(see([think, a], [b, .init(pid: 4, name: "node")]), order: ["a", "b"], recording: true, now: t + 60)
        XCTAssertEqual(m, .init(), "held, so not busy, but still a render")
        // It ends: the one that had its turn goes on first.
        m = turn.look(see([think, a], [b, .init(pid: 4, name: "node")]), order: ["a", "b"], recording: false, now: t + 61)
        XCTAssertEqual(m, .init(go: [3, 4], going: ["b"]))
        m = turn.look(see([think, a], []), order: ["a", "b"], recording: false, now: t + 62)
        XCTAssertEqual(m, .init(), "it may still have another part to do")
        m = turn.look(see([think, a], []), order: ["a", "b"], recording: false, now: t + 66)
        XCTAssertEqual(m, .init(go: [2], going: ["a"]))
        XCTAssertEqual(turn.job, "a")
    }

    // MARK: The doors

    func testTheDoorOnlyOpensToItsList() async throws {
        let far = try listen()
        defer { close(far.socket) }
        let refused = Box<[String]>([])
        let door = try JobDoor(["cdn.example.com"], refused: { p in refused.change { $0.append(p) } }, reach: { _ in far.connect() })
        defer { door.close() }
        func ask(_ head: String) throws -> String {
            let s = socket(AF_INET, SOCK_STREAM, 0)
            defer { close(s) }
            var here = sockaddr_in(sin_len: 16, sin_family: sa_family_t(AF_INET), sin_port: door.port.bigEndian, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
            XCTAssertEqual(withUnsafePointer(to: &here) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, 16) } }, 0)
            _ = head.withCString { send(s, $0, strlen($0), 0) }
            var buffer = [UInt8](repeating: 0, count: 4096), out = Data()
            while case let n = recv(s, &buffer, 4096, 0), n > 0 {
                out.append(contentsOf: buffer[0..<n])
                if String(decoding: out, as: UTF8.self).contains("HELLO") { break }
            }
            return String(decoding: out, as: UTF8.self)
        }
        let good = try ask("CONNECT cdn.example.com:443 HTTP/1.1\r\nHost: x\r\n\r\n")
        XCTAssertTrue(good.hasPrefix("HTTP/1.1 200") && good.hasSuffix("HELLO"), good)
        for bad in ["CONNECT evil.example.com:443 HTTP/1.1", "CONNECT cdn.example.com:80 HTTP/1.1", "CONNECT cdn.example.com.evil.org:443 HTTP/1.1", "CONNECT 127.0.0.1:443 HTTP/1.1", "GET http://cdn.example.com/ HTTP/1.1", "POST http://evil.org/ HTTP/1.1"] {
            XCTAssertTrue(try ask(bad + "\r\n\r\n").hasPrefix("HTTP/1.1 403"), bad)
        }
        XCTAssertEqual(refused.value.count, 6)
        XCTAssertTrue(refused.value.contains("evil.example.com"))
        XCTAssertFalse(JobDoor.pictures.contains { JobDoor.claude.contains($0) })
    }

    private struct Far {
        let socket: Int32, port: UInt16
        func connect() -> Int32 {
            let s = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            var here = sockaddr_in(sin_len: 16, sin_family: sa_family_t(AF_INET), sin_port: port.bigEndian, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
            return withUnsafePointer(to: &here) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, 16) } } == 0 ? s : -1
        }
    }

    /// Says hello to whoever calls.
    private func listen() throws -> Far {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        var here = sockaddr_in(sin_len: 16, sin_family: sa_family_t(AF_INET), sin_port: 0, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0)), size = socklen_t(16)
        let fine = withUnsafeMutablePointer(to: &here) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(s, $0, size) == 0 && Darwin.listen(s, 8) == 0 && getsockname(s, $0, &size) == 0 } }
        XCTAssertTrue(fine)
        Thread.detachNewThread {
            while case let one = accept(s, nil, nil), one >= 0 {
                _ = "HELLO".withCString { send(one, $0, 5, 0) }
                close(one)
            }
        }
        return Far(socket: s, port: UInt16(bigEndian: here.sin_port))
    }
}

/// A value that several threads change.
final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var now: T
    init(_ value: T) { now = value }
    var value: T { lock.withLock { now } }
    func change(_ body: (inout T) -> Void) { lock.withLock { body(&now) } }
}
