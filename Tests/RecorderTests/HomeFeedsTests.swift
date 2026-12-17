import Document
@testable import Interop
@testable import Ideas
@testable import Jobs
@testable import Recorder
import XCTest

/// What Home, Ideas, Skills and Styles get from Jobs and the Library, with made-up jobs and a made-up Footage. Claude is never started.
@MainActor final class HomeFeedsTests: XCTestCase {
    private let fm = FileManager.default
    private var root = URL(fileURLWithPath: "/"), defaults = UserDefaults.standard, suite = ""
    private var project: URL { Package.url("Inbox", in: root) }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("feeds-" + UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "feeds-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: root)
    }

    /// `/usr/bin/true` stands in for Claude Code: it ends at once.
    private func center(claude: URL? = nil) -> JobCenter {
        let jobs = JobCenter(defaults: defaults, claude: { claude })
        jobs.use(root, training: .init(root: root.appendingPathComponent("Training")), notes: root.appendingPathComponent("notes"))
        return jobs
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<200 { if done() { return }; try await Task.sleep(for: .milliseconds(50)) }
        XCTFail("never: \(what)")
    }

    @discardableResult private func put(_ sentence: String, _ state: Job.State, at: Double, skill: String? = nil, _ more: (inout Job) -> Void = { _ in }) throws -> JobStore.Found {
        // From a session outside the app, so nothing here takes it over.
        var j = Job(sentence: sentence, skill: skill.map { .init(name: $0) }, by: "Claude", outside: true, now: Date(timeIntervalSince1970: 1_765_800_000 + at))
        j.state = state
        if state != .waiting { j.started = j.created + 5 }
        if state.isOver { j.ended = j.created + 60 }
        more(&j)
        return try JobStore(root: root).make(j, in: project)
    }

    // MARK: Jobs

    func testJobsOnHome() async throws {
        try Package.create(project)
        try put("Cut the coffee take", .working, at: 0) { $0.doing = "Cutting the pauses"; $0.progress = 0.4 }
        let asks = try put("Captions for tea", .needsYou, at: 100) { $0.question = .init(text: "Which font?") }
        let short = try put("A short about beans", .toReview, at: 200, skill: "cut-a-short") { $0.results = [.init(version: 1, path: "exports/REC_1_short_v1"), .init(version: 2, path: "exports/REC_1_short_v2")] }
        try put("An older short", .done, at: 50, skill: "cut-a-short")
        try put("Never ran", .stopped, at: 60, skill: "cut-a-short") { $0.started = nil }
        let made = project.appendingPathComponent("exports/REC_1_short_v2")
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        try Data().write(to: made.appendingPathComponent("short.mp4"))
        try Data("# A short\n\n- The **pauses** are out.\n\nMore.\n\n## Could not do\nNothing.".utf8).write(to: short.summary)

        let jobs = center(), content = ContentModel(defaults: defaults)
        defer { jobs.quit() }
        XCTAssertFalse(content.shows(.home))
        XCTAssertFalse(jobs.isRead)
        var opened: [String] = []
        let feed = HomeJobs(jobs) { opened.append($0) }
        content.jobs = feed
        var said = 0
        let watching = content.objectWillChange.sink { said += 1 }
        defer { watching.cancel() }
        jobs.refresh()
        try await until("listed") { jobs.all.count == 5 }
        XCTAssertGreaterThan(said, 0)
        XCTAssertTrue(content.shows(.home))

        // What needs an answer is first, with its question.
        XCTAssertEqual(feed.working.map(\.title), ["Captions for tea", "Cut the coffee take"])
        XCTAssertEqual(feed.working.map(\.doing), ["Which font?", "Cutting the pauses"])
        XCTAssertEqual(feed.working.map(\.needsYou), [true, false])
        XCTAssertNil(feed.working[0].started, "no clock while it waits")
        XCTAssertNotNil(feed.working[1].started)
        XCTAssertEqual(feed.working[1].progress, 0.4)

        // The last version, with what is in its folder.
        XCTAssertEqual(feed.toReview.map(\.id), [short.id])
        XCTAssertEqual(feed.toReview.first?.version, 2)
        try await until("looked in its folder") { feed.toReview.first?.note != nil }
        XCTAssertEqual(feed.toReview.first?.note, "The pauses are out.")
        XCTAssertEqual(feed.toReview.first?.picture?.lastPathComponent, "short.mp4")

        // Only what ran, newest first.
        XCTAssertEqual(feed.last(skill: "cut-a-short").map(\.title), ["A short about beans", "An older short"])
        XCTAssertEqual(feed.last(skill: "add-captions"), [])
        feed.open(asks.id)
        XCTAssertEqual(opened, [asks.id])
    }

    func testTheFirstSentenceOfASummary() {
        XCTAssertEqual(HomeJobs.sentence("## What I did\n\n1. Cut [two](https://example.com) repeats\n2. More"), "Cut two repeats")
        XCTAssertNil(HomeJobs.sentence("# Only a title\n\n## Could not do\nAnything"))
        XCTAssertNil(HomeJobs.sentence(""))
    }

    // MARK: Starting

    func testWhyNothingStartsIsSaidAndGoesAway() throws {
        let jobs = center(), content = ContentModel(defaults: defaults), starter = HomeStarter(jobs, take: { _ in nil }, clip: { _ in nil })
        defer { jobs.quit() }
        XCTAssertFalse(content.start(.init(sentence: "Make a short")), "no jobs, no button")
        content.starter = starter
        XCTAssertNil(content.blocked, "not before someone asked for something")
        XCTAssertFalse(content.start(.init(sentence: "Make a short")))
        XCTAssertEqual(content.blocked, .off)
        jobs.turn(on: true)
        XCTAssertEqual(content.blocked, .noClaude)
        content.dropBlocked()
        XCTAssertNil(content.blocked)
        XCTAssertEqual(jobs.all.count, 0)
        XCTAssertNil(content.problem)
    }

    func testAJobGetsWhatWasPicked() throws {
        func file(_ path: String, _ text: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            return url
        }
        _ = try file("skills/Video/cut-a-short/SKILL.md", "---\nname: cut-a-short\ndescription: Cuts.\n---\n")
        _ = try file("styles/board/STYLE.md", "# Drawn board\n\nA still picture.\n")
        _ = try file("ideas/cup/index.md", "# A cup\n\nGood is enough.\n")
        _ = try file("ideas/cup/script.md", "I had four grinders.")
        try Package.create(project)
        let take = project.appendingPathComponent("media/REC_1.mov")
        try Data("the recording".utf8).write(to: take)
        let store = IdeaStore(folders: [.idea: root.appendingPathComponent("ideas")])
        let idea = try store.update(XCTUnwrap(store.list().ideas.first).id, .init(add: [.takes: ["REC_1", "REC_GONE"], .clips: ["a", "gone"]]))
        let skill = try XCTUnwrap(KnowHow.skills(in: root.appendingPathComponent("skills")).first), style = try XCTUnwrap(KnowHow.styles(in: root.appendingPathComponent("styles")).first)
        var clip = LibraryClip(id: "a")
        (clip.title, clip.preview) = ("Beans", URL(fileURLWithPath: "/p/a.mp4"))

        let jobs = center(claude: URL(fileURLWithPath: "/usr/bin/true")), content = ContentModel(defaults: defaults)
        jobs.turn(on: true)
        defer { jobs.quit() }
        let starter = HomeStarter(jobs, take: { $0 == "REC_1" ? take : nil }, clip: { $0 == "a" ? clip : nil })
        content.starter = starter

        let ask = JobAsk(sentence: "Make a video", skill: skill, idea: idea, style: style), now = Date()
        XCTAssertTrue(content.start(ask, now: now))
        XCTAssertFalse(content.start(ask, now: now + 0.4), "a double click is one job")
        XCTAssertEqual(jobs.all.count, 1)
        let job = try XCTUnwrap(jobs.all.first).job
        XCTAssertEqual(job.sentence, "Make a video")
        XCTAssertEqual(job.skill?.name, "cut-a-short")
        XCTAssertEqual(job.skill?.folder.map { URL(fileURLWithPath: $0).lastPathComponent }, "cut-a-short")
        XCTAssertEqual(job.inputs.map(\.kind), [.take, .idea, .file, .clip, .file])
        XCTAssertEqual(job.inputs.map(\.url.lastPathComponent), ["REC_1.mov", "index.md", "script.md", "a.mp4", "STYLE.md"])
        XCTAssertEqual(job.inputs[1].id, idea.id)
        XCTAssertEqual(try Data(contentsOf: take), Data("the recording".utf8))
    }

    /// Home's box says Claude picks the skill, so it must know which there are.
    func testClaudeIsToldTheSkillsToPickFrom() {
        let skills = [Job.Skill(name: "cut-a-short", folder: "/s/cut-a-short")], folder = URL(fileURLWithPath: "/j")
        XCTAssertTrue(JobPrompt.text(Job(sentence: "x"), folder: folder, lessons: [], ports: [], skills: skills).contains("- cut-a-short: /s/cut-a-short/SKILL.md"))
        XCTAssertFalse(JobPrompt.text(Job(sentence: "x"), folder: folder, lessons: [], ports: []).contains("the person's skills"))
    }

    // MARK: The library

    func testNewClips() async throws {
        let library = LibraryModel(find: { FakeFootage.made() }, old: { [] }), content = ContentModel(defaults: defaults)
        func at(_ day: String) -> Date { ISO8601DateFormatter().date(from: day + "T12:00:00Z")! }
        var opened: [String] = []
        let feed = HomeLibrary(library, now: { at("2026-03-10") }) { id, _ in opened.append(id) }
        content.library = feed
        XCTAssertEqual(feed.newest, [])
        XCTAssertFalse(content.shows(.home))
        await content.read()
        XCTAssertFalse(content.knowsHome, "an app that opens at Home stays there until the Library was read")
        library.reload()
        await library.settle()
        XCTAssertTrue(content.knowsHome)
        XCTAssertEqual(feed.newest.map(\.id), ["b", "a", "c"], "not the take, and not what was filmed over a month ago")
        XCTAssertEqual(feed.newest.map(\.seconds), [90, 12.5, 3])
        XCTAssertEqual(feed.since, library.clip("c")?.filmed)
        XCTAssertTrue(content.shows(.home))
        // A linked clip can be an old one.
        XCTAssertEqual(feed.clip("k")?.title, "Kept on the card")
        XCTAssertNil(feed.clip("gone"))
        feed.open("b")
        XCTAssertEqual(opened, ["b"])

        // Nothing from an archive is new, and nothing from a drive that is out.
        for archive in [true, false] {
            let apart = LibraryModel(find: { FakeFootage.archived(library: archive, archive: archive) }, old: { [] })
            let feed = HomeLibrary(apart, now: { at("2026-03-10") }) { _, _ in }
            apart.reload()
            await apart.settle()
            XCTAssertEqual(feed.newest.map(\.id), archive ? ["b", "a", "c"] : ["c"])
            XCTAssertEqual(feed.clip("z") == nil, !archive)
        }

        let later = HomeLibrary(library, now: { at("2026-06-01") }) { _, _ in }
        XCTAssertEqual(later.newest, [])
        XCTAssertNil(later.since)
    }

    /// Takes alone don't make a Home.
    func testWithoutFootageNothingIsNew() async {
        let library = LibraryModel(find: { nil }, old: { [] })
        library.reload()
        await library.settle()
        XCTAssertEqual(HomeLibrary(library) { _, _ in }.newest, [])
    }

    // MARK: The app

    func testTheAppKeepsThemAndOpensAClip() async {
        _ = NSApplication.shared
        let model = AppModel.shared, was = model.footageRoom, library = LibraryModel(find: { FakeFootage.made() }, old: { [] })
        model.footageRoom = library
        defer {
            model.room = .record
            model.footageRoom = was
            model.contentFeeds = []
        }
        library.reload()
        await library.settle()
        model.joinContent()
        XCTAssertNotNil(model.content.jobs)
        XCTAssertNotNil(model.content.starter)
        XCTAssertNotNil(model.content.library)
        model.content.library?.open("a")
        XCTAssertEqual(model.room, .all)
        XCTAssertEqual(library.open, "a")
    }
}
