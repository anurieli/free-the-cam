import AppKit
@testable import Recorder
import SwiftUI
import XCTest

/// The handles between the words, the video and the panel.
@MainActor
final class ColumnTests: XCTestCase {
    private var dir: URL!
    private let keys = [EditorColumns.words, EditorColumns.tall, EditorColumns.panel]
    private var was: [Any?] = []

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("columns-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        was = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() async throws {
        for (k, v) in zip(keys, was) { UserDefaults.standard.set(v, forKey: k) }
        EditorModel.footageStays = false
        try? FileManager.default.removeItem(at: dir)
    }

    func testThePanelStaysWithinTheWindow() {
        XCTAssertEqual(EditorColumns.panel(0, usual: 320, room: 1000, gap: 12), 320, "not dragged")
        XCTAssertEqual(EditorColumns.panel(500, usual: 320, room: 1000, gap: 12), 500)
        XCTAssertEqual(EditorColumns.panel(900, usual: 320, room: 1000, gap: 12), 728, "the video keeps some room")
        XCTAssertEqual(EditorColumns.panel(500, usual: 320, room: 300, gap: 12), 220, "a smaller window")
        XCTAssertEqual(ColumnGrip.dragged(from: 300, by: 50, edge: .trailing), 350)
        XCTAssertEqual(ColumnGrip.dragged(from: 300, by: 50, edge: .leading), 250)
        XCTAssertEqual(ColumnGrip.dragged(from: 300, by: 500, edge: .leading), 220)
        XCTAssertNil(EditorColumns.picked(EditorColumns.words))
    }

    /// Made-up mouse moves in a window that is never on the screen.
    func testDraggingTheHandles() async throws {
        _ = NSApplication.shared
        let model = AppModel.shared, size = CGSize(width: 1440, height: 900), out = ProcessInfo.processInfo.environment["BROLL_UI"], kept = model.footageRoom
        let library = LibraryModel(find: { FakeFootage.made() }, old: { [] }, patience: 5)
        library.reload()
        await library.settle()
        model.footageRoom = library
        model.room = .cutting
        defer { model.edit = nil; model.room = .record; model.footageRoom = kept }
        for (n, wide) in [(1, true), (2, false)] {
            let movie = try await DrawnTakes.make(dir, n, title: "Sizes", wide: wide), e = EditorModel(await TakeLibrary.item(movie))
            for _ in 0..<200 where !e.ready { try await Task.sleep(for: .milliseconds(50)) }
            e.inspector = .footage
            model.edit = e
            defer { e.close() }
            let host = FirstMouse(rootView: EditorView(model: model, edit: e).frame(width: size.width, height: size.height).background(.black).preferredColorScheme(.dark))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.alphaValue = 0
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            window.orderFrontRegardless()
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .seconds(1))

            func mouse(_ type: NSEvent.EventType, _ x: Double, clicks: Int = 1) async throws {
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: size.height - 300), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)))
                try await Task.sleep(for: .milliseconds(40))
            }
            func drag(_ x: Double, by d: Double) async throws {
                try await mouse(.leftMouseDown, x)
                for i in 1...4 { try await mouse(.leftMouseDragged, x + d * Double(i) / 4) }
                try await mouse(.leftMouseUp, x + d)
                try await Task.sleep(for: .milliseconds(200))
            }
            func shoot(_ name: String) throws {
                guard let out else { return }
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/columns-\(wide ? "wide" : "tall")-\(name).png"))
            }
            func saved(_ key: String) -> Double { EditorColumns.picked(key) ?? 0 }
            UserDefaults.standard.removeObject(forKey: EditorColumns.panel)
            try await Task.sleep(for: .milliseconds(200))
            try shoot("before")
            if wide {
                // 380 of words, then the gap. The panel is 320 at the right.
                try await drag(386, by: 100)
                XCTAssertEqual(saved(EditorColumns.words), 480, accuracy: 2)
                try await drag(size.width - 320 - 6, by: -80)
                XCTAssertEqual(saved(EditorColumns.panel), 400, accuracy: 2)
                try shoot("after")
                try await drag(486, by: -400)
                XCTAssertEqual(saved(EditorColumns.words), EditorColumns.least, "not too narrow to use")
                try await mouse(.leftMouseDown, 226)
                try await mouse(.leftMouseUp, 226)
                try await mouse(.leftMouseDown, 226, clicks: 2)
                try await mouse(.leftMouseUp, 226, clicks: 2)
                XCTAssertEqual(saved(EditorColumns.words), 0, "the usual width again")
            } else {
                let usual = 400.0, big = min(max(usual, (size.height - 62 - 56) * 9 / 16), size.width * 0.4)
                try await drag(size.width - big - 6, by: 100)
                XCTAssertEqual(saved(EditorColumns.tall), big - 100, accuracy: 3)
                try shoot("after")
            }
            model.edit = nil
        }
    }
}
