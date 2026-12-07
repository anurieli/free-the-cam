import XCTest
@testable import Assist
import Document
@testable import Editing
@testable import Recorder

final class TidyTests: XCTestCase {
    private func lines(_ text: String) -> [Tidy.Line] { Tidy.lines(RepeatsTests.words(text)) }

    func testLines() {
        XCTAssertEqual(lines("One two. Three / four? Five").map(\.text), ["One two.", "Three", "four?", "Five"])
        XCTAssertEqual(lines(Array(repeating: "word", count: 95).joined(separator: " ")).map { $0.text.split(separator: " ").count }, [40, 40, 15])
        XCTAssertEqual(Tidy.lines([]), [])
        let all = lines("A b. C d. E f.")
        XCTAssertEqual(Tidy.chunks(all, limit: 26), [0..<2, 2..<3])
        XCTAssertEqual(Tidy.chunks(all, limit: 1), [0..<1, 1..<2, 2..<3])
        XCTAssertEqual(Tidy.chunks([], limit: 9), [])
        XCTAssertEqual(Tidy.numbered(all, 1..<3), "1: C d.\n2: E f.")
    }

    func testPicks() {
        let all = lines("A b. C d. E f. G h.")
        let made = Tidy.suggestions([.init(first: 2, last: 3, reason: " Ramble "), .init(first: 3, last: 3, reason: "x"), .init(first: 0, last: 9, reason: "x"), .init(first: -1, last: 0, reason: "x"), .init(first: 1, last: 0, reason: "x"), .init(first: 0, last: 0, reason: "")], of: all)
        XCTAssertEqual(made.map(\.hint.reason), ["Suggested", "Ramble"])
        XCTAssertEqual(made[1].range.start, all[2].start)
        XCTAssertEqual(made[1].range.end, all[3].end)
        XCTAssertEqual(Tidy.runs([4, 1, 2], reason: "r"), [.init(first: 1, last: 2, reason: "r"), .init(first: 4, last: 4, reason: "r")])
        XCTAssertEqual(Tidy.join(made, made), made)
    }

    func testSlips() {
        XCTAssertEqual(Tidy.slips(lines("Wait, let me start over. / The plan is good. / Um, so. / And the third... / The third rule is sleep. / I told them I was sorry about the dog and we moved on with it.")).map(\.first), [0, 2, 3])
    }

    func testWishes() {
        XCTAssertEqual(Tidy.Wish("  "), .tidy)
        XCTAssertEqual(Tidy.Wish("Cut everything about my dog."), .cut("my dog"))
        XCTAssertEqual(Tidy.Wish("please remove the part where I talk about pricing"), .cut("pricing"))
        XCTAssertEqual(Tidy.Wish("keep only the 8 rules"), .keep("the 8 rules"))
        XCTAssertEqual(Tidy.Wish("banks"), .cut("banks"))
    }

    func testThisMac() async throws {
        let all = lines("I have a dog. / He barks. / Sleep more. / Is this camera on?")
        func find(_ wish: Tidy.Wish, _ answer: @escaping OnThisMac.Answer) async throws -> OnThisMac.Found { try await OnThisMac.find(wish, in: all, ask: answer) { _ in } }
        let dog = try await find(.cut("my dog")) { _, q in q.contains("the speaker's dog") && (q.contains("a dog") || q.contains("barks")) }
        XCTAssertEqual(dog.picks, [.init(first: 0, last: 1, reason: "About my dog")])
        // What it can't read stays in.
        let sleep = try await find(.keep("sleep")) { _, q in if q.contains("barks") { throw Trouble("?") }; return q.contains("Sleep more") }
        XCTAssertEqual(sleep.picks.map(\.first), [0, 3])
        XCTAssertEqual(sleep.missed, 1)
        let tidy = try await find(.tidy) { _, q in q.contains("camera on") }
        XCTAssertEqual(tidy.picks, [.init(first: 3, last: 3, reason: "About the filming")])
        do { _ = try await find(.keep("cats")) { _, _ in false }; XCTFail() } catch { XCTAssertTrue(error is Trouble) }
        do { _ = try await find(.tidy) { _, _ in throw Trouble("?") }; XCTFail() } catch { XCTAssertTrue(error is Trouble) }
    }

    func testClaude() async throws {
        let all = lines("A b. C d. E f.")
        let request = try Claude.request(all, 0..<3, wish: "cut C", key: "k")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertFalse(String(decoding: request.httpBody!, as: UTF8.self).contains("\"k\""))
        let message = try XCTUnwrap((body["messages"] as? [[String: Any]])?.first?["content"] as? String)
        XCTAssertTrue(message.contains("1: C d.") && message.contains("cut C"))

        func reply(_ text: String, stop: String = "end_turn") -> Data {
            try! JSONSerialization.data(withJSONObject: ["content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]], "stop_reason": stop])
        }
        let good = reply(#"{"cuts":[{"first":1,"last":1,"reason":"Asked for"}]}"#)
        XCTAssertEqual(try Claude.picks(good, status: 200), [.init(first: 1, last: 1, reason: "Asked for")])
        for (data, status) in [(good, 401), (good, 429), (good, 529), (Data("{\"error\":{\"message\":\"No credit\"}}".utf8), 400), (reply("hm"), 200), (reply("", stop: "refusal"), 200), (reply("", stop: "max_tokens"), 200), (Data(), 200)] {
            XCTAssertThrowsError(try Claude.picks(data, status: status)) { XCTAssertTrue($0 is Trouble) }
        }
        // Each part may only pick from what it was given.
        let found = try await Claude.find("", in: all, key: "k", limit: 1, send: { _ in (good, 200) }) { _ in }
        XCTAssertEqual(found.count, 1)
    }

    /// Apple's own model, on a script with known answers. Slow, and the Mac has to have it, so only when asked.
    func testRealModel() async throws {
        guard ProcessInfo.processInfo.environment["RECORDER_AI"] != nil, OnThisMac.problem == nil else { throw XCTSkip("Set RECORDER_AI to ask Apple's model") }
        let all = lines("The first rule is to sleep eight hours. / My dog barks at the mailman every morning. / The second rule is to drink water. / Okay, is this camera on? / My dog also loves the beach. / The third rule is to walk outside.")
        let dog = try await OnThisMac.find(.init("cut everything about my dog"), in: all, ask: OnThisMac.ask) { _ in }
        XCTAssertEqual(dog.picks.map(\.first), [1, 4])
        let tidy = try await OnThisMac.find(.tidy, in: all, ask: OnThisMac.ask) { _ in }
        XCTAssertEqual(tidy.picks.map(\.first), [3])
    }
}
