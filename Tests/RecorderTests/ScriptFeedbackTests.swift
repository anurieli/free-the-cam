@testable import Assist
import XCTest

/// The good or bad log: what the person said about each script, kept as Markdown they can read and edit.
final class ScriptFeedbackTests: XCTestCase {
    private var file = URL(fileURLWithPath: "/")

    override func setUp() {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("ftc-feedback-\(UUID().uuidString)/_Playbook/script-feedback.md")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent())
    }

    private func rating(_ script: String, good: Bool = false, type: String = "Educational", style: String = "None", why: String = "The hook took three lines to get to the point.") -> ScriptRating {
        ScriptRating(date: "2026-12-11", good: good, type: type, style: style, length: "60 seconds", script: script, why: why)
    }

    func testSaveThenRead() throws {
        let log = ScriptFeedback(file: file)
        let one = rating("claude-paper.md")
        try log.save(one)
        XCTAssertEqual(log.all(), [one])
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("# Script feedback"))
        XCTAssertTrue(text.contains("## 2026-12-11 | Bad | Educational | None | 60 seconds\nScript: claude-paper.md\nWhy: The hook took three lines to get to the point."))
    }

    func testNewestFirst() throws {
        let log = ScriptFeedback(file: file)
        try log.save(rating("a.md"))
        try log.save(rating("b.md"))
        XCTAssertEqual(log.all().map(\.script), ["b.md", "a.md"])
    }

    func testSameScriptIsReplaced() throws {
        let log = ScriptFeedback(file: file)
        try log.save(rating("x.md", good: false))
        try log.save(rating("x.md", good: true))
        XCTAssertEqual(log.all().count, 1)
        XCTAssertTrue(log.all()[0].good)
    }

    func testWhyIsOneLine() throws {
        let log = ScriptFeedback(file: file)
        try log.save(rating("x.md", why: "a\nb"))
        XCTAssertEqual(log.all()[0].why, "a b")
    }

    func testBarInANameIsWrittenAsSlash() throws {
        let log = ScriptFeedback(file: file)
        try log.save(rating("x.md", type: "Q | A"))
        XCTAssertEqual(log.all()[0].type, "Q / A")
    }

    func testFindsAScriptByTheNameItWasSavedUnder() throws {
        let log = ScriptFeedback(file: file)
        try log.save(rating("A  Q | B.md", good: true))
        XCTAssertEqual(log.rating(forScript: "A  Q | B.md")?.good, true)
        XCTAssertNil(log.rating(forScript: "Other.md"))
    }

    func testToSendPrefersTypeAndStyle() throws {
        let log = ScriptFeedback(file: file)
        for i in 0..<8 { try log.save(rating("edu\(i).md", type: "Educational")) }
        for i in 0..<6 { try log.save(rating("story\(i).md", type: "Story")) }
        let sent = log.toSend(type: "Educational", style: "None")
        XCTAssertEqual(sent.count, 10)
        XCTAssertEqual(sent.prefix(6).map(\.type), Array(repeating: "Educational", count: 6))
        XCTAssertEqual(sent.suffix(4).map(\.type), Array(repeating: "Story", count: 4))
        XCTAssertEqual(sent.prefix(6).map(\.script), (2..<8).reversed().map { "edu\($0).md" })
        XCTAssertEqual(sent.suffix(4).map(\.script), (2..<6).reversed().map { "story\($0).md" })
    }

    func testOddFileSurvives() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Script feedback\n\nmy own note\n\n## broken heading\n".write(to: file, atomically: true, encoding: .utf8)
        let log = ScriptFeedback(file: file)
        XCTAssertTrue(log.all().isEmpty)
        try log.save(rating("x.md"))
        XCTAssertEqual(log.all().count, 1)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("my own note"))
        XCTAssertTrue(text.contains("## broken heading"))
    }

    func testUnreadableFileIsNeverOverwritten() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data([0xFF, 0xFE, 0x80, 0x81, 0x0A, 0xC3, 0x28])
        try bytes.write(to: file)
        let log = ScriptFeedback(file: file)
        XCTAssertTrue(log.all().isEmpty)
        XCTAssertThrowsError(try log.save(rating("x.md")))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    /// An editor that trims trailing spaces leaves "Why:" and "Script:" with nothing after the colon.
    func testEntryWithoutTheSpaceAfterTheColonIsRead() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Script feedback\n\n## 2026-12-11 | Good | Story | None | 60 seconds\nScript:a.md\nWhy:\n".write(to: file, atomically: true, encoding: .utf8)
        let log = ScriptFeedback(file: file)
        XCTAssertEqual(log.all(), [ScriptRating(date: "2026-12-11", good: true, type: "Story", style: "None", length: "60 seconds", script: "a.md", why: "")])
        try log.save(rating("a.md", good: false, why: "now"))
        XCTAssertEqual(log.all().count, 1)
        XCTAssertEqual(log.all().first?.why, "now")
    }

    func testNoFileIsEmpty() {
        let log = ScriptFeedback(file: file)
        XCTAssertTrue(log.all().isEmpty)
        XCTAssertTrue(log.toSend(type: "Educational", style: "None").isEmpty)
        XCTAssertEqual(ScriptFeedback.lines([]), "")
    }

    func testLines() {
        XCTAssertEqual(ScriptFeedback.lines([rating("x.md")]), "Bad (Educational, None, 60 seconds): The hook took three lines to get to the point.")
    }

    // MARK: Audience

    private func rated(_ script: String, audience: String, good: Bool = false) -> ScriptRating {
        ScriptRating(date: "2026-12-11", good: good, type: "Educational", style: "None", audience: audience, length: "60 seconds", script: script, why: "w")
    }

    func testAudienceRoundTrips() throws {
        let log = ScriptFeedback(file: file)
        let one = rated("a.md", audience: "Founders", good: true)
        try log.save(one)
        XCTAssertEqual(log.all(), [one])
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("## 2026-12-11 | Good | Educational | None | 60 seconds | Founders\nScript: a.md"))
    }

    func testNoAudienceWritesTheOldLine() throws {
        let log = ScriptFeedback(file: file)
        try log.save(rated("a.md", audience: "None"))
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("## 2026-12-11 | Bad | Educational | None | 60 seconds\nScript: a.md"))
        XCTAssertEqual(log.all().first?.audience, "None")
    }

    func testAnOldLineWithoutAnAudienceStillParsesAndIsSent() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Script feedback\n\n## 2026-12-01 | Good | Educational | None | 60 seconds\nScript: old.md\nWhy: kept\n".write(to: file, atomically: true, encoding: .utf8)
        let log = ScriptFeedback(file: file)
        XCTAssertEqual(log.all().map(\.audience), ["None"])
        XCTAssertEqual(log.toSend(type: "Educational", style: "None", audience: "Founders").map(\.script), ["old.md"])
    }

    func testTheSameAudienceIsSentFirst() throws {
        let log = ScriptFeedback(file: file)
        for i in 0..<7 { try log.save(rated("f\(i).md", audience: "Founders")) }
        for i in 0..<5 { try log.save(rated("n\(i).md", audience: "None")) }
        let sent = log.toSend(type: "Educational", style: "None", audience: "Founders")
        XCTAssertEqual(sent.prefix(6).map(\.audience), Array(repeating: "Founders", count: 6))
        XCTAssertEqual(sent.count, 10)
        XCTAssertEqual(sent.suffix(4).map(\.audience), ["None", "None", "None", "None"])
        // With no audience the others still go after the ones with none.
        XCTAssertEqual(log.toSend(type: "Educational", style: "None").prefix(5).map(\.audience), Array(repeating: "None", count: 5))
    }

    func testLinesNameTheAudience() {
        XCTAssertEqual(ScriptFeedback.lines([rated("a.md", audience: "Founders")]), "Bad (Educational, None, 60 seconds, for Founders): w")
    }
}
