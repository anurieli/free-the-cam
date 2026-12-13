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
        ((try? FileManager.default.contentsOfDirectory(atPath: log.folder.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
    }

    func testAddThenReadBackIsEqual() throws {
        let one = record("11111111-2222-3333-4444-555555555555")
        try log.add(one)
        XCTAssertEqual(log.record(one.id), one)
        XCTAssertEqual(log.all(), [one])
        XCTAssertEqual(files().count, 1)
        XCTAssertTrue(files()[0].hasSuffix("-11111111-my-title.json"), files()[0])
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

    // MARK: Everything about a run, the export, the README, learning

    private func full(_ id: String, at: TimeInterval = 1_800_000_000, type: String = "Educational", audience: String? = nil, trained: [String] = [], picked: String = "Story") -> GenerationLog.Record {
        var one = record(id, at: at)
        one.input["type"] = type
        if let audience { one.input["audience"] = audience }
        one.drafts = [
            .init(angle: "Story", title: "S", text: "story opening\nmore", user: "U1", seconds: 1),
            .init(angle: "Cost", title: "C", text: "## Heading\n\ncost opening", user: "U2", seconds: 2),
            .init(angle: "Claim", title: "L", text: "claim opening", user: "U3", seconds: 3),
        ]
        one.picked = picked
        one.trained = trained.enumerated().map { i, text in
            .init(at: Date(timeIntervalSince1970: at + Double(i)), final: text, changed: true, removed: [], added: [], why: "w")
        }
        return one
    }

    func testEveryNewFieldRoundTrips() throws {
        var one = full("11111111-2222-3333-4444-555555555555", trained: ["F"])
        one.failed = [.init(angle: "Rest", message: "boom", seconds: 4)]
        one.rest = .init(text: "REST", seconds: 5)
        one.app = "1.45 (56)"
        try log.add(one)
        XCTAssertEqual(log.record(one.id), one)
    }

    func testTheAppVersionIsAsGivenAndTestsSayTest() throws {
        XCTAssertEqual(GenerationLog.appVersion, "test")
        var own = record("bbbbbbbb-0000-0000-0000-000000000000")
        own.app = "1.2 (3)"
        try log.add(own)
        XCTAssertEqual(log.record(own.id)?.app, "1.2 (3)")
    }

    func testARecordFromBeforeThreeVersionsDecodesAndIsFoundByContent() throws {
        let json = """
        {"version":1,"id":"99999999-0000-0000-0000-000000000000","kind":"script","at":"2027-01-15T08:00:00Z","input":{"about":"old"},"pulled":[],
         "sent":{"system":"S","text":"T","reader":"plan"},"output":{"title":"Old","file":"Old.md","text":"x\\n","seconds":2},"feedback":[]}
        """
        try FileManager.default.createDirectory(at: log.folder, withIntermediateDirectories: true)
        // An old style name, with no title in it.
        try Data(json.utf8).write(to: log.folder.appendingPathComponent("2027-01-15-080000-99999999.json"))
        let old = try XCTUnwrap(log.record("99999999-0000-0000-0000-000000000000"))
        XCTAssertNil(old.drafts)
        XCTAssertNil(old.picked)
        XCTAssertNil(old.rest)
        XCTAssertNil(old.trained)
        XCTAssertNil(old.failed)
        XCTAssertNil(old.app)
        XCTAssertEqual(old.version, 1)
        // A name that is only a guess is no matter: a new rating goes to the same file.
        try log.rate(old.id, .init(at: Date(), good: true, why: "", edited: nil))
        XCTAssertEqual(files().count, 1)
        XCTAssertEqual(log.record(old.id)?.feedback.count, 1)
    }

    func testNewFilesAreNamedByTimeIdAndATitleSlug() throws {
        var one = record("11111111-2222-3333-4444-555555555555")
        one.output.title = "Why I Stopped Using Notion, Fast!"
        try log.add(one)
        XCTAssertTrue(files()[0].hasSuffix("-11111111-why-i-stopped-using-notion-fast.json"), files()[0])
        // Three versions and no pick yet: the first version's title.
        var drafted = full("22222222-2222-3333-4444-555555555555", at: 1_800_000_100)
        drafted.output.title = ""
        try log.add(drafted)
        XCTAssertTrue(files().contains { $0.hasSuffix("-22222222-s.json") }, "\(files())")
        // No title at all: no slug.
        var bare = record("33333333-2222-3333-4444-555555555555", at: 1_800_000_200)
        bare.output.title = ""
        try log.add(bare)
        XCTAssertTrue(files().contains { $0.hasSuffix("-33333333.json") })
        XCTAssertEqual(GenerationLog.slug("  Ünïcode & Co: 100% \u{2014} done  "), "n-code-co-100-done")
        XCTAssertEqual(GenerationLog.slug(String(repeating: "a", count: 90)).count, 40)
        XCTAssertEqual(GenerationLog.slug("!!!"), "")
    }

    func testTheReadmeIsWrittenOnceAndNeverOverwritten() throws {
        let readme = log.folder.appendingPathComponent("README.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: readme.path))
        try log.add(record())
        XCTAssertEqual(try String(contentsOf: readme, encoding: .utf8), GenerationLog.readme)
        try Data("MINE".utf8).write(to: readme)
        try log.add(record(at: 1_800_000_100))
        XCTAssertEqual(try String(contentsOf: readme, encoding: .utf8), "MINE")
        // It is not a record, and the log reads past it.
        XCTAssertEqual(log.all().count, 2)
        XCTAssertFalse(GenerationLog.readme.contains("\u{2014}"))
        for field in ["drafts", "failed", "picked", "rest", "trained", "feedback", "app", "Export Training Data"] {
            XCTAssertTrue(GenerationLog.readme.contains(field), field)
        }
    }

    func testPickFailAndTrainRewriteOnlyTheirOwnFile() throws {
        let one = full("11111111-2222-3333-4444-555555555555", picked: "Story")
        try log.add(one)
        try log.pick(one.id, angle: "Cost", output: .init(title: "T", file: "T.md", text: "t\n", seconds: 2), rest: .init(text: "R", seconds: 1))
        try log.fail(one.id, .init(angle: "Rest", message: "m", seconds: 1))
        try log.fail(one.id, .init(angle: "Rest", message: "n", seconds: 1))
        let t = GenerationLog.Trained(at: Date(timeIntervalSince1970: 1_800_000_500), final: "f", changed: false, removed: [], added: [], why: "")
        try log.train(one.id, t)
        try log.train(one.id, t)
        let back = try XCTUnwrap(log.record(one.id))
        XCTAssertEqual(back.picked, "Cost")
        XCTAssertEqual(back.output.file, "T.md")
        XCTAssertEqual(back.rest?.text, "R")
        XCTAssertEqual(back.failed?.map(\.message), ["m", "n"])
        XCTAssertEqual(back.trained?.count, 2)
        XCTAssertEqual(files().count, 1)
        XCTAssertThrowsError(try log.train("missing", t))
    }

    func testTheLineDiffIgnoresEmptyLinesAndOuterSpaces() {
        let d = GenerationLog.Trained.diff(from: "one\n\ntwo\nthree\nthree\n", to: "  one \nthree\nfour\n\nfive\n")
        XCTAssertEqual(d.removed, ["two", "three"])
        XCTAssertEqual(d.added, ["four", "five"])
        let same = GenerationLog.Trained.diff(from: "a\nb\n", to: "a\n\nb")
        XCTAssertEqual(same.removed, [])
        XCTAssertEqual(same.added, [])
    }

    func testExportIsOneLineForEachRunOldestFirstAndLeavesTheOriginals() throws {
        XCTAssertEqual(log.exportLines(), "")
        let late = full("22222222-2222-3333-4444-555555555555", at: 1_800_000_500, trained: ["F2"])
        let early = record("11111111-2222-3333-4444-555555555555", at: 1_800_000_000, about: "with \"quotes\" and / slashes\nand a new line")
        try log.add(late)
        try log.add(early)
        let before = try files().map { try Data(contentsOf: log.folder.appendingPathComponent($0)) }
        let text = log.exportLines()
        XCTAssertTrue(text.hasSuffix("\n"))
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        XCTAssertEqual(lines.count, 2)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try lines.map { try decoder.decode(GenerationLog.Record.self, from: Data($0.utf8)) }
        XCTAssertEqual(back.map(\.id), [early.id, late.id])
        XCTAssertEqual(back[1].trained?.first?.final, "F2")
        XCTAssertEqual(back[0].input["about"], "with \"quotes\" and / slashes\nand a new line")
        XCTAssertEqual(try files().map { try Data(contentsOf: log.folder.appendingPathComponent($0)) }, before)
    }

    func testTheExportFileName() {
        XCTAssertEqual(GenerationLog.exportName(Date(timeIntervalSince1970: 1_800_000_000)), "free-the-cam-training-2027-01-15.jsonl")
    }

    func testExamplesPreferTheSameTypeThenTheSameAudienceThenTheNewest() throws {
        try log.add(full("00000001-0000-0000-0000-000000000000", at: 1_800_000_001, type: "Story", audience: "Founders", trained: ["story founders"]))
        try log.add(full("00000002-0000-0000-0000-000000000000", at: 1_800_000_002, type: "Educational", audience: "Teachers", trained: ["edu teachers"]))
        try log.add(full("00000003-0000-0000-0000-000000000000", at: 1_800_000_003, type: "Educational", audience: "Founders", trained: ["edu founders"]))
        try log.add(full("00000004-0000-0000-0000-000000000000", at: 1_800_000_004, type: "Story", trained: ["story none"]))
        try log.add(record("00000005-0000-0000-0000-000000000000", at: 1_800_000_005))
        let picked = log.examples(type: "Educational", audience: "Founders", limit: 2)
        // Best two: edu founders, then edu teachers. Oldest first in the prompt.
        XCTAssertEqual(picked.map(\.final), ["edu teachers", "edu founders"])
        XCTAssertEqual(log.examples(type: "Story", audience: "None", limit: 3).map(\.final), ["story founders", "edu founders", "story none"])
        // Nothing trained for a type still gives the others.
        XCTAssertEqual(log.examples(type: "Nothing", audience: "None").count, 3)
        XCTAssertEqual(log.examples(type: "x", audience: "None", limit: 3).count, 3)
    }

    func testAnExampleIsTheLastTrainedFinalAndTheFirstLinesPassedOver() throws {
        try log.add(full("00000001-0000-0000-0000-000000000000", trained: ["first final", "last final"], picked: "Story"))
        let one = try XCTUnwrap(log.examples(type: "Educational", audience: "None").first)
        XCTAssertEqual(one.final, "last final")
        // Not the picked one, and a heading is skipped.
        XCTAssertEqual(one.passedOver, ["cost opening", "claim opening"])
    }

    func testExamplesAreCappedAndOlderOnesGoFirst() throws {
        for i in 1...3 {
            var one = full("0000000\(i)-0000-0000-0000-000000000000", at: 1_800_000_000 + Double(i), trained: [String(repeating: "\(i)", count: 5_000)])
            one.drafts = nil
            try log.add(one)
        }
        let kept = log.examples(type: "Educational", audience: "None")
        XCTAssertEqual(kept.map { String($0.final.first!) }, ["2", "3"])
        XCTAssertLessThanOrEqual(kept.reduce(0) { $0 + $1.final.count }, 12_000)
        // One alone that is still too long is cut to fit, not dropped.
        let cut = log.examples(type: "Educational", audience: "None", cap: 4_000)
        XCTAssertEqual(cut.count, 1)
        XCTAssertEqual(cut.first?.final, String(repeating: "3", count: 4_000))
        XCTAssertEqual(cut.first?.passedOver, [])
        XCTAssertEqual(GenerationLog(folder: dir.appendingPathComponent("none")).examples(type: "a", audience: "b"), [])
    }

    func testARecordIsFoundByTheIdInItsFileNameAmongMany() throws {
        for i in 0..<30 {
            try log.add(record(String(format: "%08d-0000-0000-0000-000000000000", i), at: 1_800_000_000 + Double(i)))
        }
        let target = "00000017-0000-0000-0000-000000000000"
        let before = try files().map { ($0, try Data(contentsOf: log.folder.appendingPathComponent($0))) }
        XCTAssertEqual(log.record(target)?.id, target)
        let t = GenerationLog.Trained(at: Date(timeIntervalSince1970: 1_800_001_000), final: "f", changed: false, removed: [], added: [], why: "")
        try log.train(target, t)
        let after = try files().map { ($0, try Data(contentsOf: log.folder.appendingPathComponent($0))) }
        XCTAssertEqual(after.filter { name, data in before.first { $0.0 == name }?.1 != data }.map(\.0).count, 1)
        XCTAssertEqual(log.record(target)?.trained?.count, 1)
        XCTAssertNil(log.record("00000099-0000-0000-0000-000000000000"))
    }

    func testARecordWithAnOldStyleNameIsStillFoundAndChanged() throws {
        let json = """
        {"version":1,"id":"99999999-0000-0000-0000-000000000000","kind":"script","at":"2027-01-15T08:00:00Z","input":{"about":"old"},"pulled":[],
         "sent":{"system":"S","text":"T","reader":"plan"},"output":{"title":"Old","file":"Old.md","text":"x\\n","seconds":2},"feedback":[]}
        """
        try FileManager.default.createDirectory(at: log.folder, withIntermediateDirectories: true)
        // A name with no id in it at all.
        try Data(json.utf8).write(to: log.folder.appendingPathComponent("legacy.json"))
        try log.add(record("11111111-2222-3333-4444-555555555555"))
        XCTAssertEqual(log.record("99999999-0000-0000-0000-000000000000")?.output.title, "Old")
        try log.train("99999999-0000-0000-0000-000000000000", .init(at: Date(), final: "f", changed: true, removed: [], added: [], why: "w"))
        XCTAssertEqual(log.record("99999999-0000-0000-0000-000000000000")?.trained?.count, 1)
        XCTAssertEqual(files().count, 2)
    }

    func testExamplesSkipTheBigSentTextAndAnUntrainedFile() throws {
        var big = full("00000001-0000-0000-0000-000000000000", trained: ["kept"])
        big.sent.system = String(repeating: "s", count: 300_000)
        try log.add(big)
        try log.add(record("00000002-0000-0000-0000-000000000000"))
        XCTAssertEqual(log.examples(type: "Educational", audience: "None").map(\.final), ["kept"])
    }

    func testAFailureKeepsTheTextItSent() throws {
        let one = record()
        try log.add(one)
        try log.fail(one.id, .init(angle: "Rest", message: "m", seconds: 1, text: "SENT"))
        XCTAssertEqual(log.record(one.id)?.failed?.first?.text, "SENT")
    }
}
