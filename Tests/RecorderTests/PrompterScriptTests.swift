import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
@testable import Transcription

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
}
