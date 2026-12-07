import XCTest
@testable import Document
@testable import Editing

final class RepeatsTests: XCTestCase {
    /// Words a third of a second apart. "/" is a pause of a second.
    static func words(_ text: String, from: Double = 0) -> [Word] {
        var t = from, out: [Word] = []
        for w in text.split(separator: " ") {
            if w == "/" { t += 1; continue }
            out.append(.init(text: String(w), start: t, end: t + 0.3))
            t += 0.33
        }
        return out
    }

    private func found(_ text: String, _ rule: Repeats.Rule = .init()) -> [[String]] {
        let w = Self.words(text)
        return Repeats.find(in: w, rule).map { f in f.tries.enumerated().map { (i, r) in (i == f.keep ? "*" : "") + w[r].map(\.text).joined(separator: " ") } }
    }

    func testTries() {
        // Said twice, the last one whole.
        XCTAssertEqual(found("Most people think you need a big camera. / Most people think you need an expensive camera."),
                       [["Most people think you need a big camera.", "*Most people think you need an expensive camera."]])
        // Broken off, then started over, with no pause.
        XCTAssertEqual(found("So what I do is so what I do is put the phone by a window."), [["So what I do is", "*so what I do is put the phone by a window."]])
        // The last one is broken off, so the one before stays.
        XCTAssertEqual(found("Put the phone by a window every time. / Put the phone by"), [["*Put the phone by a window every time.", "Put the phone by"]])
        // Three tries, with something else in between.
        XCTAssertEqual(found("The first rule is to sleep. / Wait, sorry about that. / The first rule is sleep. / The first rule is to sleep more."),
                       [["The first rule is to sleep.", "The first rule is sleep.", "*The first rule is to sleep more."]])
    }

    func testNotTries() {
        XCTAssertEqual(found("I like the red one. / You can walk to the store. / Nobody knows what happened."), [])
        XCTAssertEqual(found("There are no experts. / There are no managers. / Very very very good."), [])
        XCTAssertEqual(found(""), [])
        XCTAssertEqual(found("One"), [])
    }

    func testRule() {
        let far = "Most people think you need a camera. " + String(repeating: "/ ", count: 70) + "Most people think you need a camera."
        XCTAssertEqual(found(far), [])
        XCTAssertEqual(found(far, .init(within: 120)).count, 1)
        let loose = "The best light comes from a big window. / The best sound comes from a small room."
        XCTAssertEqual(found(loose), [])
        XCTAssertEqual(found(loose, .init(alike: 0.5)).count, 1)
    }

    func testSuggestions() throws {
        let words = Self.words("The first rule is to sleep. / The first rule is sleep. / The first rule is to sleep more. / Then go.")
        var t = Timeline()
        let all = t.repeats(in: words, .init())
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(t.suggest(all, why: "Repeat", in: 60), 2)
        // Nothing is cut yet.
        XCTAssertEqual(t.kept(in: 60), [.init(start: 0, end: 60)])
        XCTAssertTrue(t.cuts.allSatisfy(\.isSuggestion))
        XCTAssertEqual(try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(t)), t)
        // Looking again doesn't add them again.
        XCTAssertEqual(t.suggest(t.repeats(in: words, .init()), why: "Repeat", in: 60), 2)
        XCTAssertEqual(t.cuts.count, 2)
        // The first one stays instead: the last one is cut, and the middle one knows.
        let first = t.cuts[0], keep = try XCTUnwrap(first.hint?.keep)
        t.keepInstead(first.id)
        XCTAssertEqual(t.cuts.map(\.start), [t.cuts[0].start, keep.start])
        XCTAssertTrue(t.cuts.allSatisfy { $0.hint?.keep?.start == 0 })
        // Turned on, it's a cut like any other, and isn't suggested again.
        t.cuts[0].on = true
        XCTAssertTrue(t.isCut(words[6]))
        XCTAssertEqual(t.suggest(t.repeats(in: words, .init()), why: "Repeat", in: 60), 1)
        XCTAssertEqual(t.cuts.filter(\.on).count, 1)
    }

    func testReal() throws {
        guard let path = ProcessInfo.processInfo.environment["RECORDER_WORDS"] else { throw XCTSkip("no RECORDER_WORDS") }
        let w = try JSONDecoder().decode([Word].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        for f in Repeats.find(in: w) {
            print("GROUP")
            for (i, r) in f.tries.enumerated() { print("  ", i == f.keep ? "KEEP" : "cut ", Int(w[r.lowerBound].start), w[r].map(\.text).joined(separator: " ")) }
        }
    }
}
