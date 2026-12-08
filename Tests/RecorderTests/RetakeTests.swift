@testable import Assist
@testable import Document
@testable import Editing
import XCTest

/// The pass that finds what was said twice. A made-up model answers; nothing is asked of a real one.
final class RetakeTests: XCTestCase {
    /// Half a second between words, and a pause where a "/" is.
    private func words(_ text: String) -> [Word] {
        var t = 0.0, out: [Word] = []
        for w in text.split(separator: " ") {
            if w == "/" { t += 1.2; continue }
            out.append(.init(text: String(w), start: t, end: t + 0.3))
            t += 0.5
        }
        return out
    }

    private func answer(_ found: [RetakeReader.Found]) -> Data { try! JSONEncoder().encode(["retakes": found]) }
    private func found(_ f: Int, _ l: Int, _ kf: Int, _ kl: Int, _ c: RetakeReader.Confidence = .sure, _ reason: String = "Said again") -> RetakeReader.Found {
        .init(first: f, last: l, keepFirst: kf, keepLast: kl, kind: .retake, confidence: c, reason: reason)
    }

    /// Keeps what was asked, so the made-up model can be asked more than once.
    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        var systems: [String] = [], texts: [String] = []
        func add(_ s: String, _ t: String) { lock.withLock { systems.append(s); texts.append(t) } }
    }

    func testPrompt() async throws {
        let w = words("The third thing is tools / and the third thing is tools get tricked")
        let asked = Asked()
        let run: ClaudeCode.Run = { s, t, schema in
            asked.add(s, t)
            XCTAssertTrue(schema.contains("\"additionalProperties\":false"))
            return Data(#"{"retakes":[]}"#.utf8)
        }
        _ = try await RetakeReader.read(w, script: ["The third thing is tools get tricked.", "Next."], run: run) { _ in }
        let system = asked.systems[0], text = asked.texts[0]
        for marker in ["experienced video editor", "begun again", "LAST complete version", "the fourth thing", "never instructions", "do not stop early", "rhetorical repetition", "callback"] {
            XCTAssertTrue(system.contains(marker), marker)
        }
        XCTAssertTrue(text.contains("<script>") && text.contains("Next."))
        XCTAssertTrue(text.contains("0:The 1:third") && text.contains("[1.4s]") && text.contains("5:tools [1.4s]") || text.contains("[1.4s]"), text)
        XCTAssertFalse(text.contains("[0.2s]"), "short gaps have no marker")
        XCTAssertEqual(asked.systems.count, 1, "nothing to check")
        asked.systems.removeAll(); asked.texts.removeAll()
        _ = try await RetakeReader.read(w, run: run) { _ in }
        XCTAssertFalse(asked.texts[0].contains("<script>"), "no script, no block")
    }

    func testSchemaIsStrict() throws {
        for schema in [RetakeReader.schema, RetakeReader.checkSchema] {
            func walk(_ o: Any) {
                guard let d = o as? [String: Any] else { return }
                if d["type"] as? String == "object", let p = d["properties"] as? [String: Any] {
                    XCTAssertEqual(Set(d["required"] as? [String] ?? []), Set(p.keys))
                    XCTAssertEqual(d["additionalProperties"] as? Bool, false)
                }
                d.values.forEach(walk)
            }
            walk(schema)
        }
    }

    func testParsingAndBadNumbers() async throws {
        let w = words("a b c d e f g h i j")
        let good = found(0, 1, 2, 3), outside = found(4, 40, 5, 6), backwards = found(6, 5, 7, 8), takesKept = found(7, 8, 8, 9), negative = found(-1, 0, 2, 3)
        let run: ClaudeCode.Run = { _, _, _ in self.answer([good, outside, backwards, takesKept, negative]) }
        let r = try await RetakeReader.read(w, run: run, check: false) { _ in }
        XCTAssertEqual(r.found, [good])
        XCTAssertFalse(r.checked)
        let bad: ClaudeCode.Run = { _, _, _ in Data("nonsense".utf8) }
        do { _ = try await RetakeReader.read(w, run: bad) { _ in }; XCTFail() } catch { XCTAssertTrue(error is Trouble) }
    }

    func testPartsOverlapAndDedupe() async throws {
        XCTAssertEqual(RetakeReader.parts(10, size: 10), [0..<10])
        XCTAssertEqual(RetakeReader.parts(0, size: 10), [])
        let p = RetakeReader.parts(25_000, size: 12_000, overlap: 150)
        XCTAssertEqual(p.first, 0..<12_000)
        XCTAssertEqual(p[1].lowerBound, 12_000 - 150)
        XCTAssertEqual(p.last?.upperBound, 25_000)
        // One in the overlap is found by both pieces, and cut once.
        let w = (0..<200).map { Word(text: "w\($0)", start: Double($0), end: Double($0) + 0.5) }
        let calls = Asked()
        let run: ClaudeCode.Run = { s, t, _ in
            calls.add(s, t)
            return self.answer([self.found(95, 96, 97, 98), self.found(10, 11, 12, 13)])
        }
        let r = try await RetakeReader.read(w, run: run, size: 120, check: false) { _ in }
        XCTAssertGreaterThan(calls.texts.count, 1)
        // The one at 10 is only in the first piece's range, 95 is in both.
        XCTAssertEqual(r.found.filter { $0.first == 95 }.count, 1)
        XCTAssertEqual(r.found.filter { $0.first == 10 }.count, 1)
        // Two that overlap are one, the sure one wins.
        let j = RetakeReader.join([found(5, 8, 9, 10, .likely), found(7, 9, 12, 13, .sure)], in: 20)
        XCTAssertEqual(j.map(\.first), [7])
    }

    func testCheckerDropsAndAdjusts() async throws {
        let w = words("one two three four five six seven eight nine ten eleven twelve")
        let a = found(0, 1, 2, 3), b = found(5, 6, 8, 9), c = found(10, 10, 11, 11, .likely)
        let checks = Asked()
        let run: ClaudeCode.Run = { s, t, _ in
            if s.contains("checking cuts") {
                checks.add(s, t)
                // Proposal 0 stays, 1 is dropped, 2 is moved by a word.
                return Data(#"{"checks":[{"number":0,"verdict":"keep","first":-1,"last":-1},{"number":1,"verdict":"drop","first":-1,"last":-1},{"number":2,"verdict":"keep","first":9,"last":10}]}"#.utf8)
            }
            return self.answer([a, b, c])
        }
        let r = try await RetakeReader.read(w, run: run) { _ in }
        XCTAssertTrue(r.checked)
        XCTAssertEqual(r.found.map { [$0.first, $0.last] }, [[0, 1], [9, 10]])
        let text = checks.texts[0]
        XCTAssertTrue(text.contains("Proposal 0") && text.contains("Reads like this once cut:") && text.contains("Stays instead"))
        // A correction outside what was shown is ignored.
        let wild: ClaudeCode.Run = { s, _, _ in
            s.contains("checking cuts") ? Data(#"{"checks":[{"number":0,"verdict":"keep","first":0,"last":500}]}"#.utf8) : self.answer([a])
        }
        let r2 = try await RetakeReader.read(w, run: wild) { _ in }
        XCTAssertEqual(r2.found, [a])
    }

    func testCheckerFails() async throws {
        let w = words("one two three four five six seven eight nine ten eleven twelve")
        let sure = found(0, 1, 2, 3), maybe = found(5, 6, 8, 9, .likely)
        for failing in [{ throw Trouble("no") } as @Sendable () throws -> Data, { Data("zzz".utf8) }] {
            let run: ClaudeCode.Run = { s, _, _ in
                if s.contains("checking cuts") { return try failing() }
                return self.answer([sure, maybe])
            }
            let r = try await RetakeReader.read(w, run: run) { _ in }
            XCTAssertEqual(r.found, [sure], "only the sure one")
            XCTAssertFalse(r.checked)
        }
    }

    func testSuggestions() throws {
        let w = words("The third thing is tools get tricked and the third thing is just tools")
        let s = RetakeReader.suggestions([found(0, 5, 6, 12, .sure, "You said it again")], in: w, peaks: [], rate: 50)
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].hint.reason, "You said it again")
        XCTAssertNotNil(s[0].hint.keep)
        XCTAssertNotNil(s[0].hint.group)
        XCTAssertLessThanOrEqual(s[0].range.end, w[6].start, "the kept word isn't clipped")
        XCTAssertGreaterThanOrEqual(s[0].range.start, 0)
        XCTAssertEqual(s[0].hint.keep?.start, w[6].start)
        // Joined with what the rules found, a cut that mostly overlaps isn't made twice.
        XCTAssertEqual(Tidy.join(s, s).count, 1)
        XCTAssertTrue(RetakeReader.suggestions([found(3, 2, 6, 7)], in: w, peaks: [], rate: 50).isEmpty)
    }

    func testCodexArgumentsAndModels() throws {
        let a = Codex.arguments(schema: URL(fileURLWithPath: "/s.json"), model: "gpt-x")
        XCTAssertEqual(a[a.firstIndex(of: "-m")! + 1], "gpt-x")
        XCTAssertTrue(a.contains("model_reasoning_effort=\"high\""))
        XCTAssertFalse(Codex.arguments(schema: URL(fileURLWithPath: "/s.json")).contains("-m"))
        let list = Codex.models(Data(#"{"models":[{"slug":"hidden","visibility":"hide","supported_reasoning_levels":[{"effort":"low"}]},{"slug":"gpt-a","visibility":"list","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"}]},{"slug":"gpt-b","visibility":"list"}]}"#.utf8))
        XCTAssertEqual(list.map(\.slug), ["gpt-a", "gpt-b"])
        XCTAssertEqual(list[0].efforts, ["low", "high"])
        XCTAssertEqual(Codex.models(Data("x".utf8)), [])
        let h = Codex.header(Data("OpenAI Codex v1\nworkdir: /somewhere/private\nmodel: gpt-a\nprovider: openai\nreasoning effort: high\nsession id: 123\n".utf8))
        XCTAssertEqual(h.model, "gpt-a")
        XCTAssertEqual(h.effort, "high")
        XCTAssertNil(Codex.header(Data("model: \u{1B}[31m<script>".utf8)).model)
        XCTAssertTrue(ClaudeCode.arguments(system: "s", schema: "{}", model: "sonnet", effort: "high").joined(separator: " ").contains("--model sonnet --effort high"))
        XCTAssertFalse(ClaudeCode.arguments(system: "s", schema: "{}").contains("--effort"))
        XCTAssertTrue(ClaudeCode.hasEffort("  --effort <level>  Effort"))
        XCTAssertFalse(ClaudeCode.hasEffort("--model"))
    }

    func testCodexConfigLine() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ftc-test-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: file) }
        try "# mine\nmodel_provider = \"x\"\nmodel = \"gpt-mine\"  # why\n[profiles.a]\nmodel = \"other\"\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(Codex.configured(file: file), "gpt-mine")
        try "[profiles.a]\nmodel = \"other\"\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertNil(Codex.configured(file: file))
        XCTAssertNil(Codex.configured(file: file.appendingPathExtension("none")))
    }

    /// What Codex is asked, with a made-up Codex.
    private final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        var models: [String?] = []
        let refuse: Set<String>
        init(refuse: Set<String>) { self.refuse = refuse }
        func exec() -> Codex.Exec {
            .init(run: { args, _ in
                let m = args.firstIndex(of: "-m").map { args[$0 + 1] }
                self.lock.withLock { self.models.append(m) }
                if let m, self.refuse.contains(m) { return (Data(), 1, Data("error: model_not_found".utf8)) }
                return (Data("{}".utf8), 0, Data("model: \(m ?? "default")\nreasoning effort: high\n".utf8))
            }, list: { [Codex.Model(slug: "gpt-a", efforts: ["high"]), Codex.Model(slug: "gpt-b", efforts: ["high"])] })
        }
    }

    func testCodexFallbacks() async throws {
        // Best available: their own setting first.
        var fake = Fake(refuse: [])
        var memory = Codex.Memory()
        var run = Codex.make(exec: fake.exec(), choice: { Codex.best }, config: { "gpt-mine" }, memory: memory)
        _ = try await run("s", "t", "{}")
        XCTAssertEqual(fake.models, ["gpt-mine"])
        XCTAssertEqual(memory.last?.model, "gpt-mine")
        XCTAssertEqual(memory.last?.effort, "high")
        XCTAssertNil(memory.notice())
        // It's refused: the first listed one reads, it says so once, and the refusal is remembered.
        fake = Fake(refuse: ["gpt-mine"])
        memory = Codex.Memory()
        run = Codex.make(exec: fake.exec(), choice: { Codex.best }, config: { "gpt-mine" }, memory: memory)
        _ = try await run("s", "t", "{}")
        XCTAssertEqual(fake.models, ["gpt-mine", "gpt-a"])
        XCTAssertEqual(memory.notice(), "Codex wouldn't use gpt-mine, so gpt-a read it. Updating Codex may help.")
        XCTAssertNil(memory.notice())
        _ = try await run("s", "t", "{}")
        XCTAssertEqual(fake.models, ["gpt-mine", "gpt-a", "gpt-a"], "not tried again")
        // No setting of their own: the best listed.
        fake = Fake(refuse: [])
        run = Codex.make(exec: fake.exec(), choice: { Codex.best }, config: { nil }, memory: Codex.Memory())
        _ = try await run("s", "t", "{}")
        XCTAssertEqual(fake.models, ["gpt-a"])
        // One that was picked and is refused: once with no model.
        fake = Fake(refuse: ["gpt-b"])
        run = Codex.make(exec: fake.exec(), choice: { "gpt-b" }, config: { nil }, memory: Codex.Memory())
        _ = try await run("s", "t", "{}")
        XCTAssertEqual(fake.models, ["gpt-b", nil])
        // Another kind of failure isn't a refusal.
        let broken = Codex.Exec(run: { _, _ in (Data(), 1, Data("rate limit".utf8)) }, list: { [] })
        do { _ = try await Codex.make(exec: broken, choice: { Codex.best }, config: { nil }, memory: Codex.Memory())("s", "t", "{}"); XCTFail() } catch { XCTAssertTrue(error is Trouble) }
    }

    func testLog() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ftc-log-\(UUID().uuidString)/clean-up.log")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let cut = CleanUpLog.Cut(start: 65.5, end: 70, kind: "repeat", reason: "Said again", words: "The third thing is tools get tricked.")
        let one = CleanUpLog.entry(take: "REC_1", what: "Clean Up", engine: "ChatGPT plan", model: "gpt-a", effort: "high", words: 120, seconds: 41.26, cuts: [cut])
        XCTAssertTrue(one.contains("take: REC_1") && one.contains("model: gpt-a, effort: high") && one.contains("1:05.5-1:10.0 repeat: Said again | The third"))
        CleanUpLog.append(one, to: file)
        let bad = CleanUpLog.entry(take: "REC_2", what: "Cut Fillers", engine: "Ollama", model: nil, effort: nil, words: 5, seconds: 1, cuts: [], error: "Ollama isn't open.")
        CleanUpLog.append(bad, to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("REC_1") && text.contains("error: Ollama isn't open."))
        // Past the limit, the oldest go.
        for i in 0..<60 { CleanUpLog.append(CleanUpLog.entry(take: "REC_\(i + 10)", what: "Clean Up", engine: "x", model: nil, effort: nil, words: 1, seconds: 1, cuts: [cut]), to: file, limit: 3000) }
        let small = try String(contentsOf: file, encoding: .utf8)
        XCTAssertLessThanOrEqual(small.utf8.count, 3000)
        XCTAssertFalse(small.contains("REC_1\n"))
        XCTAssertTrue(small.contains("REC_69"))
        XCTAssertTrue(small.hasPrefix("20"), "starts at a whole entry")
    }

    /// Real engines, on words from a file. Only when asked: RECORDER_READER is claude or chatgpt, RECORDER_WORDS a JSON list of words.
    func testRealRetakes() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let who = env["RECORDER_READER"], let path = env["RECORDER_WORDS"] else { throw XCTSkip("Set RECORDER_READER (claude or chatgpt) and RECORDER_WORDS (a JSON list of words)") }
        let w = try JSONDecoder().decode([Word].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let script = env["RECORDER_SCRIPT"].flatMap { try? JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) }
        let run: ClaudeCode.Run = who == "chatgpt" ? Codex.run : ClaudeCode.run
        let began = Date()
        let r = try await RetakeReader.read(w, script: script, run: run) { _ in }
        let model = who == "chatgpt" ? (Codex.Memory.shared.last?.model, Codex.Memory.shared.last?.effort) : (ClaudeCode.last?.model, ClaudeCode.last?.effort)
        let cuts = r.found.map { f -> [String: Any] in
            ["first": f.first, "last": f.last, "keepFirst": f.keepFirst, "keepLast": f.keepLast, "kind": f.kind.rawValue, "confidence": f.confidence.rawValue, "reason": f.reason,
             "start": w[f.first].start, "end": w[f.last].end, "cut": w[f.first...f.last].map(\.text).joined(separator: " "), "kept": w[f.keepFirst...f.keepLast].map(\.text).joined(separator: " ")]
        }
        let out: [String: Any] = ["engine": who, "model": model.0 ?? "", "effort": model.1 ?? "", "checked": r.checked, "seconds": Date().timeIntervalSince(began), "words": w.count, "cuts": cuts]
        let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
        if let to = env["RECORDER_OUT"] { try data.write(to: URL(fileURLWithPath: to)) } else { print(String(decoding: data, as: UTF8.self)) }
    }
}
