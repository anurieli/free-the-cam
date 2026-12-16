@testable import Document
import Foundation
@testable import Interop
@testable import Jobs
@testable import Recorder
@testable import Render
import XCTest

/// What the Cutting room needs from the Library: the file behind a clip, Used in, and clips made by AI.
@MainActor
final class LibraryCoverTests: XCTestCase {
    private let fm = FileManager.default
    private var dir: URL!

    override func setUp() async throws {
        dir = fm.temporaryDirectory.appendingPathComponent("covers-" + UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? fm.removeItem(at: dir) }

    private func room(_ f: FakeFootage?) async -> LibraryModel {
        let m = LibraryModel(find: { f }, old: { [] }, patience: 5)
        m.reload()
        await m.settle()
        return m
    }

    private func wait(_ m: LibraryModel) async throws {
        try await Task.sleep(for: .milliseconds(20))
        await m.settle()
    }

    // MARK: The file behind a clip

    func testThePreviewIsSmallAndAnExportNamesTheDrive() async throws {
        let film = dir.appendingPathComponent("a.mp4")
        try Data("x".utf8).write(to: film)
        let m = await room(.made(film: film.path))
        guard case let .file(url, small) = await m.source("a", original: false) else { return XCTFail("its preview is here") }
        XCTAssertEqual(url.path, film.path)
        XCTAssertTrue(small)
        guard case let .missing(why) = await m.source("a", original: true) else { return XCTFail("never the small one in an export") }
        XCTAssertTrue(why.contains("Plug in Films"), why)
        guard case let .missing(out) = await m.source("b", original: false) else { return XCTFail("its preview isn't here") }
        XCTAssertTrue(out.contains("Films"), out)
        guard case let .missing(gone) = await m.source("nothing", original: false) else { return XCTFail("no such clip") }
        XCTAssertTrue(gone.contains("any more"), gone)
        let alone = await room(nil)
        guard case let .missing(none) = await alone.source("a", original: false) else { return XCTFail("no Footage") }
        XCTAssertTrue(none.contains("Footage"), none)
    }

    func testAnExportLooksAgainForADriveThatWasJustPluggedIn() async throws {
        let f = FakeFootage.made(), m = await room(f), film = dir.appendingPathComponent("b.mp4")
        try Data("x".utf8).write(to: film)
        f.answer("clips", #"{"schema":"footage.clips/1","clips":[{"id":"b","name":"b.mp4","where":"library","drive":"Films","file":"\#(film.path)","duration":90}]}"#)
        guard case let .file(url, small) = await m.source("b", original: true) else { return XCTFail("its drive is in now") }
        XCTAssertEqual(url.path, film.path)
        XCTAssertFalse(small)
    }

    // MARK: Used in

    func testAClipSaysTheVideoItIsInUntilItsLastUseGoes() async throws {
        let f = FakeFootage.made()
        f.answer("used", #"{"used_in":{}}"#)
        let m = await room(f)
        m.uses("REC_9", title: "My film", ["b"])
        try await wait(m)
        XCTAssertEqual(f.calls("used"), [["used", "b", "--video=REC_9", "--title=My film", "--on", "--json"]])
        XCTAssertEqual(m.clip("b")?.usedIn, ["My film"])
        m.uses("REC_9", title: "My film", ["b"])
        try await wait(m)
        XCTAssertEqual(f.calls("used").count, 1, "nothing changed, so nothing is said")
        m.uses("REC_9", title: "My film", ["a"])
        try await wait(m)
        XCTAssertEqual(f.calls("used").dropFirst().map { [$0[1], $0[4]] }, [["a", "--on"], ["b", "--off"]])
        XCTAssertEqual(m.clip("b")?.usedIn, [])
        XCTAssertEqual(m.clip("a")?.usedIn, ["Spring film", "Short one", "My film"], "what other videos said stays")
    }

    func testAnOlderFootageJustHasNoUsedIn() async throws {
        let f = FakeFootage.made(), m = await room(f)
        m.uses("REC_9", title: "My film", ["b"])
        try await wait(m)
        m.uses("REC_9", title: "My film", ["b", "a"])
        try await wait(m)
        XCTAssertEqual(f.calls("used").count, 1, "asked once, and not again")
        XCTAssertNil(m.problem)
        XCTAssertNil(m.trouble)
        XCTAssertEqual(m.clip("b")?.usedIn, [])
    }

    // MARK: Made by AI

    private func job(_ file: String, in project: URL) throws -> JobStore.Found {
        let found = try JobStore(root: dir).make(Job(sentence: "Cover the list"), in: project)
        try Data("movie".utf8).write(to: found.folder.appendingPathComponent("assets/\(file)"))
        try JobStore.change(found.folder) { $0.clips = [.init(file: file, prompt: "Hands typing on a laptop, close up, in the evening light", seconds: 5, shape: "16:9", tool: "Pretend", dollars: 0.5), .init(file: "gone.mp4", prompt: "Gone", seconds: 5, shape: "16:9", tool: "Pretend", dollars: 0.5)] }
        return try XCTUnwrap(JobStore.read(found.folder))
    }

    func testAMadeClipIsBRollInTheLibraryAndCanBeUsedAgain() async throws {
        let project = dir.appendingPathComponent("Course.ftc")
        try Package.create(project)
        let found = try job("made-hands.mp4", in: project)
        let made = MadeClips.read([found], takes: [])
        XCTAssertEqual(made.count, 1, "one that is gone isn't listed")
        let clip = try XCTUnwrap(made.first)
        XCTAssertTrue(clip.isMade)
        XCTAssertEqual([clip.label, clip.sections.first, clip.length.description], ["Hands typing on a laptop, close up...", "B-roll", "5.0"])
        let cover = try XCTUnwrap(clip.cover())
        XCTAssertEqual(cover.source, .made(.init(job: found.id, file: "made-hands.mp4")))

        let m = await room(.made())
        XCTAssertEqual(m.count(.broll), 2)
        m.use(made: made)
        await m.settle()
        XCTAssertEqual(m.count(.broll), 3)
        XCTAssertTrue(m.rows(.broll).contains { $0.clip.id == clip.id })
        m.query = "laptop"
        try await Task.sleep(for: .milliseconds(200))
        await m.settle()
        XCTAssertEqual(m.rows(.broll).map(\.clip.id), [clip.id], "found by what was asked for")
        // Footage doesn't know it, and it goes only with its job.
        let ok = await m.edit([clip.id], ClipEdit(status: "later"))
        XCTAssertTrue(ok)
        m.askDelete([clip])
        XCTAssertNil(m.question)
        XCTAssertNotNil(m.problem)

        let alone = await room(nil)
        XCTAssertFalse(alone.has(.broll))
        alone.use(made: made)
        XCTAssertTrue(alone.has(.broll), "also without Footage")
    }

    func testAMadeClipSaysWhichTakesItIsIn() throws {
        let project = dir.appendingPathComponent("Course.ftc")
        try Package.create(project)
        let found = try job("made-hands.mp4", in: project), movie = project.appendingPathComponent("takes/REC_1.mov")
        try fm.createDirectory(at: movie.deletingLastPathComponent(), withIntermediateDirectories: true)
        var l = Layer(.broll, start: 1, end: 3, by: Layer.you, id: "l")
        l.asset = .init(job: found.id, file: "made-hands.mp4")
        try LayersFile.write([l], for: movie)
        let take = TakeItem(name: "REC_1", movie: movie, wav: nil, project: nil, title: "The list", date: Date(), length: 30, bytes: 5, width: 1920, height: 1080, marks: [], cuts: 0, stars: 0)
        XCTAssertEqual(MadeClips.read([found], takes: [take]).first?.usedIn, ["The list"])
    }

    func testOnlyAClipWithAnIdCanBeLaid() {
        XCTAssertNil(LibraryClip(id: "/x/REC_1.mov").cover(), "a take on a Mac without Footage has only a path")
        XCTAssertNil(MadeClips.asset("abc"))
        XCTAssertNil(MadeClips.asset("job/x"))
    }
}
