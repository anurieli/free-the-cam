import AppKit
import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
@testable import Transcription

final class ScriptFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testNewScriptNeverOverwrites() throws {
        let a = try ScriptFile.create(title: "Take/one", text: "First.", in: folder)
        let b = try ScriptFile.create(title: "Take/one", text: "Second.", in: folder)
        XCTAssertEqual(a.lastPathComponent, "Take-one.md")
        XCTAssertEqual(b.lastPathComponent, "Take-one 2.md")
        XCTAssertEqual(try ScriptFile(a).text, "First.")
        XCTAssertEqual(ScriptFile.fileName(" .. "), "Untitled script")
    }

    func testSavesBackThroughALink() throws {
        let real = try ScriptFile.create(title: "real", text: "One.", in: folder)
        let link = folder.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try ScriptFile(link).save("Two.")
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "Two.")
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
    }

    func testRefusesToSaveOverSomeoneElsesChange() throws {
        let url = try ScriptFile.create(title: "x", text: "One.", in: folder)
        let file = try ScriptFile(url)
        try Data("Theirs.".utf8).write(to: url)
        XCTAssertThrowsError(try file.save("Mine."))
        XCTAssertEqual(try ScriptFile(url).text, "Theirs.")
    }

    func testPlaceIsKept() {
        let old = ["a", "b", "c", "d"]
        XCTAssertEqual(ScriptFile.place(of: 2, from: old, to: old), 2)
        XCTAssertEqual(ScriptFile.place(of: 2, from: old, to: ["new", "a", "b", "c", "d"]), 3)
        XCTAssertEqual(ScriptFile.place(of: 2, from: old, to: ["a", "b", "new", "c", "d"]), 3)
        XCTAssertEqual(ScriptFile.place(of: 2, from: old, to: ["b", "c", "d"]), 1)
        XCTAssertEqual(ScriptFile.place(of: 2, from: old, to: ["a", "b", "C!", "d"]), 2)
        XCTAssertEqual(ScriptFile.place(of: 3, from: old, to: ["a"]), 0)
    }

    func testDocsCarryTheHelpText() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let docs = try String(contentsOf: root.appendingPathComponent("docs/CAPABILITIES.md"), encoding: .utf8)
        XCTAssertTrue(docs.contains(HelpCatalog.markdown), "Put this in CAPABILITIES.md:\n\(HelpCatalog.markdown)")
        XCTAssertNil(HelpCatalog.markdown.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{2013}\u{2014};")))
    }

    @MainActor
    func testMarkSettingsPersist() {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let a = MarkSettings(defaults: defaults)
        XCTAssertEqual(a.scrap, ScrapRule())
        a.scrap.gap = 0.8
        a.cutOutBack = 1
        a.backLines = 3
        let b = MarkSettings(defaults: defaults)
        XCTAssertEqual(b.scrap, ScrapRule(window: 30, fallback: 10, gap: 0.8))
        XCTAssertEqual([b.cutInBack, b.cutOutBack, Double(b.backLines)], [0, 1, 3])
    }

    /// Writes pictures of the views when RECORDER_SHOTS names a folder.
    @MainActor
    func testShots() async throws {
        guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { throw XCTSkip("no RECORDER_SHOTS") }
        _ = NSApplication.shared
        let model = AppModel.shared
        let editor = ScriptEditor(file: nil)
        var extra: [(String, AnyView, NSSize)] = []
        if let path = ProcessInfo.processInfo.environment["RECORDER_TAKE"] {
            let (takes, _) = await TakeLibrary.scan(URL(fileURLWithPath: path))
            let edit = EditorModel(try XCTUnwrap(takes.first))
            try await Task.sleep(for: .seconds(4))
            edit.seek(1); edit.markIn(); edit.seek(2.5); edit.markOut()
            edit.seek(4); edit.split(); edit.seek(5); edit.star(); edit.select(at: 5); edit.silence()
            XCTAssertNil(edit.problem)
            XCTAssertEqual(edit.editedLength, edit.length - 1.5, accuracy: 0.05)
            edit.togglePlay()
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertGreaterThan(edit.head.time, 5.5)
            edit.pause()
            edit.seek(0.5); edit.togglePlay()
            try await Task.sleep(for: .seconds(1.5))  // plays over the cut
            XCTAssertGreaterThan(edit.head.time, 2.5)
            edit.pause()
            edit.toggleClean()
            try await Task.sleep(for: .seconds(3))
            XCTAssertTrue(edit.ready)
            XCTAssertNil(edit.problem)
            let library = TakeLibrary(root: URL(fileURLWithPath: path))
            library.reload()
            try await Task.sleep(for: .seconds(2))
            extra = [("edit", AnyView(VStack(spacing: 1) {
                HStack(spacing: 1) {
                    TakesList(model: model, library: library, clock: model.clock).frame(width: 240)
                    EditorView(model: model, edit: edit)
                }
                EditorBar(model: model, edit: edit)
            }), NSSize(width: 1500, height: 820))]
        }
        let views: [(String, AnyView, NSSize)] = [
            ("howto", AnyView(HowToOverlay(model: model)), NSSize(width: 1500, height: 920)),
            ("howto-small", AnyView(HowToOverlay(model: model)), NSSize(width: 1180, height: 720)),
            ("scrap", AnyView(MarkSettingsView(settings: model.markSettings, panel: .scrap)), NSSize(width: 330, height: 200)),
            ("header", AnyView(PrompterHeader(voice: model.voice)), NSSize(width: 420, height: 38)),
            ("editor", AnyView(ScriptEditorView(editor: editor, model: model)), NSSize(width: 760, height: 600)),
        ]
        for (name, view, size) in views + extra {
            let host = NSHostingView(rootView: view.preferredColorScheme(.dark).background(Color.windowBack))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            host.frame.size = size
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .seconds(0.5))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).png"))
        }
    }

    /// Every tooltip leads somewhere, and the ? key finds it.
    @MainActor
    func testHelpLinks() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/App")
        var found = 0
        for case let file as URL in FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)! where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for m in text.matches(of: #/(?:\.howTo\(|HelpCatalog\.tip\(|help: )"([^"]+)"/#) {
                found += 1
                XCTAssertNotNil(HelpCatalog.section(of: String(m.1)), "\(file.lastPathComponent): \(m.1)")
            }
        }
        XCTAssertGreaterThan(found, 40)
        let names = HelpCatalog.sections.flatMap(\.entries).map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "Two entries with one name")
    }
}
