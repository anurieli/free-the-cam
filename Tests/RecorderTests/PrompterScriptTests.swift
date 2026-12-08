import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
@testable import Transcription

/// Takes a click in a window that is not in front.
private final class FirstMouse<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class PrompterScriptTests: XCTestCase {
    private func lines(_ text: String) -> [String] { PrompterScript(text: text, title: "t", url: nil).lines }

    func testMarkdownIsStripped() {
        let text = """
        ---
        type: draft
        tags:
          - x
        ---

        > [!nav] <- [[a/b/index|Home]]

        <!--
        Notes to self.
        -->
        # The **Title**

        *Some* __bold__ and [a link](https://x.com/a_(b)) to [[a/b|Display]] and [[c/d]]. ![alt](x.png)

        - [ ] First item
        2. Second snake_case item

        | a | b |
        |---|---|

        ```swift
        let x = 1 <!--
        ```
        ---
        > A quote.
        """
        XCTAssertEqual(lines(text), [
            "The Title", "Some bold and a link to Display and d.", "First item", "Second snake_case item", "A quote.",
        ])
    }

    func testWindowsLineEndings() {
        XCTAssertEqual(lines("---\r\na: b\r\n---\r\nHello.\r\n\r\nBye."), ["Hello.", "Bye."])
    }

    func testLeadingRuleIsNotFrontMatter() {
        XCTAssertEqual(lines("---\nHello there.\n---\nBye."), ["Hello there.", "Bye."])
    }

    func testSentences() {
        XCTAssertEqual(lines("It grew 3.5 times. Dr. Smith left at 5 p.m. We stayed."),
                       ["It grew 3.5 times.", "Dr. Smith left at 5 p.m.", "We stayed."])
        XCTAssertEqual(lines("I waited... and waited... Then it came, e.g. Monday."),
                       ["I waited... and waited...", "Then it came, e.g. Monday."])
        XCTAssertEqual(lines("\"Why?\" he asked. \"Because.\" No. Really!"),
                       ["\"Why?\" he asked.", "\"Because.\"", "No.", "Really!"])
    }

    func testWrappedProseIsJoinedAndShortLinesAreKept() {
        XCTAssertEqual(lines("Hook goes here\nSecond line here"), ["Hook goes here", "Second line here"])
        XCTAssertEqual(lines("one two\nthree four."), ["one two three four."])
    }

    func testLongLinesSplitAtNaturalPoints() {
        let text = "When I look back and ask what I would change about my short but lifelong attempt at making the world my oyster, the answer is one word."
        let out = lines(text)
        XCTAssertEqual(out.joined(separator: " "), text)
        XCTAssertTrue(out.allSatisfy { (3...12).contains($0.split(separator: " ").count) }, "\(out)")
        XCTAssertEqual(out.last, "the answer is one word.")
    }

    @MainActor func testModelMoves() {
        let name = "prompter-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = PrompterModel(defaults: defaults)
        var moves: [String] = []
        model.onMove = { moves.append("\($0)>\($1) \($2)") }
        model.next()
        model.load(PrompterScript(text: "One. Two. Three.", title: "t", url: nil))
        model.previous(); model.next(); model.jump(to: 99, how: .click); model.next(); model.back()
        XCTAssertEqual(moves, ["0>1 key", "1>2 click", "2>1 back"])
        model.rewind()
        XCTAssertEqual(model.currentLine, 0)
        model.rewind()
        XCTAssertEqual(model.rewinds, 2)  // also from the top, for one that was scrolled
        model.fontSize = 500
        model.layout = .overlay
        let again = PrompterModel(defaults: defaults)
        XCTAssertEqual(again.fontSize, 96)
        XCTAssertEqual(again.layout, .overlay)
        for _ in 0..<40 { again.smaller() }
        XCTAssertEqual(again.fontSize, 12)
        again.bigger()
        XCTAssertEqual(again.fontSize, 14)
    }

    func testBox() {
        let area = CGSize(width: 1000, height: 600), r = CGRect(x: 100, y: 100, width: 400, height: 200)
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        func by(_ x: Double, _ y: Double) -> CGSize { CGSize(width: x, height: y) }
        XCTAssertEqual(PrompterBox.moved(r, by: by(50, 30), in: area), box(150, 130, 400, 200))
        XCTAssertEqual(PrompterBox.moved(r, by: by(9000, -9000), in: area), box(600, 0, 400, 200))
        XCTAssertEqual(PrompterBox.moved(r, by: by(195, 96), in: area), box(300, 200, 400, 200))  // the middle
        XCTAssertEqual(PrompterBox.resized(r, 1, 1, by: by(100, 50), in: area), box(100, 100, 500, 250))
        XCTAssertEqual(PrompterBox.resized(r, 0, 0, by: by(-20, 40), in: area), box(80, 140, 420, 160))
        XCTAssertEqual(PrompterBox.resized(r, 1, 0.5, by: by(60, 99), in: area), box(100, 100, 460, 200))
        XCTAssertEqual(PrompterBox.resized(r, 0.5, 1, by: by(60, 99), in: area), box(100, 100, 400, 299))
        XCTAssertEqual(PrompterBox.resized(r, 0, 1, by: by(9000, 9000), in: area), box(280, 100, 220, 500))  // the right edge stays
        for size in [CGSize(width: 100, height: 60), CGSize(width: 300, height: 200), area] {
            let all = CGRect(origin: .zero, size: size)
            for (px, py) in [(0.0, 0.0), (1, 1), (0, 1), (1, 0)] {
                for d in [by(-9000, -9000), by(9000, 9000)] {
                    let start = PrompterBox().rect(in: size)
                    XCTAssertTrue(all.insetBy(dx: -0.01, dy: -0.01).contains(PrompterBox.resized(start, px, py, by: d, in: size)), "\(size) \(px) \(py)")
                    XCTAssertTrue(all.contains(PrompterBox(r, in: area).rect(in: size)))
                }
            }
        }
    }

    /// With a real mouse, in a window that is not on screen.
    @MainActor
    func testDragBox() async throws {
        let name = "prompter-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let prompter = PrompterModel(defaults: defaults), area = CGSize(width: 1000, height: 600)
        prompter.load(PrompterScript(text: "One line to read out. Another one that is a little longer. And a third.", title: "t", url: nil))
        prompter.layout = .overlay
        let host = FirstMouse(rootView: ScriptBox(model: AppModel.shared, prompter: prompter, area: area).frame(width: area.width, height: area.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: area), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .seconds(0.3))
        func drag(_ from: CGPoint, _ d: CGSize) async throws {
            for (i, type) in ([.leftMouseDown] + Array(repeating: .leftMouseDragged, count: 10) + [.leftMouseUp] as [NSEvent.EventType]).enumerated() {
                let k = Double(min(i, 10)) / 10, at = CGPoint(x: from.x + d.width * k, y: area.height - from.y - d.height * k)
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: i, clickCount: 1, pressure: 1)))
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        var want = PrompterBox().rect(in: area)
        func check(_ what: String) {
            let is_ = prompter.place.box.rect(in: area)
            for (a, b) in [(is_.minX, want.minX), (is_.minY, want.minY), (is_.maxX, want.maxX), (is_.maxY, want.maxY)] { XCTAssertEqual(a, b, accuracy: 1, what) }
        }
        try await drag(CGPoint(x: want.maxX - 5, y: want.maxY - 5), CGSize(width: -300, height: 60))
        want.size.width -= 300; want.size.height += 60
        check("corner")
        try await drag(CGPoint(x: want.midX, y: want.minY + 10), CGSize(width: 150, height: 120))
        want.origin.x += 150; want.origin.y += 120
        check("top bar")
        try await drag(CGPoint(x: want.midX, y: want.maxY - 40), CGSize(width: -60, height: 50))
        want.origin.x -= 60; want.origin.y += 50
        check("words")
        XCTAssertEqual(prompter.currentLine, 0, "a drag is not a click on a line")
        try await drag(CGPoint(x: want.minX + 3, y: want.midY), CGSize(width: 70, height: 0))
        want.origin.x += 70; want.size.width -= 70
        check("edge")
        XCTAssertEqual(PrompterModel(defaults: defaults).place.box, prompter.place.box)
        if let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] {
            for (i, size) in [want.size, PrompterBox.least, CGSize(width: 800, height: 216)].enumerated() {
                prompter.place.box = PrompterBox(CGRect(origin: CGPoint(x: 100, y: 50), size: size), in: area)
                try await Task.sleep(for: .seconds(0.4))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("box-\(i).png"))
            }
        }
        let top = prompter.place.box.rect(in: area)
        for click in 1...2 {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: top.midX, y: area.height - top.minY - 11), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 50 + click, clickCount: click, pressure: 1)))
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await Task.sleep(for: .seconds(0.3))
        XCTAssertEqual(prompter.place.box, PrompterBox(), "double-clicking the top bar")
        XCTAssertEqual(PrompterModel(defaults: defaults).place.box, PrompterBox())
    }
}
