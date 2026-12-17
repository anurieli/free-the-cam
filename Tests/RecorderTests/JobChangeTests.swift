@testable import Document
@testable import Jobs
@testable import Recorder
import AppKit
import SwiftUI
import XCTest

/// "Say what to change", used as a person does: a click in the box, typing, then the arrow or Return. The window can't be seen: it is clear, and far off the screen.
@MainActor
final class JobChangeTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!

    override func setUp() async throws {
        root = fm.temporaryDirectory.appendingPathComponent("change-" + UUID().uuidString).resolvingSymlinksInPath()
        try Package.create(root.appendingPathComponent("Inbox.ftc"))
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    private func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }

    func testTheBoxSends() async throws {
        _ = NSApplication.shared
        let model = AppModel.shared, jobs = model.jobs, size = CGSize(width: 1440, height: 900)
        let found = try JobStore(root: root).make(Job(sentence: "Add overlays to this take, as my notes ask."), in: root.appendingPathComponent("Inbox.ftc"))
        try JobStore.change(found.folder) { $0.state = .toReview; $0.session = "s" }
        jobs.use(root, notes: root.appendingPathComponent("notes"))
        for _ in 0..<60 where jobs.all.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        jobs.open(found.id)
        model.room = .jobs
        let host = NSHostingView(rootView: MainView(model: model, prompter: model.prompter).environment(\.fit, Fit.of(size)).frame(width: size.width, height: size.height))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.alphaValue = 0
        w.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        w.orderFrontRegardless()
        defer { w.close(); jobs.close(); model.room = .record }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .seconds(1))
        func event(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        // A text box waits for the button to come up before it goes on.
        func click(_ p: CGPoint, text: Bool) async throws {
            if text { NSApp.postEvent(event(.leftMouseUp, p), atStart: false) }
            w.sendEvent(event(.leftMouseDown, p))
            if !text { w.sendEvent(event(.leftMouseUp, p)) }
            try await Task.sleep(for: .milliseconds(300))
        }
        func said() -> [String] { JobStore.read(found.folder)!.job.changes.map(\.text) }
        let field = try XCTUnwrap(all(host).compactMap { $0 as? NSTextField }.last(where: \.isEditable)), box = field.convert(field.bounds, to: nil)
        for x in [box.minX + 8, box.midX, box.maxX - 8] {
            w.makeFirstResponder(nil)
            try await click(CGPoint(x: x, y: box.midY), text: true)
            XCTAssertTrue(w.firstResponder is NSTextView, "A click in the box doesn't put you in it")
        }
        func type(_ words: String) throws {
            let editor = try XCTUnwrap(w.firstResponder as? NSTextView)
            editor.selectAll(nil)
            editor.insertText(words, replacementRange: editor.selectedRange())
        }
        let was = UserDefaults.standard.object(forKey: JobCenter.isOnKey)
        defer { UserDefaults.standard.set(was, forKey: JobCenter.isOnKey) }
        // Refused: it says why on the page, and what was typed stays.
        UserDefaults.standard.set(false, forKey: JobCenter.isOnKey)
        try type("Make the door slower")
        try await Task.sleep(for: .milliseconds(300))
        let arrow = CGPoint(x: box.maxX + 10 + 14, y: box.midY)
        try await click(arrow, text: false)
        XCTAssertEqual(jobs.refused?.id, found.id, "The arrow did nothing")
        XCTAssertEqual(field.stringValue, "Make the door slower")
        XCTAssertNil(w.attachedSheet)
    }
}
