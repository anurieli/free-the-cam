@testable import Agents
@testable import Assist
import Document
import Foundation
@testable import Jobs
@testable import Recorder
import XCTest

/// Clips made by AI inside a job. Never with the real KIE: it costs money.
final class JobClipTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!, job: JobStore.Found!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("ftc-clips-" + UUID().uuidString).resolvingSymlinksInPath()
        let project = root.appendingPathComponent("Course.ftc")
        try Package.create(project)
        job = try JobStore(root: root).make(Job(sentence: "Cover the list"), in: project)
        try JobStore.change(job.folder) { $0.state = .working }
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    private final class Fake: @unchecked Sendable {
        var started: [ClipMaker.Request] = [], finished: [String] = []
        var price: Double? = 0.5, cost: Double? = 0.55
        var missing: String?, startFails: Error?, finishFails: Error?
        var maker: ClipMaker {
            ClipMaker(name: "Pretend", lengths: 3...15, shapes: ["16:9", "9:16"], price: { _ in self.price }, missing: { self.missing },
                      start: { r in
                          if let e = self.startFails { throw e }
                          self.started.append(r)
                          return "task\(self.started.count)"
                      },
                      finish: { task in
                          self.finished.append(task)
                          if let e = self.finishFails { throw e }
                          return .init(data: Data("movie".utf8), dollars: self.cost)
                      })
        }
    }

    private var now: Job { JobStore.read(job.folder)!.job }
    private var steps: [JobStep] { JobLog.merged(JobLog.read(job.log).steps) }
    private func desk(_ signal: @escaping (JobDesk.Signal) -> Void = { _ in }) -> JobDesk { JobDesk(store: JobStore(root: root), mine: job.folder, isOn: { true }, signal: signal) }
    private let hands = ClipMaker.Request(prompt: "Hands typing on a laptop, close up", seconds: 5, shape: "16:9")

    private func trouble(_ body: () async throws -> String) async -> String? {
        do { _ = try await body(); return nil } catch { return (error as? JobTrouble)?.text }
    }

    func testAClipIsMadeKeptAndWrittenDown() async throws {
        let fake = Fake()
        let said = try await desk().makeClip(hands, with: fake.maker)
        XCTAssertEqual(fake.started, [hands])
        let clip = try XCTUnwrap(now.clips?.first)
        XCTAssertEqual([clip.file, clip.prompt, clip.tool], ["made-hands-typing-on-a-laptop.mp4", hands.prompt, "Pretend"])
        XCTAssertEqual(clip.dollars, 0.55, "what it did cost, not the guess")
        XCTAssertTrue(said.contains(clip.file))
        XCTAssertEqual(try Data(contentsOf: job.folder.appendingPathComponent("assets/\(clip.file)")), Data("movie".utf8))
        XCTAssertEqual(now.money.paid, 0.55, accuracy: 0.0001)
        XCTAssertEqual(now.money.promised, [:], "nothing is left promised")
        let step = try XCTUnwrap(steps.last)
        XCTAssertEqual([step.asked, step.got, step.from], [hands.prompt, "assets/\(clip.file)", "Made by AI, Pretend"])
        XCTAssertEqual(step.dollars, 0.55)
        XCTAssertEqual(step.source, .measured)
        XCTAssertNil(step.open)
        // The same words again are another clip, with its own name and step.
        _ = try await desk().makeClip(hands, with: fake.maker)
        XCTAssertEqual(now.clips?.map(\.file), ["made-hands-typing-on-a-laptop.mp4", "made-hands-typing-on-a-laptop-2.mp4"])
        XCTAssertEqual(steps.count, 2)
    }

    func testOverTheLimitThePersonIsAskedFirst() async throws {
        let fake = Fake()
        try JobStore.change(job.folder) { $0.money.paid = 4.8 }
        var asked: [JobDesk.Signal] = []
        let said = try await desk { asked.append($0) }.makeClip(hands, with: fake.maker)
        XCTAssertEqual(fake.started, [], "nothing is made before the yes")
        XCTAssertTrue(said.contains("End your turn"))
        guard case let .ask(q)? = asked.first else { return XCTFail("The person wasn't asked") }
        XCTAssertEqual(try XCTUnwrap(q.limit), 5.3, accuracy: 0.0001)
        XCTAssertTrue(q.text.contains("$0.50") && q.text.contains("Hands typing"), q.text)
        XCTAssertEqual(now.money.promised, [:])
        try JobStore.change(job.folder) { $0.money.limit = 5.3 }
        _ = try await desk().makeClip(hands, with: fake.maker)
        XCTAssertEqual(fake.started.count, 1)
    }

    /// No price: always asked, and one yes is one clip.
    func testAnUnknownPriceIsAlwaysAsked() async throws {
        let fake = Fake()
        (fake.price, fake.cost) = (nil, nil)
        var asked: [JobDesk.Signal] = []
        let desk = desk { asked.append($0) }
        _ = try await desk.makeClip(hands, with: fake.maker)
        guard case let .ask(q)? = asked.first else { return XCTFail("The person wasn't asked") }
        XCTAssertEqual(q.unpriced, true)
        XCTAssertEqual(fake.started, [])

        // The person's yes, the way the app writes it.
        try JobStore.change(job.folder) { $0.needs(q) }
        // Other work is going on, so this one only waits in line and nothing runs.
        var setup = JobEngine.Setup(isOn: { true }, claude: { URL(fileURLWithPath: "/usr/bin/true") }, tools: { _, _ in { _ in nil } })
        setup.atOnce = { 0 }
        let engine = JobEngine(store: JobStore(root: root), setup: setup)
        try engine.allow(job.id, true)
        XCTAssertEqual(now.money.unpriced, 1)
        XCTAssertEqual(now.money.limit, 5, "the limit stays")
        try JobStore.change(job.folder) { $0.state = .working }
        _ = try await desk.makeClip(hands, with: fake.maker)
        XCTAssertEqual(fake.started.count, 1)
        XCTAssertNil(now.clips?.first?.dollars)
        _ = try await desk.makeClip(hands, with: fake.maker)
        XCTAssertEqual(fake.started.count, 1, "the yes was for one")
        XCTAssertEqual(asked.count, 2)
    }

    /// Paid for, and then the wait ended: the same words fetch it, and it isn't paid for again.
    func testItIsNeverPaidForTwice() async throws {
        let fake = Fake()
        fake.finishFails = URLError(.timedOut)
        let why = await trouble { try await desk().makeClip(hands, with: fake.maker) }
        XCTAssertTrue(why?.contains("isn't paid for twice") == true, why ?? "")
        XCTAssertEqual(now.money.promised["Pretend"] ?? 0, 0.5, accuracy: 0.0001, "it still counts")
        fake.finishFails = nil
        _ = try await desk().makeClip(hands, with: fake.maker)
        XCTAssertEqual(fake.started.count, 1)
        XCTAssertEqual(fake.finished, ["task1", "task1"])
        XCTAssertEqual(now.money.paid, 0.55, accuracy: 0.0001)
        XCTAssertEqual(now.money.promised, [:])
        XCTAssertEqual(now.clips?.count, 1)
    }

    func testWhatGoesWrong() async throws {
        let fake = Fake()
        fake.missing = "There is no KIE key."
        var why = await trouble { try await desk().makeClip(hands, with: fake.maker) }
        XCTAssertEqual(why, "There is no KIE key.")
        fake.missing = nil
        for bad in [ClipMaker.Request(prompt: " ", seconds: 5, shape: "16:9"), .init(prompt: "x", seconds: 2, shape: "16:9"), .init(prompt: "x", seconds: 5, shape: "4:3")] {
            why = await trouble { try await desk().makeClip(bad, with: fake.maker) }
            XCTAssertNotNil(why)
        }
        fake.startFails = ClipMaker.Failed("KIE is busy. api_key=abcdef123456789")
        why = await trouble { try await desk().makeClip(hands, with: fake.maker) }
        XCTAssertEqual(now.money.promised, [:])
        XCTAssertEqual(now.money.paid, 0)
        XCTAssertFalse(try String(contentsOf: job.log, encoding: .utf8).contains("abcdef123456789"))
        XCTAssertEqual(steps.last?.wrong, true)
        // It began and failed for good: nothing to fetch later.
        fake.startFails = nil
        fake.finishFails = ClipMaker.Failed("KIE couldn't make it.")
        why = await trouble { try await desk().makeClip(hands, with: fake.maker) }
        XCTAssertEqual(now.money.paid, 0.5, accuracy: 0.0001)
        fake.finishFails = nil
        _ = try await desk().makeClip(hands, with: fake.maker)
        XCTAssertEqual(fake.started.count, 2)
        // Only for the app's own jobs, and not one that was stopped.
        why = await trouble { try await JobDesk(store: JobStore(root: root), isOn: { true }).makeClip(hands, with: fake.maker) }
        XCTAssertNotNil(why)
        try JobStore.change(job.folder) { $0.state = .stopped }
        why = await trouble { try await desk().makeClip(hands, with: fake.maker) }
        XCTAssertNotNil(why)
        XCTAssertEqual(fake.started.count, 2)
    }

    /// The job can write in its assets folder, so a link there must not lead the app somewhere else.
    func testNeverThroughALink() async throws {
        let other = root.appendingPathComponent("recording.mp4"), assets = job.folder.appendingPathComponent("assets")
        try Data("whole".utf8).write(to: other)
        try fm.createSymbolicLink(at: assets.appendingPathComponent("made-hands-typing-on-a-laptop.mp4"), withDestinationURL: other)
        _ = try await desk().makeClip(hands, with: Fake().maker)
        XCTAssertEqual(now.clips?.first?.file, "made-hands-typing-on-a-laptop-2.mp4")
        XCTAssertEqual(try Data(contentsOf: other), Data("whole".utf8))
        try fm.removeItem(at: assets)
        try fm.createSymbolicLink(at: assets, withDestinationURL: root)
        let why = await trouble { try await desk().makeClip(hands, with: Fake().maker) }
        XCTAssertNotNil(why)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("made-") }, [])
    }

    // MARK: As a tool

    private func call(_ server: AgentServer, _ name: String, _ given: [String: Any]) async throws -> (text: String, wrong: Bool) {
        let line = try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": given]]), encoding: .utf8))
        let said = await server.answer(line)
        let result = try XCTUnwrap((JSONSerialization.jsonObject(with: Data(XCTUnwrap(said).utf8)) as? [String: Any])?["result"] as? [String: Any])
        return (((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "", result["isError"] as? Bool ?? false)
    }

    private func server(inside: Bool, clips: ClipMaker?, footage: FootageSearching?) -> AgentServer {
        let root = root!, store = JobStore(root: root), folder = inside ? job.folder : nil
        return AgentServer(library: { AgentLibrary(root: root) }, folder: root.appendingPathComponent("notes"), mayCut: { true }, patience: 0.2, desk: { JobDesk(store: store, mine: folder, isOn: { true }) }, onlyTakes: inside ? ["Course/REC_1"] : nil, footage: footage, clips: clips)
    }

    func testMakeClipIsOnlyForTheAppsOwnJobs() async throws {
        let fake = Fake()
        func has(_ s: AgentServer, _ name: String) -> Bool { s.tools(.standard).contains { $0["name"] as? String == name } }
        let inside = server(inside: true, clips: fake.maker, footage: nil), outside = server(inside: false, clips: fake.maker, footage: nil)
        XCTAssertTrue(has(inside, "make_clip"))
        XCTAssertFalse(has(outside, "make_clip"))
        XCTAssertFalse(has(server(inside: true, clips: nil, footage: nil), "make_clip"))
        XCTAssertFalse(has(inside, "search_footage"), "there is no library")
        let no = try await call(outside, "make_clip", ["prompt": "x", "seconds": 5, "shape": "16:9"])
        XCTAssertTrue(no.wrong)
        XCTAssertEqual(fake.started, [])
        let half = try await call(inside, "make_clip", ["prompt": "x", "seconds": 5.5, "shape": "16:9"])
        XCTAssertTrue(half.wrong)
        let yes = try await call(inside, "make_clip", ["prompt": "Hands", "seconds": 5, "shape": "9:16"])
        XCTAssertFalse(yes.wrong, yes.text)
        XCTAssertEqual(fake.started, [.init(prompt: "Hands", seconds: 5, shape: "9:16")])
    }

    func testSearchFootageSaysWhatIsInItAndNotWhereItIs() async throws {
        let asked = Asked()
        let s = server(inside: true, clips: nil, footage: { q in
            asked.add(q)
            return [.init(id: "c1", title: "Desk", sections: ["B-roll"], tags: ["hands"], length: 12.345, usedIn: ["First video"], moments: [.init(start: 3.21, text: "so here I type")])]
        })
        let r = try await call(s, "search_footage", ["query": " typing ", "section": "B-roll", "not_used_yet": true, "limit": 500])
        XCTAssertFalse(r.wrong, r.text)
        XCTAssertEqual(asked.all, [.init(words: "typing", section: "B-roll", unused: true, limit: 50)])
        let clip = try XCTUnwrap(((JSONSerialization.jsonObject(with: Data(r.text.utf8)) as? [String: Any])?["clips"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(clip.keys), ["id", "title", "sections", "tags", "length", "used_in", "moments"])
        XCTAssertEqual((clip["moments"] as? [[String: Any]])?.first?["start"] as? Double, 3.21)
        let broken = try await call(server(inside: false, clips: nil, footage: { _ in throw JobTrouble("No. token=abcdef123456789") }), "search_footage", [:])
        XCTAssertTrue(broken.wrong)
        XCTAssertFalse(broken.text.contains("abcdef123456789"))
    }

    /// Whatever `job` it gives: a job can't write over another one's layers, or pass as the person.
    func testAJobsLayersAreAlwaysItsOwn() async throws {
        let movie = root.appendingPathComponent("Course.ftc/media/REC_1.mov")
        try Data("movie".utf8).write(to: movie)
        try Edit(timeline: Timeline(), more: [.init(file: "REC_more.mov", length: 12)]).save(for: movie)
        let s = server(inside: true, clips: nil, footage: nil), notes = root.appendingPathComponent("notes")
        for other in ["another-job", "you", "", nil] as [String?] {
            var given: [String: Any] = ["take": "Course/REC_1", "layers": [["kind": "zoom", "start": 1, "end": 2]]]
            given["job"] = other
            _ = try await call(s, "set_layers", given)
            let files = try fm.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
            XCTAssertEqual(files.count, 1)
            for f in files {
                let layers = try XCTUnwrap((JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any])?["layers"] as? [String: Any])
                XCTAssertEqual(layers["job"] as? String, job.id, "asked as \(other ?? "nobody")")
                try fm.removeItem(at: f)
            }
        }
    }

    private final class Asked: @unchecked Sendable {
        private(set) var all: [FootageQuestion] = []
        func add(_ q: FootageQuestion) { all.append(q) }
    }

    // MARK: KIE

    private final class Web: @unchecked Sendable {
        var asked: [URLRequest] = []
        var answers: [(String, Int)] = []
        var send: KIE.Send { { r in
            self.asked.append(r)
            let (text, status) = self.answers.removeFirst()
            return (Data(text.utf8), status)
        } }
    }

    func testWhatGoesToKIE() async throws {
        let web = Web()
        web.answers = [(#"{"code":200,"data":{"taskId":"t1"}}"#, 200)]
        let task = try await KIE.Video.start(prompt: "Hands", seconds: 6, shape: .tall, key: "k", send: web.send)
        XCTAssertEqual(task, "t1")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(web.asked[0].httpBody)) as? [String: Any]), input = try XCTUnwrap(sent["input"] as? [String: Any])
        XCTAssertEqual(sent["model"] as? String, "kling-3.0/video")
        XCTAssertEqual([input["duration"], input["aspect_ratio"], input["mode"], input["prompt"]] as? [String], ["6", "9:16", "pro", "Hands"])
        XCTAssertEqual([input["sound"], input["multi_shots"]] as? [Bool], [false, false])
        XCTAssertEqual(web.asked[0].value(forHTTPHeaderField: "Authorization"), "Bearer k")

        let movie = "\u{0}\u{0}\u{0}\u{18}ftypisom0000"
        web.answers = [(#"{"code":200,"data":{"state":"generating"}}"#, 200), (#"{"code":200,"data":{"state":"success","resultJson":"{\"resultUrls\":[\"https://x.y/a.mp4\"]}","creditsConsumed":121.2}}"#, 200), (movie, 200)]
        let made = try await KIE.Video.finish(task: task, key: "k", send: web.send, sleep: { _ in })
        XCTAssertEqual(made.data, Data(movie.utf8))
        XCTAssertEqual(try XCTUnwrap(made.dollars), 0.606, accuracy: 0.0001)
        XCTAssertNil(web.asked.last?.value(forHTTPHeaderField: "Authorization"), "the key only goes to KIE's own address")

        web.answers = [(#"{"code":200,"data":{"state":"success","resultJson":"{\"resultUrls\":[\"https://x.y/a.mp4\"]}"}}"#, 200), ("<html>not a movie</html>", 200)]
        do { _ = try await KIE.Video.finish(task: task, key: "k", send: web.send, sleep: { _ in }); XCTFail("A page isn't a movie") } catch {}
    }

    /// The app's own maker: the key goes to KIE and nowhere else, and is never read before it's needed.
    func testTheMakerHidesTheKey() async throws {
        let web = Web(), read = Reads()
        let maker = ClipMaker.kie(send: web.send, key: { read.one(); return "sk_very_secret" }, there: { true }, sleep: { _ in })
        XCTAssertNil(maker.missing())
        XCTAssertEqual(read.count, 0)
        web.answers = [(#"{"code":422,"msg":"bad key sk_very_secret here"}"#, 200)]
        _ = await trouble { try await desk().makeClip(hands, with: maker) }
        XCTAssertEqual(now.money.paid, 0, "KIE said no, so nothing began")
        web.answers = [("not json", 200)]
        _ = await trouble { try await desk().makeClip(hands, with: maker) }
        XCTAssertEqual(now.money.paid, 0.505, accuracy: 0.0001, "nobody knows, so it counts")
        for file in try fm.subpathsOfDirectory(atPath: job.folder.path) {
            let text = (try? String(contentsOf: job.folder.appendingPathComponent(file), encoding: .utf8)) ?? ""
            XCTAssertFalse(text.contains("sk_very_secret"), file)
        }
        let none = ClipMaker.kie(send: web.send, key: { read.one(); return nil }, there: { false })
        let why = await trouble { try await desk().makeClip(hands, with: none) }
        XCTAssertTrue(why?.contains("Settings, AI") == true)
    }

    private final class Reads: @unchecked Sendable {
        private(set) var count = 0
        func one() { count += 1 }
    }

    func testPriceAndShape() throws {
        XCTAssertEqual(try XCTUnwrap(KIE.Video.price(seconds: 5)), 0.505, accuracy: 0.0001)
        XCTAssertNil(KIE.Video.price(seconds: 2))
        XCTAssertEqual(KIE.Video.Shape.near(width: 3840, height: 2160), .wide)
        XCTAssertEqual(KIE.Video.Shape.near(width: 1080, height: 1920), .tall)
        XCTAssertEqual(KIE.Video.Shape.near(width: 1000, height: 1080), .square)
    }
}
