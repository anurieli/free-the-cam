@testable import Assist
@testable import Document
@testable import Editing
import XCTest

/// Tries at the same line, put together as one group. Nothing here asks a model or plays a sound.
final class RetakeGroupTests: XCTestCase {
    private func rule(_ text: String) -> Timeline {
        var t = Timeline()
        t.suggest(t.repeats(in: RepeatsTests.words(text), .init()), why: "Repeat", in: 600)
        return t
    }

    private func cut(_ start: Double, _ end: Double, keep: (Double, Double), group: UUID? = nil, better: String? = nil) -> Timeline.Cut {
        .init(start: start, end: end, why: "Repeat", on: false, hint: .init(reason: "Said again", keep: .init(start: keep.0, end: keep.1), group: group, better: better))
    }

    private let line = "The first rule is to sleep."

    func testTwoThreeAndFourTries() {
        let two = Retakes.groups(rule("Most people think you need a big camera. / Most people think you need an expensive camera.").cuts)
        XCTAssertEqual(two.count, 1)
        XCTAssertEqual(two[0].tries.count, 2)
        XCTAssertEqual(two[0].title, "Said twice, kept the last")
        XCTAssertEqual(two[0].tries.map(\.kept), [false, true])
        let three = Retakes.groups(rule("The first rule is to sleep. / The first rule is sleep. / The first rule is to sleep more.").cuts)
        XCTAssertEqual(three.count, 1)
        XCTAssertEqual(three[0].tries.count, 3)
        XCTAssertEqual(three[0].cuts.count, 2)
        XCTAssertEqual(three[0].title, "Said 3 times, kept the last")
        XCTAssertEqual(three[0].tries.map(\.kept), [false, false, true])
        let four = Retakes.groups(rule("The first rule is to sleep. / The first rule is sleep. / The first rule is to sleep. / The first rule is to sleep more.").cuts)
        XCTAssertEqual(four.count, 1)
        XCTAssertEqual(four[0].title, "Said 4 times, kept the last")
        XCTAssertEqual(four[0].tries.filter(\.kept).count, 1)
        XCTAssertEqual(Retakes.count(rule("The first rule is to sleep. / The first rule is sleep. / The first rule is to sleep more.").cuts), 1, "the number counts groups")
    }

    /// A model gives each cut its own group id, or has one cut keep the next cut, so the links are the ranges.
    func testFindsThatOnlyShareARange() {
        let a = cut(0, 3, keep: (6, 9)), b = cut(3.2, 6, keep: (6.05, 9))
        XCTAssertEqual(Retakes.groups([a, b]).map(\.tries.count), [3], "both keep the same one")
        let chainA = cut(0, 3, keep: (3.1, 6)), chainB = cut(3.1, 6, keep: (6.2, 9))
        let g = Retakes.groups([chainA, chainB])
        XCTAssertEqual(g.count, 1)
        XCTAssertEqual(g[0].tries.map(\.kept), [false, false, true], "A keeps B and B keeps C: C stays")
        XCTAssertEqual(g[0].kept, .init(start: 6.2, end: 9))
        let far = cut(40, 43, keep: (46, 49))
        XCTAssertEqual(Retakes.groups([a, b, far]).count, 2, "another line is another group")
        XCTAssertEqual(Retakes.rows([far, a, b]).map(\.start), [0, 40])
        let plain = Timeline.Cut(start: 20, end: 22, why: "Repeat", on: false, hint: .init(reason: "Said twice"))
        let rows = Retakes.rows([a, plain, b])
        XCTAssertEqual(rows.count, 2, "a cut with nothing to keep is a row of its own")
        XCTAssertEqual(Retakes.count([a, plain, b]), 2)
    }

    func testNothingToGroup() {
        let a = cut(0, 3, keep: (0.5, 3.5))
        XCTAssertEqual(Retakes.groups([a, cut(0.2, 3, keep: (6, 9))]), [], "two cuts on the same stretch are not two tries")
        let loop = [cut(0, 3, keep: (3, 6)), cut(3, 6, keep: (0, 3))]
        XCTAssertEqual(Retakes.groups(loop), [], "if every try is cut, none is kept")
        XCTAssertEqual(Retakes.groups([]), [])
    }

    /// The last try is broken off, so the whole one before it stays.
    func testIncompleteLastTryIsNotKept() {
        let t = rule("Put the phone by a window every time. / Put the phone by")
        let g = Retakes.groups(t.cuts)
        XCTAssertEqual(g.count, 1)
        XCTAssertEqual(g[0].tries.map(\.kept), [true, false])
        XCTAssertEqual(g[0].title, "Said twice, kept the first")
        let three = Retakes.groups(rule("The first rule is to sleep more. / The first rule is to sleep a lot. / The first rule is to").cuts)
        XCTAssertEqual(three[0].tries.map(\.kept), [false, true, false], "the broken off one is cut, the last whole one stays: \(three[0].tries)")
    }

    func testKeepThisOne() throws {
        var t = rule("The first rule is to sleep. / The first rule is sleep. / The first rule is to sleep more. / Then go outside.")
        let g = Retakes.groups(t.cuts)[0], first = g.cuts[0], second = g.cuts[1], kept = g.kept
        t.keepInstead(first.id)
        let after = Retakes.groups(t.cuts)
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after[0].tries.map(\.kept), [true, false, false], "the first one stays now")
        XCTAssertEqual(after[0].tries.count, 3)
        XCTAssertEqual(after[0].kept.start, first.start)
        let moved = try XCTUnwrap(t.cuts.first { $0.id == first.id })
        XCTAssertEqual(moved.start, kept.start, "the one that stayed is cut in its place")
        XCTAssertEqual(t.cuts.count, 2)
        XCTAssertTrue(t.cuts.allSatisfy { $0.hint?.keep?.start == first.start })
        XCTAssertEqual(t.cuts.first { $0.id == second.id }?.hint?.reason, "Said again at " + Timeline.clock(first.start))
        // Back to the last one.
        let last = try XCTUnwrap(after[0].cuts.first { $0.start == kept.start })
        t.keepInstead(last.id)
        XCTAssertEqual(Retakes.groups(t.cuts)[0].tries.map(\.kept), [false, false, true])
    }

    func testKeepThisOneWhenTheCutsOnlyShareARange() throws {
        var cuts = [cut(0, 3, keep: (6, 9), group: UUID()), cut(3.2, 6, keep: (6, 9), group: UUID())]
        let middle = cuts[1].id
        Retakes.keep(middle, in: &cuts)
        let g = Retakes.groups(cuts)
        XCTAssertEqual(g.count, 1)
        XCTAssertEqual(g[0].tries.map(\.kept), [false, true, false])
        XCTAssertEqual(g[0].kept.start, 3.2)
        XCTAssertEqual(cuts.map(\.start).sorted(), [0, 6])
        XCTAssertEqual(Set(cuts.compactMap(\.hint?.group)).count, 1, "they belong together now")
        // A chain, and the first one is picked.
        var chain = [cut(0, 3, keep: (3.1, 6)), cut(3.1, 6, keep: (6.2, 9))]
        let first = chain[0].id
        Retakes.keep(first, in: &chain)
        XCTAssertEqual(Retakes.groups(chain)[0].tries.map(\.kept), [true, false, false])
        XCTAssertNil(Retakes.keep(UUID(), in: &chain))
    }

    func testTheAIsNoteIsOnlyANote() throws {
        var cuts = [cut(0, 3, keep: (3.1, 6), better: "The first one is clearer"), cut(3.1, 6, keep: (6.2, 9))]
        let g = try XCTUnwrap(Retakes.groups(cuts).first)
        XCTAssertEqual(g.better, "The first one is clearer")
        XCTAssertEqual(g.tries.map(\.kept), [false, false, true], "the last try stays")
        Retakes.keep(cuts[0].id, in: &cuts)
        XCTAssertNil(Retakes.groups(cuts)[0].better, "once the person chose, the note is gone")
    }

    func testFileStaysTheSame() throws {
        let old = #"{"reason":"Said again","keep":{"start":1,"end":2},"group":"00000000-0000-0000-0000-000000000001"}"#
        let hint = try JSONDecoder().decode(Timeline.Hint.self, from: Data(old.utf8))
        XCTAssertNil(hint.better)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(hint), as: UTF8.self).contains("better"), "nothing new is written when there is none")
        var with = hint
        with.better = "Shorter"
        XCTAssertEqual(try JSONDecoder().decode(Timeline.Hint.self, from: JSONEncoder().encode(with)), with)
    }

    // MARK: What the AI says

    private func words() -> [Word] { RepeatsTests.words("a b c d e f g h i j k l") }

    func testTheAnswerMayLeaveOutTheNote() async throws {
        let w = words()
        let without = #"{"retakes":[{"first":0,"last":1,"keepFirst":2,"keepLast":3,"kind":"retake","confidence":"sure","reason":"Said again"}]}"#
        let r = try await RetakeReader.read(w, run: { _, _, _ in Data(without.utf8) }, check: false) { _ in }
        XCTAssertEqual(r.found.count, 1)
        XCTAssertNil(r.found[0].better)
        let peaks = [Float](repeating: 0.3, count: 4000)
        XCTAssertNil(RetakeReader.suggestions(r.found, in: w, peaks: peaks, rate: 100)[0].hint.better)
        let with = #"{"retakes":[{"first":0,"last":1,"keepFirst":2,"keepLast":3,"kind":"retake","confidence":"sure","reason":"Said again","better":"The first try is cleaner"},{"first":6,"last":7,"keepFirst":8,"keepLast":9,"kind":"retake","confidence":"sure","reason":"Said again","better":"  "}]}"#
        let b = try await RetakeReader.read(w, run: { _, _, _ in Data(with.utf8) }, check: false) { _ in }
        let made = RetakeReader.suggestions(b.found, in: w, peaks: peaks, rate: 100)
        XCTAssertEqual(made.map(\.hint.better), ["The first try is cleaner", nil], "a blank note is none")
    }

    func testTheNoteIsInTheFixedFormat() {
        XCTAssertTrue(RetakeReader.tail.contains("better"), "the answer's format is in code, not in the part people edit")
        XCTAssertFalse(RetakeReader.standard.contains("better"))
        let props = (((RetakeReader.schema["properties"] as? [String: Any])?["retakes"] as? [String: Any])?["items"] as? [String: Any])?["properties"] as? [String: Any]
        XCTAssertNotNil(props?["better"])
    }
}
