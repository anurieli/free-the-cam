@testable import Assist
import XCTest

/// The generation log: one file for each generation, only ever added to. Every folder here is in the temp directory.
final class GenerationLogTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private var log: GenerationLog { GenerationLog(folder: dir.appendingPathComponent("Generations")) }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ftc-log-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func record(_ id: String = UUID().uuidString, at: TimeInterval = 1_800_000_000, about: String = "notes") -> GenerationLog.Record {
        GenerationLog.Record(
            id: id, kind: "script", at: Date(timeIntervalSince1970: at), again: nil,
            input: ["about": about, "type": "Educational", "seconds": "60"],
            pulled: [.init(role: "type", name: "Educational", characters: 12)],
            sent: .init(system: "SYSTEM", text: "TEXT", reader: "plan"),
            output: .init(title: "My Title", file: "My Title.md", text: "a\n", seconds: 3.5),
            feedback: [])
    }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: log.folder.path)) ?? []).sorted()
    }

    func testAddThenReadBackIsEqual() throws {
        let one = record("11111111-2222-3333-4444-555555555555")
        try log.add(one)
        XCTAssertEqual(log.record(one.id), one)
        XCTAssertEqual(log.all(), [one])
        XCTAssertEqual(files().count, 1)
        XCTAssertTrue(files()[0].hasSuffix("-11111111.json"), files()[0])
    }

    func testTheFolderIsMadeOnFirstWrite() throws {
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.folder.path))
        XCTAssertEqual(log.all(), [])
        XCTAssertNil(log.record("nope"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.folder.path))
        try log.add(record())
        XCTAssertTrue(FileManager.default.fileExists(atPath: log.folder.path))
    }

    func testAllIsOldestFirstAndSkipsAJunkFileWithoutTouchingIt() throws {
        let late = record(at: 1_800_000_500, about: "late"), early = record(at: 1_800_000_000, about: "early")
        try log.add(late)
        try log.add(early)
        let junk = log.folder.appendingPathComponent("0000-junk.json")
        try Data("not json".utf8).write(to: junk)
        XCTAssertEqual(log.all().map { $0.input["about"] }, ["early", "late"])
        XCTAssertEqual(try String(contentsOf: junk, encoding: .utf8), "not json")
        XCTAssertEqual(files().count, 3)
    }

    func testAddNeverOverwrites() throws {
        let one = record("aaaaaaaa-0000-0000-0000-000000000000")
        try log.add(one)
        var changed = one
        changed.input["about"] = "other"
        XCTAssertThrowsError(try log.add(changed))
        XCTAssertEqual(log.record(one.id)?.input["about"], "notes")
        XCTAssertEqual(files().count, 1)
    }

    func testRateAppendsAndKeepsEarlierFeedback() throws {
        let one = record()
        try log.add(one)
        let first = GenerationLog.Feedback(at: Date(timeIntervalSince1970: 1_800_000_100), good: false, why: "slow", edited: nil)
        let second = GenerationLog.Feedback(at: Date(timeIntervalSince1970: 1_800_000_200), good: true, why: "fixed", edited: "b\n")
        try log.rate(one.id, first)
        try log.rate(one.id, second)
        XCTAssertEqual(log.record(one.id)?.feedback, [first, second])
        XCTAssertEqual(log.record(one.id)?.input, one.input)
        XCTAssertEqual(files().count, 1)
    }

    func testRateWithAnUnknownIdThrows() throws {
        try log.add(record())
        XCTAssertThrowsError(try log.rate("missing", .init(at: Date(), good: true, why: "", edited: nil)))
        XCTAssertEqual(log.all().first?.feedback, [])
    }

    func testTheFileIsPrettyPrintedWithReadableDates() throws {
        try log.add(record())
        let text = try String(contentsOf: log.folder.appendingPathComponent(files()[0]), encoding: .utf8)
        XCTAssertTrue(text.contains("\n  \"id\""), "pretty printed")
        XCTAssertTrue(text.contains("2027-01-15T"), "ISO 8601 dates")
    }

    func testTheAudienceKeyRoundTripsAndOldRecordsStillDecode() throws {
        var with = record("11111111-2222-3333-4444-555555555555")
        with.input["audience"] = "Founders"
        try log.add(with)
        XCTAssertEqual(log.record(with.id)?.input["audience"], "Founders")
        XCTAssertEqual(with.version, 1)
        // A record from before audiences has no key and reads as it was written.
        let old = record("66666666-7777-8888-9999-000000000000", at: 1_800_000_100)
        try log.add(old)
        XCTAssertNil(log.record(old.id)?.input["audience"])
        XCTAssertEqual(log.record(old.id), old)
    }
}
