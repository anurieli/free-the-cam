@testable import Assist
@testable import Document
import XCTest

/// The one Training folder: where it is, moving the old places into it, export, clear and its README.
/// Everything is in a temporary folder: never the person's own folders, never their Trash, no sound.
final class TrainingFolderTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private let fm = FileManager.default
    private var training: TrainingFolder { TrainingFolder(root: dir.appendingPathComponent("Training")) }
    private var old: TrainingFolder.Old {
        .init(generations: dir.appendingPathComponent("old/Generations"),
              ratings: [dir.appendingPathComponent("old/Recorder/script-feedback.md"), dir.appendingPathComponent("old/library/_Playbook/script-feedback.md")],
              learning: dir.appendingPathComponent("old/Logs/learning.jsonl"),
              roomFeedback: dir.appendingPathComponent("old/Room feedback"))
    }

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("ftc-training-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: dir) }

    private func write(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
    private func names(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }

    private func entry(_ date: String, _ script: String, good: Bool = true, why: String = "ok") -> String {
        "## \(date) | \(good ? "Good" : "Bad") | Story | None | 60 seconds\nScript: \(script)\nWhy: \(why)\n"
    }

    @discardableResult private func migrate(_ t: TrainingFolder? = nil) -> [String] {
        (t ?? training).migrate(from: old, mergeRatings: ScriptFeedback.merge)
    }

    // MARK: Where

    func testTestsNeverUseTheRealFolder() {
        XCTAssertTrue(TrainingFolder.standard.root.path.hasPrefix(fm.temporaryDirectory.path))
        for url in [GenerationLog.standard.folder, ScriptFeedback.url, Learning.url] {
            XCTAssertTrue(url.path.hasPrefix(TrainingFolder.standard.root.path), url.path)
        }
        XCTAssertEqual(GenerationLog.standard.folder, TrainingFolder.standard.runs)
        XCTAssertEqual(ScriptFeedback.url, TrainingFolder.standard.ratings)
        XCTAssertEqual(Learning.url, TrainingFolder.standard.learning)
    }

    func testTheLayout() {
        let t = training
        XCTAssertEqual(t.runs.path, t.root.path + "/scripts/runs")
        XCTAssertEqual(t.ratings.path, t.root.path + "/scripts/ratings.md")
        XCTAssertEqual(t.learning.path, t.root.path + "/clean-up/learning.jsonl")
        XCTAssertEqual(t.older.path, t.root.path + "/clean-up/older.jsonl")
        XCTAssertEqual(t.frameExpansion.path, t.root.path + "/frame-expansion")
    }

    // MARK: README

    func testTheReadmeIsWrittenAndRewrittenWhenItDiffers() throws {
        let t = training
        XCTAssertFalse(exists(t.readme))
        t.writeReadme()
        XCTAssertEqual(read(t.readme), TrainingFolder.readmeText)
        try write("MINE", t.readme)
        t.writeReadme()
        XCTAssertEqual(read(t.readme), TrainingFolder.readmeText, "the app owns it")
        XCTAssertFalse(TrainingFolder.readmeText.contains("\u{2014}"))
        XCTAssertFalse(TrainingFolder.readmeText.contains("\u{2013}"))
        for word in ["scripts/runs/", "scripts/ratings.md", "clean-up/learning.jsonl", "older.jsonl", "frame-expansion/", "drafts", "trained", "feedback", "key", "feedback.json", "never sent"] {
            XCTAssertTrue(TrainingFolder.readmeText.contains(word), word)
        }
    }

    // MARK: Migration

    func testNothingToMoveDoesNothingButTheReadme() {
        XCTAssertEqual(migrate(), [])
        XCTAssertEqual(names(training.root), ["README.md"])
        XCTAssertEqual(migrate(), [])
        XCTAssertEqual(names(training.root), ["README.md"])
    }

    func testRunsMoveWithTheirNamesAndAClashKeepsBoth() throws {
        let t = training
        try write("{\"a\":1}", old.generations.appendingPathComponent("2026-12-12-101500-1a2b3c4d-x.json"))
        try write("{\"b\":2}", old.generations.appendingPathComponent("2026-12-12-111500-5e6f7a8b.json"))
        try write("readme", old.generations.appendingPathComponent("README.md"))
        try write("{\"c\":3}", t.runs.appendingPathComponent("2026-12-12-101500-1a2b3c4d-x.json"))
        migrate()
        XCTAssertEqual(names(t.runs), ["2026-12-12-101500-1a2b3c4d-x 2.json", "2026-12-12-101500-1a2b3c4d-x.json", "2026-12-12-111500-5e6f7a8b.json"])
        XCTAssertEqual(read(t.runs.appendingPathComponent("2026-12-12-101500-1a2b3c4d-x.json")), "{\"c\":3}")
        XCTAssertEqual(read(t.runs.appendingPathComponent("2026-12-12-101500-1a2b3c4d-x 2.json")), "{\"a\":1}")
        XCTAssertFalse(exists(old.generations), "the empty folder and its README go")
    }

    func testARunThatCannotBeMovedStaysAndTheRestMove() throws {
        let t = training
        try write("{}", old.generations.appendingPathComponent("a.json"))
        try write("{}", old.generations.appendingPathComponent("b.json"))
        try write("not a folder", t.root.appendingPathComponent("scripts"))
        let failed = migrate()
        XCTAssertFalse(failed.isEmpty)
        XCTAssertEqual(names(old.generations), ["a.json", "b.json"], "nothing is lost")
        // Fixed, the next launch moves them.
        try fm.removeItem(at: t.scripts)
        XCTAssertEqual(migrate(), [])
        XCTAssertEqual(names(t.runs), ["a.json", "b.json"])
        XCTAssertFalse(exists(old.generations))
    }

    func testRatingsFromAllThreePlacesMergeWithoutDuplicatesNewestFirst() throws {
        let t = training
        let same = entry("2026-12-10", "a.md")
        try write("# Script feedback\n\n" + entry("2026-12-12", "c.md") + "\n" + same, t.ratings)
        try write("# Script feedback\n\n" + same + "\n" + entry("2026-12-11", "b.md", good: false, why: "slow"), old.ratings[0])
        try write("# Script feedback\n\n" + entry("2026-12-13", "d.md") + "\n" + same + "\nMy own note\n", old.ratings[1])
        XCTAssertEqual(migrate(), [])
        let all = ScriptFeedback(file: t.ratings).all()
        XCTAssertEqual(all.map(\.script), ["d.md", "c.md", "b.md", "a.md"])
        let text = try XCTUnwrap(read(t.ratings))
        XCTAssertEqual(text.components(separatedBy: "Script: a.md").count - 1, 1)
        XCTAssertTrue(text.hasPrefix("# Script feedback"))
        XCTAssertTrue(text.contains("## Kept from \(old.ratings[1].path)"), "text that is not an entry is not lost")
        XCTAssertTrue(text.contains("My own note"))
        XCTAssertFalse(exists(old.ratings[0]))
        XCTAssertFalse(exists(old.ratings[1]))
    }

    func testRatingsWithNoFileYetAndAMissingLibraryFile() throws {
        let t = training
        try write("# Script feedback\n\n" + entry("2026-12-11", "b.md"), old.ratings[0])
        XCTAssertEqual(migrate(), [])
        XCTAssertEqual(ScriptFeedback(file: t.ratings).all().map(\.script), ["b.md"])
        XCTAssertFalse(exists(old.ratings[0]))
    }

    func testAnUnreadableRatingsFileStaysAndIsTriedAgain() throws {
        let t = training
        try write("# Script feedback\n\n" + entry("2026-12-11", "b.md"), old.ratings[0])
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: old.ratings[0].path)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: old.ratings[0].path) }
        XCTAssertFalse(migrate().isEmpty)
        XCTAssertTrue(exists(old.ratings[0]))
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: old.ratings[0].path)
        XCTAssertEqual(migrate(), [])
        XCTAssertEqual(ScriptFeedback(file: t.ratings).all().map(\.script), ["b.md"])
        XCTAssertFalse(exists(old.ratings[0]))
    }

    func testMergingTwiceChangesNothing() throws {
        let t = training
        try write("# Script feedback\n\n" + entry("2026-12-11", "b.md") + "\nA note\n", old.ratings[0])
        let copy = dir.appendingPathComponent("copy.md")
        try fm.copyItem(at: old.ratings[0], to: copy)
        try ScriptFeedback.merge(old: old.ratings[0], into: t.ratings)
        let once = read(t.ratings)
        try ScriptFeedback.merge(old: copy, into: t.ratings)
        XCTAssertEqual(read(t.ratings), once)
    }

    func testLearningMovesAndAppendsBeforeTheNewOnes() throws {
        let t = training
        try write("{\"n\":1}\n{\"n\":2}\n", old.learning)
        migrate()
        XCTAssertEqual(read(t.learning), "{\"n\":1}\n{\"n\":2}\n")
        XCTAssertFalse(exists(old.learning))
        // Both there: the old lines are older, so they go first.
        try write("{\"n\":0}", old.learning)
        migrate()
        XCTAssertEqual(read(t.learning), "{\"n\":0}\n{\"n\":1}\n{\"n\":2}\n")
        XCTAssertFalse(exists(old.learning))
    }

    func testLearningRetryNeverDuplicatesLines() throws {
        let t = training
        try write("{\"n\":1}\n{\"n\":2}\n", old.learning)
        try write("{\"n\":2}\n{\"n\":3}\n", t.learning)
        migrate()
        XCTAssertEqual(read(t.learning), "{\"n\":1}\n{\"n\":2}\n{\"n\":3}\n")
        // The old file could not be removed last time: it is there again.
        try write("{\"n\":1}\n{\"n\":2}\n", old.learning)
        migrate()
        XCTAssertEqual(read(t.learning), "{\"n\":1}\n{\"n\":2}\n{\"n\":3}\n")
    }

    func testKeptTextKeepsItsParagraphBreaks() throws {
        let t = training
        try write("# Script feedback\n\n" + entry("2026-12-11", "b.md") + "\nFirst paragraph.\n\nSecond paragraph.\n\n\n", old.ratings[0])
        migrate()
        let text = try XCTUnwrap(read(t.ratings))
        XCTAssertTrue(text.contains("First paragraph.\n\nSecond paragraph.\n"))
        XCTAssertFalse(text.contains("Second paragraph.\n\n\n"))
    }

    func testExportIntoTheTrainingFolderIsRefused() throws {
        let t = training
        try write("{}", t.runs.appendingPathComponent("a.json"))
        for place in [t.root, t.runs, t.root.appendingPathComponent("../Training")] {
            XCTAssertThrowsError(try t.export(to: place, runsLines: ""))
        }
        XCTAssertEqual(names(t.root), ["scripts"], "nothing was copied into it")
        // A folder that only starts with the same name is fine.
        let beside = dir.appendingPathComponent("Training copy")
        try fm.createDirectory(at: beside, withIntermediateDirectories: true)
        XCTAssertNoThrow(try t.export(to: beside, runsLines: ""))
    }

    func testRoomFeedbackFoldersMoveAndAClashKeepsBoth() throws {
        let t = training
        try write("{\"x\":1}", old.roomFeedback.appendingPathComponent("2026-12-13 10.00.00 Office/feedback.json"))
        try write("room", old.roomFeedback.appendingPathComponent("2026-12-13 10.00.00 Office/room.png"))
        try write("{\"x\":2}", old.roomFeedback.appendingPathComponent("2026-12-13 11.00.00 Den/feedback.json"))
        try write("{\"x\":3}", t.frameExpansion.appendingPathComponent("2026-12-13 10.00.00 Office/feedback.json"))
        migrate()
        XCTAssertEqual(names(t.frameExpansion), ["2026-12-13 10.00.00 Office", "2026-12-13 10.00.00 Office 2", "2026-12-13 11.00.00 Den"])
        XCTAssertEqual(read(t.frameExpansion.appendingPathComponent("2026-12-13 10.00.00 Office 2/room.png")), "room")
        XCTAssertEqual(read(t.frameExpansion.appendingPathComponent("2026-12-13 10.00.00 Office/feedback.json")), "{\"x\":3}")
        XCTAssertFalse(exists(old.roomFeedback))
    }

    func testAllFourKindsThenASecondRunDoesNothing() throws {
        let t = training
        try write("{}", old.generations.appendingPathComponent("a.json"))
        try write("# Script feedback\n\n" + entry("2026-12-11", "b.md"), old.ratings[0])
        try write("{\"n\":1}\n", old.learning)
        try write("{}", old.roomFeedback.appendingPathComponent("2026-12-13 10.00.00 Office/feedback.json"))
        XCTAssertEqual(migrate(), [])
        XCTAssertEqual(names(t.root), ["README.md", "clean-up", "frame-expansion", "scripts"])
        func snapshot() -> [String] {
            (fm.enumerator(atPath: t.root.path)?.allObjects as? [String] ?? []).sorted().map { $0 + ":" + (read(t.root.appendingPathComponent($0)) ?? "") }
        }
        let before = snapshot()
        XCTAssertEqual(migrate(), [])
        XCTAssertEqual(snapshot(), before)
        for gone in [old.generations, old.ratings[0], old.learning, old.roomFeedback] { XCTAssertFalse(exists(gone)) }
    }

    func testMigrationOutsideTheTrashRemovesNothingItCannotRestore() throws {
        // The old ratings file goes through `trash`, which the app points at the macOS Trash.
        var trashed: [URL] = []
        let box = Box()
        let t = TrainingFolder(root: dir.appendingPathComponent("Training"), trash: { box.add($0) })
        try write("# Script feedback\n\n" + entry("2026-12-11", "b.md"), old.ratings[0])
        t.migrate(from: old, mergeRatings: ScriptFeedback.merge)
        trashed = box.all
        XCTAssertEqual(trashed, [old.ratings[0]])
        XCTAssertTrue(exists(old.ratings[0]), "this stand-in does not remove it, and the new file has its entries")
        XCTAssertEqual(ScriptFeedback(file: t.ratings).all().count, 1)
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        func add(_ url: URL) { lock.withLock { urls.append(url) } }
        var all: [URL] { lock.withLock { urls } }
    }

    // MARK: Export

    func testExportCopiesTheWholeFolderWithTheRunsFile() throws {
        let t = training
        try write("{}", t.runs.appendingPathComponent("a.json"))
        try write("# Script feedback\n", t.ratings)
        try write("{\"n\":1}\n", t.learning)
        try write("{\"n\":0}\n", t.older)
        try write("{}", t.frameExpansion.appendingPathComponent("x/feedback.json"))
        let place = dir.appendingPathComponent("out")
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let copy = try t.export(to: place, runsLines: "{\"id\":1}\n", day: day)
        XCTAssertEqual(copy.lastPathComponent, "free-the-cam-training-2027-01-15")
        XCTAssertEqual(read(copy.appendingPathComponent("scripts/runs.jsonl")), "{\"id\":1}\n")
        XCTAssertEqual(read(copy.appendingPathComponent("scripts/runs/a.json")), "{}")
        XCTAssertEqual(read(copy.appendingPathComponent("clean-up/older.jsonl")), "{\"n\":0}\n")
        XCTAssertEqual(read(copy.appendingPathComponent("frame-expansion/x/feedback.json")), "{}")
        XCTAssertEqual(read(copy.appendingPathComponent("README.md")), TrainingFolder.readmeText)
        XCTAssertTrue(exists(t.runs.appendingPathComponent("a.json")), "the folder itself is only read")
        XCTAssertFalse(exists(t.scripts.appendingPathComponent("runs.jsonl")))
        // The same day again.
        let again = try t.export(to: place, runsLines: "", day: day)
        XCTAssertEqual(again.lastPathComponent, "free-the-cam-training-2027-01-15 2")
        XCTAssertEqual(try t.export(to: place, runsLines: "", day: day).lastPathComponent, "free-the-cam-training-2027-01-15 3")
    }

    func testExportWithNothingKeptStillMakesAFolder() throws {
        let place = dir.appendingPathComponent("out")
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let copy = try training.export(to: place, runsLines: "")
        XCTAssertTrue(exists(copy.appendingPathComponent("README.md")))
        XCTAssertEqual(read(copy.appendingPathComponent("scripts/runs.jsonl")), "")
    }

    func testExportInsideAPlaceThatCannotBeWrittenThrowsAndLeavesNothing() throws {
        let t = training
        try write("{}", t.runs.appendingPathComponent("a.json"))
        let file = dir.appendingPathComponent("a file")
        try write("x", file)
        XCTAssertThrowsError(try t.export(to: file, runsLines: ""))
        XCTAssertEqual(names(dir).filter { $0.hasPrefix("free-the-cam") }, [])
    }

    // MARK: Clear

    func testClearMovesEverythingButTheReadmeAndTheAppKeepsWorking() throws {
        let t = training
        t.writeReadme()
        try write("{}", t.runs.appendingPathComponent("a.json"))
        try write("# Script feedback\n", t.ratings)
        try write("{\"n\":1}\n", t.learning)
        try write("{\"n\":0}\n", t.older)
        try write("{}", t.frameExpansion.appendingPathComponent("x/feedback.json"))
        XCTAssertFalse(t.isEmpty)
        XCTAssertEqual(t.clear(), [])
        XCTAssertEqual(names(t.root), ["README.md"])
        XCTAssertTrue(t.isEmpty)
        // Empty, the writers carry on.
        let log = GenerationLog(folder: t.runs)
        let learning = Learning(file: t.learning, defaults: UserDefaults(suiteName: "ftc-training-\(UUID().uuidString)")!)
        learning.record([Decision(action: "repeats", choice: .kept, words: "x")], step: "Cut")
        XCTAssertEqual(learning.all().count, 1)
        try ScriptFeedback(file: t.ratings).save(ScriptRating(date: "2026-12-11", good: true, type: "Story", style: "None", length: "60 seconds", script: "a.md", why: "ok"))
        XCTAssertEqual(ScriptFeedback(file: t.ratings).all().count, 1)
        XCTAssertEqual(log.all().count, 0)
        // Clearing what is already empty is fine.
        XCTAssertEqual(training.clear().count, 0)
    }

    func testClearGoesThroughTheTrash() throws {
        let box = Box()
        let t = TrainingFolder(root: dir.appendingPathComponent("Training"), trash: { box.add($0) })
        t.writeReadme()
        try write("{}", t.runs.appendingPathComponent("a.json"))
        try write("{}", t.learning)
        t.clear()
        XCTAssertEqual(Set(box.all.map(\.lastPathComponent)), ["scripts", "clean-up"])
    }

    func testClearReportsWhatCouldNotBeMoved() throws {
        let t = TrainingFolder(root: dir.appendingPathComponent("Training"), trash: { if $0.lastPathComponent == "scripts" { throw CocoaError(.fileWriteNoPermission) } else { try FileManager.default.removeItem(at: $0) } })
        try write("{}", t.runs.appendingPathComponent("a.json"))
        try write("{}", t.learning)
        XCTAssertEqual(t.clear().map(\.lastPathComponent), ["scripts"])
        XCTAssertFalse(exists(t.cleanUp))
    }
}
