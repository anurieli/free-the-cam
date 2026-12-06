@testable import Recorder
import AppKit
import SwiftUI
import XCTest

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
    func testShots() throws {
        guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { throw XCTSkip("no RECORDER_SHOTS") }
        _ = NSApplication.shared
        let model = AppModel.shared
        let editor = ScriptEditor(file: nil)
        let views: [(String, AnyView, NSSize)] = [
            ("howto", AnyView(HowToOverlay(model: model)), NSSize(width: 1500, height: 920)),
            ("howto-small", AnyView(HowToOverlay(model: model)), NSSize(width: 1180, height: 720)),
            ("scrap", AnyView(MarkSettingsView(settings: model.markSettings, panel: .scrap)), NSSize(width: 330, height: 200)),
            ("header", AnyView(PrompterHeader(voice: model.voice)), NSSize(width: 420, height: 38)),
            ("editor", AnyView(ScriptEditorView(editor: editor, model: model)), NSSize(width: 760, height: 600)),
        ]
        for (name, view, size) in views {
            let host = NSHostingView(rootView: view.preferredColorScheme(.dark).background(Color.windowBack))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            host.frame.size = size
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).png"))
        }
    }
}
