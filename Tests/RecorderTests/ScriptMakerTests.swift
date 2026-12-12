@testable import Assist
@testable import Recorder
import XCTest

/// The script generator's model, with every outside thing stubbed: no model, no network, no yt-dlp, no real folders.
@MainActor
final class ScriptMakerTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private var library = URL(fileURLWithPath: "/")
    private var scripts = URL(fileURLWithPath: "/")
    private var suite = ""
    private var defaults = UserDefaults(suiteName: "ftc-maker-unset")!

    /// What the stubs were asked.
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var _systems: [String] = [], _texts: [String] = [], _fetched: [URL] = [], _links: [String] = [], _answer = ""
        var systems: [String] { lock.withLock { _systems } }
        var texts: [String] { lock.withLock { _texts } }
        var fetched: [URL] { lock.withLock { _fetched } }
        var links: [String] { lock.withLock { _links } }
        var answer: String {
            get { lock.withLock { _answer } }
            set { lock.withLock { _answer = newValue } }
        }
        func ran(_ system: String, _ text: String) { lock.withLock { _systems.append(system); _texts.append(text) } }
        func fetch(_ url: URL) { lock.withLock { _fetched.append(url) } }
        func link(_ link: String) { lock.withLock { _links.append(link) } }
    }

    private let script = #"{"title":"My Title","parts":[{"heading":"H","lines":["a"]}]}"#
    private var calls = Calls()
    private var pull = true
    private var useLibrary = true
    private var slow = false

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ftc-maker-\(UUID().uuidString)")
        library = dir.appendingPathComponent("library")
        scripts = dir.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        suite = "ftc-maker-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        calls = Calls()
        calls.answer = script
        pull = true
        useLibrary = true
        slow = false
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
        // With no library folder, ratings go to the app's own file, which in tests is one shared file in temp.
        try? FileManager.default.removeItem(at: ScriptFeedback.url)
    }

    private func write(_ path: String, _ text: String) throws {
        let file = library.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func read(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }

    private func maker(fetch: (@Sendable (URL) async throws -> String)? = nil, reel: String = "REEL", reelFails: Bool = false) -> ScriptMaker {
        let calls = calls, library = library, scripts = scripts, useLibrary = useLibrary, pull = pull, slow = slow
        let source = ScriptMaker.Source(
            run: { { system, text, _ in
                calls.ran(system, text)
                if slow { try await Task.sleep(for: .seconds(30)) }
                return Data(calls.answer.utf8)
            } },
            fetch: fetch ?? { url in calls.fetch(url); return "<p>PAGE</p>" },
            reelLink: { link in
                calls.link(link)
                if reelFails { throw Trouble("no") }
                return reel
            },
            reelVideo: { _ in reel },
            canPullLinks: { pull },
            library: { ContentLibrary(folder: useLibrary ? library : nil) },
            folder: { scripts },
            defaults: defaults,
            today: { Date(timeIntervalSince1970: 1_800_000_000) })
        return ScriptMaker(source: source)
    }

    func testGenerateMakesANewFile() async throws {
        let m = maker()
        XCTAssertEqual(m.type, "Educational")
        m.about = "notes"
        let url = await m.generate()
        XCTAssertEqual(url?.lastPathComponent, "My Title.md")
        XCTAssertEqual(url.flatMap(read), "a\n")
        XCTAssertEqual(url.flatMap(m.made)?.type, "Educational")
        XCTAssertNil(m.problem)
        XCTAssertNil(m.working)
    }

    func testNeverOverwrites() async throws {
        let m = maker()
        m.about = "notes"
        let first = await m.generate()
        let second = await m.generate()
        XCTAssertEqual(second?.lastPathComponent, "My Title 2.md")
        XCTAssertEqual(first.flatMap(read), "a\n")
    }

    func testNothingToSay() async throws {
        let m = maker()
        let url = await m.generate()
        XCTAssertNil(url)
        XCTAssertEqual(m.problem, "Say what the script is about.")
        XCTAssertTrue(calls.systems.isEmpty)
    }

    func testLinkIsFetchedAndSent() async throws {
        let m = maker()
        m.about = "https://a.com/x"
        _ = await m.generate()
        XCTAssertEqual(calls.fetched.map(\.absoluteString), ["https://a.com/x"])
        XCTAssertTrue(calls.texts.first?.contains("PAGE") ?? false)
        XCTAssertTrue(calls.texts.first?.contains("https://a.com/x") ?? false)
    }

    func testFailedLinkKeepsWhatWasTyped() async throws {
        let m = maker(fetch: { _ in throw URLError(.timedOut) })
        m.about = "https://a.com/x"
        let url = await m.generate()
        XCTAssertNil(url)
        XCTAssertEqual(m.problem, "That link couldn't be read.")
        XCTAssertEqual(m.about, "https://a.com/x")
        XCTAssertTrue(calls.systems.isEmpty)
    }

    func testCopyFromLinkWithoutProgram() async throws {
        pull = false
        let m = maker()
        m.about = "notes"
        m.style = .copy
        m.copyLink = "https://x"
        let url = await m.generate()
        XCTAssertNil(url)
        XCTAssertTrue(m.problem?.hasPrefix("Getting a reel from a link needs yt-dlp.") ?? false)
        XCTAssertTrue(calls.links.isEmpty)
    }

    func testCopySendsTheReelsWords() async throws {
        let m = maker()
        m.about = "notes"
        m.style = .copy
        m.copyLink = "https://x"
        let url = await m.generate()
        XCTAssertTrue(calls.texts.first?.contains("REEL") ?? false)
        XCTAssertEqual(url.flatMap(m.made)?.copy, "REEL")
        XCTAssertEqual(url.flatMap(m.made)?.style, "Copied")
        XCTAssertEqual(url.flatMap(m.made)?.links, ["https://x"])
    }

    func testReelWordsAndAboutAreCappedWhenKept() async throws {
        let long = String(repeating: "w", count: ScriptMaker.longestKept + 500)
        let m = maker(reel: long)
        m.about = long
        m.style = .copy
        m.copyLink = "https://x"
        let url = await m.generate()
        let made = try XCTUnwrap(url.flatMap(m.made))
        XCTAssertEqual(ScriptMaker.longestKept, 20_000)
        XCTAssertEqual(made.copy?.count, 20_000)
        XCTAssertEqual(made.about.count, 20_000)
        let text = try XCTUnwrap(calls.texts.first)
        // The reel's words are cut before they are sent; what was typed is sent whole.
        XCTAssertTrue(text.contains("<copy_this_style>\n" + String(long.prefix(20_000)) + "\n</copy_this_style>"))
        XCTAssertTrue(text.contains("<about>\n" + long + "\n</about>"))
    }

    func testCopyThatFailsSaysSo() async throws {
        let m = maker(reelFails: true)
        m.style = .copy
        m.copyLink = "https://x"
        let url = await m.generate()
        XCTAssertNil(url)
        XCTAssertEqual(m.problem, "That reel couldn't be fetched. Save the video and drop it in instead.")
    }

    func testSavedStyleIsSent() async throws {
        try write("_Playbook/script-styles/Punchy.md", "FAST")
        let m = maker()
        XCTAssertEqual(m.styles.map(\.name), ["Punchy"])
        m.about = "notes"
        m.style = .saved("Punchy")
        _ = await m.generate()
        XCTAssertTrue(calls.systems.first?.contains("FAST") ?? false)
    }

    func testRateWritesAndReplaces() async throws {
        let m = maker()
        m.about = "notes"
        let made = await m.generate()
        let url = try XCTUnwrap(made)
        try m.rate(url, good: false, why: "slow")
        try m.rate(url, good: true, why: "fixed")
        XCTAssertEqual(m.rating(url)?.good, true)
        XCTAssertEqual(m.rating(url)?.why, "fixed")
        XCTAssertEqual(m.rating(url)?.date, "2027-01-15")
        let text = try XCTUnwrap(read(library.appendingPathComponent("_Playbook/script-feedback.md")))
        XCTAssertEqual(text.components(separatedBy: "Script: My Title.md").count - 1, 1)
    }

    func testRateNeedsAScriptMadeHere() throws {
        let m = maker()
        XCTAssertThrowsError(try m.rate(scripts.appendingPathComponent("x.md"), good: true, why: "")) {
            XCTAssertEqual($0 as? Trouble, Trouble("This script wasn't written here."))
        }
    }

    func testFeedbackReachesTheNextScript() async throws {
        let m = maker()
        m.about = "notes"
        let made = await m.generate()
        let url = try XCTUnwrap(made)
        try m.rate(url, good: false, why: "slow hook")
        _ = await m.generate()
        XCTAssertTrue(calls.systems.last?.contains("slow hook") ?? false)
    }

    func testAgainUsesTheSameChoices() async throws {
        let m = maker()
        m.about = "notes"
        m.type = "Story"
        m.length = ScriptLength(seconds: 90)
        let made = await m.generate()
        let url = try XCTUnwrap(made)
        m.length = .standard
        m.type = "Educational"
        let next = await m.again(url)
        XCTAssertEqual(next?.lastPathComponent, "My Title 2.md")
        XCTAssertTrue(calls.systems.last?.contains("225 words") ?? false)
        XCTAssertTrue(calls.systems.last?.contains("Tells one thing that happened") ?? false)
        XCTAssertEqual(next.flatMap(m.made)?.type, "Story")
    }

    func testSaveStyle() async throws {
        let m = maker()
        m.about = "notes"
        m.style = .copy
        m.copyLink = "https://x"
        let made = await m.generate()
        let url = try XCTUnwrap(made)
        calls.answer = #"{"manifest":"M"}"#
        try await m.saveStyle(from: url, name: "Punchy")
        let file = library.appendingPathComponent("_Playbook/script-styles/Punchy.md")
        XCTAssertEqual(read(file), "M")
        XCTAssertTrue(m.styles.map(\.name).contains("Punchy"))
        do {
            try await m.saveStyle(from: url, name: "Punchy")
            XCTFail("should refuse")
        } catch {
            XCTAssertEqual(error as? Trouble, Trouble("There is already a style with that name."))
        }
        XCTAssertEqual(read(file), "M")
    }

    func testATextStyleBlocksTheSameName() async throws {
        try write("_Playbook/script-styles/Punchy.txt", "T")
        let m = maker()
        m.about = "notes"
        m.style = .copy
        m.copyLink = "https://x"
        let made = await m.generate()
        let url = try XCTUnwrap(made)
        calls.answer = #"{"manifest":"M"}"#
        do {
            try await m.saveStyle(from: url, name: "punchy")
            XCTFail("should refuse")
        } catch {
            XCTAssertEqual(error as? Trouble, Trouble("There is already a style with that name."))
        }
        XCTAssertEqual(m.styles.map(\.name), ["Punchy"])
    }

    func testAddToStyle() async throws {
        try write("_Playbook/script-styles/Punchy.md", "M")
        let m = maker()
        m.about = "notes"
        m.style = .copy
        m.copyLink = "https://x"
        let made = await m.generate()
        let url = try XCTUnwrap(made)
        calls.answer = #"{"manifest":"M2"}"#
        try await m.addToStyle("Punchy", from: url)
        XCTAssertEqual(read(library.appendingPathComponent("_Playbook/script-styles/Punchy.md")), "M2")
        let text = try XCTUnwrap(calls.texts.last)
        XCTAssertTrue(text.contains("<reel>\nM\n</reel>") && text.contains("REEL"))
        do {
            try await m.addToStyle("Gone", from: url)
            XCTFail("should refuse")
        } catch {
            XCTAssertEqual(error as? Trouble, Trouble("That style isn't there any more."))
        }
    }

    func testSaveStyleNeedsALibrary() async throws {
        useLibrary = false
        let m = maker()
        do {
            try await m.saveStyle(from: scripts.appendingPathComponent("x.md"), name: "Punchy")
            XCTFail("should refuse")
        } catch {
            XCTAssertEqual(error as? Trouble, Trouble("Pick a content library folder in Settings first."))
        }
    }

    private static let gone = Trouble("Your content library folder can't be found. Pick it again in Settings.")

    /// A script made from a reel, then the library folder renamed away.
    private func madeThenLibraryGone() async throws -> (ScriptMaker, URL) {
        let m = maker()
        m.about = "notes"
        m.style = .copy
        m.copyLink = "https://x"
        let made = await m.generate()
        let url = try XCTUnwrap(made)
        try FileManager.default.removeItem(at: library)
        calls.answer = #"{"manifest":"M"}"#
        return (m, url)
    }

    func testRatingWithTheLibraryGoneWritesNothing() async throws {
        let (m, url) = try await madeThenLibraryGone()
        XCTAssertThrowsError(try m.rate(url, good: true, why: "x")) { XCTAssertEqual($0 as? Trouble, Self.gone) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.path))
    }

    func testSaveStyleWithTheLibraryGoneWritesNothing() async throws {
        let (m, url) = try await madeThenLibraryGone()
        do {
            try await m.saveStyle(from: url, name: "Punchy")
            XCTFail("should refuse")
        } catch {
            XCTAssertEqual(error as? Trouble, Self.gone)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.path))
    }

    func testAddToStyleWithTheLibraryGoneWritesNothing() async throws {
        let (m, url) = try await madeThenLibraryGone()
        do {
            try await m.addToStyle("Punchy", from: url)
            XCTFail("should refuse")
        } catch {
            XCTAssertEqual(error as? Trouble, Self.gone)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.path))
    }

    func testMissingLibraryStillGenerates() async throws {
        defaults.set(dir.appendingPathComponent("gone").path, forKey: ContentLibrary.key)
        let answer = script, defaults = defaults, scripts = scripts
        let source = ScriptMaker.Source(
            run: { { _, _, _ in Data(answer.utf8) } }, fetch: { _ in "" }, reelLink: { _ in "" }, reelVideo: { _ in "" },
            canPullLinks: { false }, library: { ContentLibrary.picked(defaults) }, folder: { scripts }, defaults: defaults, today: { Date() })
        let m = ScriptMaker(source: source)
        m.refresh()
        XCTAssertTrue(m.libraryMissing)
        m.about = "notes"
        let url = await m.generate()
        XCTAssertNotNil(url)
    }

    func testCancel() async throws {
        slow = true
        let m = maker()
        m.about = "notes"
        let task = Task { await m.generate() }
        while calls.systems.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        m.cancel()
        let url = await task.value
        XCTAssertNil(url)
        XCTAssertNil(m.problem)
        XCTAssertNil(m.working)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scripts.path))
    }

    func testOnlyTheNewestHundredAreKept() async throws {
        let m = maker()
        m.about = "notes"
        var urls: [URL] = []
        for _ in 0..<102 { if let u = await m.generate() { urls.append(u) } }
        XCTAssertEqual(urls.count, 102)
        XCTAssertNil(m.made(urls[0]))
        XCTAssertNil(m.made(urls[1]))
        XCTAssertNotNil(m.made(urls[101]))
    }

    func testCantGenerateDuringATakeOrWhileWriting() {
        XCTAssertEqual(AppModel.cantGenerate(idle: false, writing: false), "Stop the take first")
        XCTAssertEqual(AppModel.cantGenerate(idle: false, writing: true), "Stop the take first")
        XCTAssertEqual(AppModel.cantGenerate(idle: true, writing: true), "Still writing a script")
        XCTAssertNil(AppModel.cantGenerate(idle: true, writing: false))
    }

    /// A take starting cancels Generate Again: no file, no problem.
    func testCancelAgain() async throws {
        let m = maker()
        m.about = "notes"
        let made = await m.generate()
        let first = try XCTUnwrap(made)
        slow = true
        let s = maker()
        let task = Task { await s.again(first) }
        while calls.systems.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(s.working)
        s.cancel()
        let url = await task.value
        XCTAssertNil(url)
        XCTAssertNil(s.problem)
        XCTAssertNil(s.working)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scripts.path), [first.lastPathComponent])
    }

    // MARK: The window's words

    private static let entries = ["Generate Script", "Rate a script", "Copy a style", "Content library folder"]

    private var scriptHelp: [HelpSection.Entry] { HelpCatalog.sections.first { $0.title == "Script" }?.entries ?? [] }

    func testHelpHasTheEntries() {
        let names = scriptHelp.map(\.name)
        for name in Self.entries { XCTAssertTrue(names.contains(name), name) }
    }

    func testNoEmDashes() {
        let found = scriptHelp.filter { Self.entries.contains($0.name) }
        XCTAssertEqual(found.count, Self.entries.count)
        for entry in found { XCTAssertFalse(entry.text.contains("\u{2014}"), entry.name) }
    }

    func testRefreshKeepsAPickThatStillExists() throws {
        try write("_Playbook/script-types/Apple.md", "A")
        try write("_Playbook/script-types/Rant.md", "R")
        let m = maker()
        m.type = "Rant"
        m.refresh()
        XCTAssertEqual(m.type, "Rant")
        try FileManager.default.removeItem(at: library.appendingPathComponent("_Playbook/script-types/Rant.md"))
        m.refresh()
        XCTAssertEqual(m.type, m.types[0].name)
        XCTAssertEqual(m.type, "Apple")
    }
}
