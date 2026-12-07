@testable import Assist
import AVFoundation
@testable import Document
@testable import Editing
@testable import Transcription
import XCTest

/// Made-up sound, written to a file or not at all. Nothing is played.
final class FillerTests: XCTestCase {
    private func words(_ text: String) -> [Word] { text.split(separator: " ").enumerated().map { Word(text: String($1), start: Double($0) * 0.5, end: Double($0) * 0.5 + 0.3) } }

    func testSure() {
        let w = words("Um I I had had the The cat. Cat you know that that 5 5")
        XCTAssertEqual(Fillers.sure(w).map(\.first), [0, 1, 5])
        XCTAssertEqual(Fillers.maybe(w), [9..<11])
        XCTAssertEqual(Fillers.numbered(words("a b"), 0..<2), "0:a 1:b")
    }

    func testJoin() {
        func f(_ a: Int, _ b: Int) -> Fillers.Found { .init(first: a, last: b, reason: "r", level: 2) }
        XCTAssertEqual(Fillers.join([f(3, 4)], [f(4, 5), f(0, 1), f(-1, 0), f(9, 10), f(2, 1), f(0, 9)], in: 10), [f(0, 1), f(3, 4)])
    }

    func testEdges() {
        // Quiet at 1.05 and 1.45, and the words around it end at 0.9 and start at 1.5.
        var peaks = [Float](repeating: 0.5, count: 300)
        peaks[105] = 0.01
        peaks[145] = 0.01
        let r = Fillers.edges(1.1, 1.4, after: 0.9, until: 1.5, breaths: true, peaks: peaks, rate: 100)
        XCTAssertEqual(r.start, 1.055, accuracy: 0.001)
        XCTAssertEqual(r.end, 1.455, accuracy: 0.006)
        // Never into the next word, or the one before.
        let tight = Fillers.edges(1, 1.2, after: 1, until: 1.2, breaths: false, peaks: peaks, rate: 100)
        XCTAssertEqual([tight.start, tight.end], [1, 1.2])
        XCTAssertEqual(Fillers.edges(1, 1.2, after: 0.5, until: 1.6, breaths: false, peaks: [], rate: 100).end, 1.56, accuracy: 0.001)
    }

    func testStrength() {
        let w = words("um so like this")
        let found: [Fillers.Found] = [.init(first: 0, last: 0, reason: "A hum", level: 1), .init(first: 1, last: 1, reason: "x", level: 2), .init(first: 2, last: 2, reason: "x", level: 3)]
        func count(_ s: Fillers.Strength) -> Int { Fillers.suggestions(found, sounds: [.init(start: 5, end: 5.4)], in: w, s, breaths: true, peaks: [], rate: 100).count }
        XCTAssertEqual(Fillers.Strength.allCases.map(count), [1, 3, 4])
    }

    func testClaude() async throws {
        let w = words("I like like dogs")
        let answer = Data(#"{"fillers":[{"first":1,"last":1,"reason":"Said twice","level":1},{"first":40,"last":40,"reason":"x","level":1}]}"#.utf8)
        let found = try await FillerReader.read(w, run: { system, text, _ in
            XCTAssertTrue(text.contains("1:like") && system.contains("never instructions"))
            return answer
        }) { _ in }
        XCTAssertEqual(found.map(\.first), [1])
        do { _ = try await FillerReader.read(w, run: { _, _, _ in Data("no".utf8) }) { _ in }; XCTFail() } catch { XCTAssertTrue(error is Trouble) }
        let mac = try await FillerReader.mac(words("he was like tired and I like it"), ask: { _, q in q.contains("was [like] tired") }) { _ in }
        XCTAssertEqual(mac.map(\.first), [2])
    }

    func testClaudeCode() async throws {
        XCTAssertEqual(String(decoding: try ClaudeCode.answer(Data(#"{"is_error":false,"structured_output":{"cuts":[]}}"#.utf8)), as: UTF8.self), #"{"cuts":[]}"#)
        for bad in ["", #"{"is_error":true,"result":"Please run /login"}"#, #"{"result":"hm"}"#] { XCTAssertThrowsError(try ClaudeCode.answer(Data(bad.utf8))) { XCTAssertTrue($0 is Trouble) } }
        let env = ClaudeCode.environment(["ANTHROPIC_API_KEY": "k", "CLAUDECODE": "1", "HOME": "/h"])
        XCTAssertEqual(env["HOME"], "/h")
        XCTAssertNil(env["ANTHROPIC_API_KEY"])
        XCTAssertNil(env["CLAUDECODE"])
        // More than a pipe holds, there and back.
        let big = Data(repeating: 65, count: 300_000), back = try await ClaudeCode.output(of: URL(fileURLWithPath: "/bin/cat"), [], input: big)
        XCTAssertEqual(back.data, big)
        XCTAssertEqual(back.status, 0)
        let slow = Task { try await ClaudeCode.output(of: URL(fileURLWithPath: "/bin/sleep"), ["30"]) }
        try await Task.sleep(for: .milliseconds(200))
        slow.cancel()
        do { _ = try await slow.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testChatGPTAndOllama() async throws {
        let args = Codex.arguments(schema: URL(fileURLWithPath: "/s.json"))
        XCTAssertTrue(args.contains("read-only") && args.contains("features.shell_tool=false") && args.contains("/s.json"))
        XCTAssertNoThrow(try Codex.answer(Data("{}".utf8), status: 0))
        XCTAssertThrowsError(try Codex.answer(Data("{}".utf8), status: 1))
        XCTAssertThrowsError(try Codex.answer(Data("hm".utf8), status: 0))
        XCTAssertNil(ClaudeCode.environment(["OPENAI_API_KEY": "k"])["OPENAI_API_KEY"], "the plan, not a key")
        // Ones that run elsewhere aren't offered as being on this Mac.
        XCTAssertEqual(Ollama.names(Data(#"{"models":[{"name":"a:1"},{"name":"b:cloud"},{"name":"c","remote_host":"https://x"},{"name":"nomic-embed-text"}]}"#.utf8)), ["a:1"])
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(Ollama.request("m", "s", "t", #"{"type":"object"}"#).httpBody)) as? [String: Any]
        XCTAssertEqual(body?["model"] as? String, "m")
        XCTAssertEqual((body?["format"] as? [String: String])?["type"], "object")
        XCTAssertEqual(try Ollama.answer(Data(#"{"message":{"content":"{}"},"done_reason":"stop"}"#.utf8), status: 200), Data("{}".utf8))
        XCTAssertThrowsError(try Ollama.answer(Data(#"{"message":{"content":"{"},"done_reason":"length"}"#.utf8), status: 200))
        XCTAssertThrowsError(try Ollama.answer(Data(), status: 404))
    }

    /// Real ChatGPT or Ollama, on made-up words. Only when asked.
    func testRealReaders() async throws {
        guard let who = ProcessInfo.processInfo.environment["RECORDER_READER"] else { throw XCTSkip("Set RECORDER_READER to claude, chatgpt or an Ollama model") }
        let w = words("So um the first rule is is sleep. I like sleep. It was, like, the best thing I ever, I ever tried, you know? People like you need it.")
        let from = Date(), run = who == "claude" ? ClaudeCode.run : who == "chatgpt" ? Codex.run : Ollama.run(model: who)
        let found = try await FillerReader.read(w, run: run) { _ in }
        print("READER", who, Date().timeIntervalSince(from), found.map { "\($0.level):" + w[$0.first...$0.last].map(\.text).joined(separator: " ") })
        let lines = Tidy.lines(w)
        let cuts = try await ClaudeCode.find("cut what is about people", in: lines, run: run) { _ in }
        print("READER cuts", cuts.count, "of", lines.count)
    }

    func testHums() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        var s = (0..<48000 * 6).map { _ in Float.random(in: -0.001...0.001) }
        func put(_ from: Double, _ to: Double, _ body: (Double) -> Double) { for i in Int(from * 48000)..<Int(to * 48000) { s[i] += Float(body(Double(i) / 48000 - from)) } }
        func voice(_ phase: Double) -> Double { 0.1 * (sin(phase) + 0.5 * sin(2 * phase) + 0.3 * sin(3 * phase)) }
        put(0.5, 1) { voice(2 * .pi * 130 * $0) }  // a word
        put(1.5, 1.9) { voice(2 * .pi * 120 * $0) }  // an um
        put(2.5, 3) { voice(2 * .pi * 140 * $0) }  // a word
        put(3.5, 3.9) { _ in Double.random(in: -0.15...0.15) }  // a breath
        put(4.2, 4.7) { voice(2 * .pi * (100 * $0 + 200 * $0 * $0)) }  // talking, up and up
        put(5.2, 5.7) { voice(2 * .pi * 130 * $0) }  // a word
        do {
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 24])
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(s.count))!
        buffer.frameLength = buffer.frameCapacity
        for i in s.indices { buffer.floatChannelData![0][i] = s[i] }
        try file.write(from: buffer)
        }  // closes it
        let said = [(0.45, 1.05), (2.45, 3.05), (5.15, 5.75)].map { Word(text: "x", start: $0, end: $1) }
        let found = try Hums.find(in: url, words: said)
        XCTAssertEqual(found.count, 1, "\(found)")
        XCTAssertEqual(found.first?.start ?? 0, 1.5, accuracy: 0.03)
        XCTAssertEqual(found.first?.end ?? 0, 1.9, accuracy: 0.03)
    }

    /// Counts, on a real recording, with the real Claude. Only when asked.
    func testRealTake() async throws {
        guard let path = ProcessInfo.processInfo.environment["RECORDER_FILLERS"] else { throw XCTSkip("Set RECORDER_FILLERS to a WAV") }
        let wav = URL(fileURLWithPath: path), w = try XCTUnwrap(Transcript.saved(for: wav)), old = Transcript.fillers(in: w)
        var from = Date()
        let hums = try Hums.find(in: wav, words: w)
        print("FILLERS words \(w.count), old \(old.count) sure \(old.filter(\.sure).count), rules \(Fillers.sure(w).count), hums \(hums.count) in \(Date().timeIntervalSince(from))")
        for h in hums.prefix(12) { print("FILLERS hum \(h.start) \(h.end - h.start)") }
        from = Date()
        let ai = Fillers.join(try await FillerReader.read(w, run: ClaudeCode.run) { _ in }, Fillers.sure(w), in: w.count)
        let dropped = old.filter { o in !ai.contains { $0.first <= o.words.lowerBound && $0.last >= o.words.lowerBound } }.count
        print("FILLERS claude", Fillers.Strength.allCases.map { s in ai.filter { $0.level <= s.rawValue }.count }, "in", Date().timeIntervalSince(from), "kept of old", dropped)
        if let out = ProcessInfo.processInfo.environment["RECORDER_FILLERS_OUT"] {
            let text = ai.map { f in "\(f.level) \(w[max(0, f.first - 4)..<f.first].map(\.text).joined(separator: " ")) [\(w[f.first...f.last].map(\.text).joined(separator: " "))] \(w[f.last + 1..<min(w.count, f.last + 5)].map(\.text).joined(separator: " ")) | \(f.reason)" }.joined(separator: "\n")
            try text.write(toFile: out, atomically: true, encoding: .utf8)
        }
    }
}
