@testable import Assist
import XCTest

/// Reading the person's content folder: script types, styles, and the playbook and voice files.
final class ContentLibraryTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ftc-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func write(_ path: String, _ text: String) throws {
        let file = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func testNoFolderGivesBuiltInTypesAndNoStyles() {
        let library = ContentLibrary(folder: nil)
        XCTAssertEqual(library.types().map(\.name), ["Educational", "Story", "News take"])
        XCTAssertTrue(library.styles().isEmpty)
        XCTAssertTrue(library.doctrine(short: true).isEmpty)
        XCTAssertFalse(library.missing)
        XCTAssertNil(library.feedbackFile)
        XCTAssertNil(library.stylesFolder)
    }

    func testTypeFilesBecomeTheMenu() throws {
        try write("_Playbook/script-types/Rant.md", "Rant text")
        try write("_Playbook/script-types/explainer.md", "Explainer text")
        try write("_Playbook/script-types/.hidden.md", "no")
        try write("_Playbook/script-types/notes.pdf", "no")
        let types = ContentLibrary(folder: dir).types()
        XCTAssertEqual(types.map(\.name), ["explainer", "Rant"])
        XCTAssertEqual(types.map(\.text), ["Explainer text", "Rant text"])
    }

    func testStylesComeFromTheirFolder() throws {
        try write("_Playbook/script-styles/Calm.txt", "Calm")
        let library = ContentLibrary(folder: dir)
        XCTAssertEqual(library.styles(), [ContentLibrary.Choice(name: "Calm", text: "Calm")])
        XCTAssertEqual(library.stylesFolder, dir.appendingPathComponent("_Playbook/script-styles"))
        XCTAssertEqual(library.feedbackFile, dir.appendingPathComponent("_Playbook/script-feedback.md"))
    }

    func testEmptyTypesFolderFallsBack() {
        let library = ContentLibrary(folder: dir)
        XCTAssertEqual(library.types().map(\.name), ["Educational", "Story", "News take"])
        XCTAssertFalse(library.missing)
    }

    func testDoctrineByLength() throws {
        for name in ["_Playbook/scripts.md", "_Playbook/hooks.md", "_Playbook/video.md", "_Playbook/long-form.md", "voice/voice-fingerprint.md", "voice/anti-ai-detection.md"] {
            try write(name, "text of \(name)")
        }
        let library = ContentLibrary(folder: dir)
        XCTAssertEqual(library.doctrine(short: true).map(\.name), ["scripts.md", "hooks.md", "video.md", "voice-fingerprint.md", "anti-ai-detection.md"])
        XCTAssertEqual(library.doctrine(short: false).map(\.name), ["scripts.md", "hooks.md", "long-form.md", "voice-fingerprint.md", "anti-ai-detection.md"])
        XCTAssertEqual(library.doctrine(short: true).first?.text, "text of _Playbook/scripts.md")
    }

    func testFrontMatterIsStripped() throws {
        try write("_Playbook/scripts.md", "---\ntype: reference\n---\nBody")
        try write("_Playbook/script-types/Rant.md", "---\ntype: x\n---\n\nRant body\n")
        let library = ContentLibrary(folder: dir)
        XCTAssertEqual(library.doctrine(short: true).first?.text, "Body")
        XCTAssertEqual(library.types().first?.text, "Rant body")
    }

    func testFrontMatterIsStrippedFromCRLFFiles() throws {
        try write("_Playbook/script-types/Rant.md", "---\r\ntype: x\r\n---\r\nRant body\r\n")
        XCTAssertEqual(ContentLibrary(folder: dir).types().first?.text, "Rant body")
    }

    func testSameNameTwiceIsOneChoiceAndMarkdownWins() throws {
        try write("_Playbook/script-styles/Rant.txt", "TEXT")
        try write("_Playbook/script-styles/Rant.md", "MARKDOWN")
        let styles = ContentLibrary(folder: dir).styles()
        XCTAssertEqual(styles, [ContentLibrary.Choice(name: "Rant", text: "MARKDOWN")])
    }

    func testFrontMatterSplitKeepsTheHead() {
        let split = ContentLibrary.frontMatter("---\nsource: x\n---\nBody\n")
        XCTAssertEqual(split.head, "---\nsource: x\n---\n")
        XCTAssertEqual(split.body, "Body\n")
        let none = ContentLibrary.frontMatter("Just body\n---\n")
        XCTAssertEqual(none.head, "")
        XCTAssertEqual(none.body, "Just body\n---\n")
    }

    func testMissingFolder() {
        let library = ContentLibrary(folder: dir.appendingPathComponent("not-there"))
        XCTAssertTrue(library.missing)
        XCTAssertEqual(library.types().map(\.name), ["Educational", "Story", "News take"])
    }

    func testHugeAndBinaryFilesAreSkipped() throws {
        try write("_Playbook/scripts.md", String(repeating: "a", count: ContentLibrary.largest + 1))
        try Data([0xFF, 0xFE, 0x00]).write(to: dir.appendingPathComponent("_Playbook/hooks.md"))
        try write("_Playbook/video.md", "")
        XCTAssertTrue(ContentLibrary(folder: dir).doctrine(short: true).isEmpty)
    }

    func testPickedReadsThePathFromDefaults() throws {
        let suite = "ftc-library-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(ContentLibrary.picked(defaults).folder)
        defaults.set("", forKey: ContentLibrary.key)
        XCTAssertNil(ContentLibrary.picked(defaults).folder)
        defaults.set(dir.path, forKey: ContentLibrary.key)
        XCTAssertEqual(ContentLibrary.picked(defaults).folder?.path, dir.path)
    }

    func testAudiencesComeFromTheirFolder() throws {
        try write("_Playbook/script-audiences/Founders.md", "Founders text")
        try write("_Playbook/script-audiences/agencies.txt", "Agencies text")
        try write("_Playbook/script-audiences/.hidden.md", "no")
        let library = ContentLibrary(folder: dir)
        XCTAssertEqual(library.audiences().map(\.name), ["agencies", "Founders"])
        XCTAssertEqual(library.audiences().map(\.text), ["Agencies text", "Founders text"])
    }

    func testNoAudiencesWithoutAFolderOrFiles() {
        XCTAssertTrue(ContentLibrary(folder: nil).audiences().isEmpty)
        XCTAssertTrue(ContentLibrary(folder: dir).audiences().isEmpty)
    }
}
