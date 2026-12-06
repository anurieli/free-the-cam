import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
@testable import Transcription

final class PrompterLineMatcherTests: XCTestCase {
    private let script = [
        "Building something is a dark maze.",
        "Nobody knows what it looks like and nobody knows the end.",
        "Make sure your next footstep is a hard one.",
        "When climbing a mountain you want to keep going up.",
        "The client picks someone else.",
        "Take the bucket and eat it now.",
        "Strawberries and cream after.",
    ]

    /// Speaks word by word as growing partials. Returns the line after each word.
    @discardableResult
    private func say(_ text: String, _ m: inout LineMatcher, after prefix: String = "") -> [Int] {
        var spoken = prefix.split(separator: " ").map(String.init)
        return text.split(separator: " ").map { word in
            spoken.append(String(word))
            let partial = spoken.joined(separator: " ")
            _ = m.update(transcript: partial)
            let settled = m.line
            XCTAssertNil(m.update(transcript: partial), "the same partial moved twice")
            return settled
        }
    }

    func testReadsStraightThrough() {
        var m = LineMatcher(lines: script)
        var expected = 0
        var prefix = ""
        for line in script.dropLast() {
            let at = say(line, &m, after: prefix)
            XCTAssertTrue(at.dropLast(2).allSatisfy { $0 == expected }, "early on \(line): \(at)")
            expected += 1
            XCTAssertEqual(at.last, expected, line)
            prefix += " " + line
        }
        say(script.last!, &m, after: prefix)
        XCTAssertEqual(m.line, script.count - 1)
    }

    func testMisheardSkippedAndAdLibbedWords() {
        var m = LineMatcher(lines: script)
        say("so um building some thing is a really dark maize okay", &m)
        XCTAssertEqual(m.line, 1)
        var n = LineMatcher(lines: script, line: 2)
        say("make sure you know what I mean guys your footstep is hard", &n)
        XCTAssertEqual(n.line, 3)
    }

    func testAdLibDoesNotMove() {
        var m = LineMatcher(lines: script, line: 2)
        say("and you know the thing is that it was what we were going to do and so on the way to it all", &m)
        say("yesterday my friend called about lunch and the weather in the park", &m)
        XCTAssertEqual(m.line, 2)
    }

    func testSkipsAheadOnStrongOverlapOnly() {
        var m = LineMatcher(lines: script)
        say("when climbing a mountain you want to keep", &m)
        XCTAssertEqual(m.line, 3)
        var tooFar = LineMatcher(lines: script)
        say("take the bucket and eat it now", &tooFar)
        XCTAssertEqual(tooFar.line, 0)
        var weak = LineMatcher(lines: script)
        say("a mountain of work", &weak)
        XCTAssertEqual(weak.line, 0)
    }

    func testNeverGoesBack() {
        var m = LineMatcher(lines: script, line: 3)
        say(script[0] + " " + script[1], &m)
        XCTAssertEqual(m.line, 3)
    }

    func testRepeatedLinesNeedRepeatedSpeech() {
        var m = LineMatcher(lines: ["Volume.", "Volume.", "Volume.", "End."])
        XCTAssertEqual(say("volume volume", &m), [1, 2])
    }

    func testRepeatedWordInsideLine() {
        var m = LineMatcher(lines: ["Take the bucket, eat the bucket.", "Next."])
        say("take the bucket", &m)
        XCTAssertEqual(m.line, 0)
        say("eat the bucket", &m, after: "take the bucket")
        XCTAssertEqual(m.line, 1)
    }

    func testManualMoveSpendsWhatWasHeard() {
        var m = LineMatcher(lines: script)
        say(script[0], &m)
        XCTAssertEqual(m.line, 1)
        m.reset(to: 0)
        XCTAssertNil(m.update(transcript: script[0]))
        say(script[0], &m, after: script[0])
        XCTAssertEqual(m.line, 1)
    }

    func testProgressSurvivesNewRequest() {
        var m = LineMatcher(lines: script)
        say("building something is", &m)
        m.beginTranscript()
        say("a dark maze", &m)
        XCTAssertEqual(m.line, 1)
    }

    func testSilentTranscriptRestart() {
        var m = LineMatcher(lines: script)
        say(script[0], &m)
        say("nobody knows what it looks like and nobody knows the end", &m)
        XCTAssertEqual(m.line, 2)
        say(script[2], &m)
        XCTAssertEqual(m.line, 3)
    }

    func testRevisionsDoNotDoubleAdvance() {
        var m = LineMatcher(lines: script)
        for partial in ["Bill", "Building", "Building some", "Building something is a dog", "Building something is a dark maze",
                        "Building something is a dark maze", "Building something is dark maze"] {
            _ = m.update(transcript: partial)
        }
        XCTAssertEqual(m.line, 1)
    }

    func testEmpty() {
        var m = LineMatcher(lines: [])
        XCTAssertNil(m.update(transcript: "hello there"))
        m.reset(to: 5)
        m.beginTranscript()
        var blank = LineMatcher(lines: ["...", "Hello world."])
        XCTAssertEqual(blank.update(transcript: "hello"), 1)
    }
}
