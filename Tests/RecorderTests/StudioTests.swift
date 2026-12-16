import Document
@testable import Ideas
@testable import Jobs
@testable import Recorder
import SwiftUI
import XCTest

final class StudioTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!, suite = "", defaults: UserDefaults!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("studio-" + UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "studio-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    private func put(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func all(_ url: URL) -> [String: String] {
        var out: [String: String] = [:]
        for case let p as String in fm.enumerator(atPath: url.path)! { out[p] = (try? String(contentsOf: url.appendingPathComponent(p), encoding: .utf8)) ?? "folder" }
        return out
    }

    func testANewStudio() throws {
        let studio = Studio.look(at: root)
        XCTAssertEqual(all(root), [:], "looking makes nothing")
        XCTAssertEqual(studio.root.lastPathComponent, "OpenCam")
        XCTAssertFalse(studio.wasThere)
        try studio.make()
        studio.use(defaults)
        let made = all(studio.root)
        for f in ["00-ideas", "01-in-progress", "02-published", "skills", "styles", "_config", "logs"] { XCTAssertEqual(made[f], "folder", f) }
        for f in ["AGENTS.md", "CLAUDE.md", "CONTEXT.md", "00-ideas/CONTEXT.md", "01-in-progress/CONTEXT.md", "02-published/CONTEXT.md", "logs/CONTEXT.md", "_config/voice.md", "_config/rules.md"] { XCTAssertNotNil(made[f], f) }
        for (f, text) in made where text != "folder" { XCTAssertFalse(text.contains("\u{2014}"), f) }
        for stage in ["00-ideas", "01-in-progress", "02-published"] {
            let text = try XCTUnwrap(made[stage + "/CONTEXT.md"])
            for part in ["## Inputs", "## Process", "## Outputs", "## Checkpoint"] { XCTAssertTrue(text.contains(part), "\(stage) \(part)") }
            // A table with an empty line in it isn't one.
            XCTAssertFalse(text.contains("|\n\n|"), stage)
        }
        // The guides aren't ideas, and an idea goes in beside them.
        let store = try XCTUnwrap(ContentFolders.ideas(defaults))
        XCTAssertEqual(try store.list().ideas.count, 0)
        let idea = try store.add(title: "Context")
        XCTAssertEqual(try store.update(idea.id, .init(stage: .inProgress)).stage, .inProgress)
        XCTAssertEqual(try store.list().ideas.map(\.title), ["Context"])
        // Picked again, it is the same one, with nothing to add.
        for place in [root!, studio.root] {
            let again = Studio.look(at: place)
            XCTAssertEqual(again.root.path, studio.root.path)
            XCTAssertFalse(again.adds)
        }
    }

    func testAStudioThatIsThereStaysAsItIs() throws {
        for (p, t) in ["00-ideas/tea/index.md": "# Tea", "01-in-progress/a.md": "a", "02-published/index.md": "list", "skills/x/SKILL.md": "x", "AGENTS.md": "my rules", "00-ideas/CONTEXT.md": "my guide"] { try put(p, t) }
        let before = all(root), studio = Studio.look(at: root)
        XCTAssertTrue(studio.wasThere)
        XCTAssertEqual(studio.root.path, root.path, "no folder in the folder")
        XCTAssertEqual(studio.parts.filter { !$0.isThere }.map(\.name), ["logs"])
        XCTAssertEqual(studio.guides.sorted(), ["01-in-progress/CONTEXT.md", "02-published/CONTEXT.md", "CONTEXT.md", "logs/CONTEXT.md"])
        defaults.set("/somewhere/styles", forKey: ContentFolders.styles)
        try studio.make()
        studio.use(defaults)
        let after = all(root)
        for (p, t) in before { XCTAssertEqual(after[p], t, p) }
        XCTAssertEqual(Set(after.keys).subtracting(before.keys), Set(studio.guides + ["logs"]), "only what was listed")
        XCTAssertEqual(defaults.string(forKey: ContentFolders.styles), "/somewhere/styles")
        XCTAssertFalse(try XCTUnwrap(after["CONTEXT.md"]).contains("_config"), "no word of a folder that isn't there")
        XCTAssertEqual(try Set(XCTUnwrap(ContentFolders.ideas(defaults)).list().ideas.map(\.title)), ["Tea", "a"])
    }

    /// One folder called published doesn't make a studio of someone's Documents, and a file that came meanwhile isn't replaced.
    func testNothingIsReplaced() throws {
        try put("published/x.txt", "x")
        let studio = Studio.look(at: root)
        XCTAssertFalse(studio.wasThere)
        try put("OpenCam/CONTEXT.md", "came meanwhile")
        try put("OpenCam/skills", "a file")
        // A link leads out, and gets nothing.
        try put("elsewhere/keep.md", "keep")
        try fm.createSymbolicLink(at: root.appendingPathComponent("OpenCam/logs"), withDestinationURL: root.appendingPathComponent("elsewhere"))
        try studio.make()
        XCTAssertEqual(all(root.appendingPathComponent("OpenCam"))["CONTEXT.md"], "came meanwhile")
        XCTAssertEqual(all(root.appendingPathComponent("OpenCam"))["skills"], "a file")
        XCTAssertEqual(all(root.appendingPathComponent("elsewhere")), ["keep.md": "keep"])
    }

    func testTheLogOfAJob() throws {
        let project = root.appendingPathComponent("Course.ftc"), logs = root.appendingPathComponent("logs"), store = JobStore(root: root)
        try Package.create(project)
        let job = try store.make(Job(sentence: "Cut this\ninto a short, password=hunter2secret", skill: .init(name: "short"), inputs: [.init(kind: .take, id: "REC_1", path: "/x/REC_1.mov", title: "Tea")]), in: project)
        try JobLog.add(.init(.render, "Made the video", step: "1", open: true), to: job.log)
        try JobLog.add(.init(.render, "Made the video", step: "1", seconds: 12, dollars: 0.5, files: ["result/a.mp4"]), to: job.log)
        func now() throws -> JobStore.Found { try XCTUnwrap(store.find(job.id)) }
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        XCTAssertFalse(try JobStory.write(now(), in: logs), "not while it works")
        try JobStore.change(job.folder) { $0.state = .toReview; $0.money.paid = 0.5 }
        XCTAssertFalse(try JobStory.write(now(), in: root.appendingPathComponent("unplugged")))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("unplugged").path))
        XCTAssertTrue(try JobStory.write(now(), in: logs))
        XCTAssertFalse(try JobStory.write(now(), in: logs), "nothing new")
        let page = logs.appendingPathComponent(job.id + ".md"), text = try String(contentsOf: page, encoding: .utf8)
        for part in ["# Cut this into a short", "Skill: short", "take Tea", "$0.50", "1. Made the video", "12 s", "result/a.mp4", "state: to review"] { XCTAssertTrue(text.contains(part), part + "\n" + text) }
        XCTAssertFalse(text.contains("hunter2"))
        try JobStore.change(job.folder) { $0.state = .done }
        XCTAssertTrue(try JobStory.write(now(), in: logs))
        XCTAssertTrue(try String(contentsOf: page, encoding: .utf8).contains("state: done"))
        // A file of the person's by that name isn't touched.
        try Data("mine".utf8).write(to: page)
        XCTAssertFalse(try JobStory.write(now(), in: logs))
        XCTAssertEqual(try String(contentsOf: page, encoding: .utf8), "mine")
    }

    @MainActor func testTheAppWritesTheLogs() async throws {
        let project = root.appendingPathComponent("takes/Course.ftc"), store = JobStore(root: root.appendingPathComponent("takes"))
        try Package.create(project)
        let job = try store.make(Job(sentence: "Old one"), in: project)
        try JobStore.change(job.folder) { $0.state = .done; $0.next = nil }
        let center = JobCenter(defaults: defaults, claude: { nil }, footage: nil)
        center.use(store.root, training: TrainingFolder(root: root.appendingPathComponent("training")), notes: root.appendingPathComponent("notes"))
        defer { center.quit() }
        for _ in 0..<100 where !center.isRead { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertNil(center.logging, "no studio, no logs")
        let studio = Studio.look(at: root)
        try studio.make()
        studio.use(defaults)
        let page = studio.root.appendingPathComponent("logs/\(job.id).md")
        for _ in 0..<100 where !fm.fileExists(atPath: page.path) { center.refresh(); try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertTrue(fm.fileExists(atPath: page.path), "also for jobs from before")
    }

    func testAJobHearsWhereTheRulesAre() {
        let job = Job(sentence: "x"), folder = URL(fileURLWithPath: "/j")
        XCTAssertTrue(JobPrompt.text(job, folder: folder, lessons: [], ports: [1], config: URL(fileURLWithPath: "/s/_config")).contains("/s/_config"))
        XCTAssertFalse(JobPrompt.text(job, folder: folder, lessons: [], ports: [1]).contains("_config"))
    }

    @MainActor func testWhoIsAskedAndWhatIsSuggested() throws {
        XCTAssertTrue(StudioPick.isDue(defaults))
        XCTAssertEqual(StudioPick.suggested(defaults, home: root).root.path, root.appendingPathComponent("OpenCam").path)
        for f in ["lib/00-ideas/a.md", "lib/01-in-progress/b.md"] { try put(f, "x") }
        defaults.set(root.appendingPathComponent("lib").path, forKey: "contentLibraryFolder")
        let pick = StudioPick(defaults: defaults, home: root)
        XCTAssertEqual(pick.studio.root.path, root.appendingPathComponent("lib").path)
        try put("lib/CONTEXT.md", "mine")
        XCTAssertFalse(pick.make(), "not what the person saw")
        XCTAssertNotNil(pick.problem)
        XCTAssertTrue(pick.make())
        XCTAssertFalse(StudioPick.isDue(defaults))
        pick.pick(URL(fileURLWithPath: "/System/Library"))
        XCTAssertFalse(pick.make())
        XCTAssertEqual(defaults.string(forKey: Studio.key), root.appendingPathComponent("lib").path, "a place that can't be written isn't used")
    }

    /// Pictures of the question, when RECORDER_SHOTS names a folder. Never on screen.
    @MainActor func testShots() async throws {
        guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { throw XCTSkip("no RECORDER_SHOTS") }
        for f in ["Content/00-ideas/a.md", "Content/01-in-progress/b.md", "Content/02-published/c.md", "Content/skills/x/SKILL.md", "Content/AGENTS.md"] { try put(f, "x") }
        for (name, place) in [("studio-new", URL(fileURLWithPath: "/Users/Shared")), ("studio-there", root.appendingPathComponent("Content"))] {
            let pick = StudioPick(defaults: defaults, home: place)
            let view = StudioSheet(pick: pick, done: {}, close: {}, learn: {}).kitSheet().background(SheetBack()).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
        }
    }
}
