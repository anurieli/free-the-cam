@testable import Document
@testable import Editing
@testable import Interop
import XCTest

/// Laying a clip over a sentence, and finding one, without a window.
final class CoverTests: XCTestCase {
    private func words(_ all: (String, Double, Double)...) -> [Word] { all.map { Word(text: $0.0, start: $0.1, end: $0.2) } }
    private lazy var said = words(("I", 0, 0.2), ("plant.", 0.2, 0.8), ("First", 1, 1.3), ("the", 1.3, 1.5), ("beds.", 1.5, 2), ("Then", 4, 4.3), ("rest", 4.3, 5))
    private func clip(_ length: Double, from: Double = 0, _ id: String = "c1") -> Cover { Cover(.library(id), name: "Dirt road", from: from, length: length) }

    func testASentenceEndsAtAStopAPauseAndACut() {
        var t = Timeline()
        XCTAssertEqual(t.sentence(around: 3, in: said), 2..<5)
        XCTAssertEqual(t.sentence(around: 0, in: said), 0..<2)
        XCTAssertEqual(t.sentence(around: 6, in: said), 5..<7, "after the pause")
        XCTAssertNil(t.sentence(around: 9, in: said))
        t.cuts = [.init(start: 1.3, end: 1.5, why: "Filler")]
        XCTAssertNil(t.sentence(around: 3, in: said), "a cut word can't be covered")
        XCTAssertEqual(t.sentence(around: 4, in: said), 4..<5)
        XCTAssertEqual(t.span(of: 2..<5, in: said), .init(start: 1, end: 2), "words picked across a cut")
        var added = said
        added[3].cut = UUID()
        XCTAssertNil(Timeline().sentence(around: 3, in: added), "nothing can be laid over an added part")
    }

    func testACoverIsAnIdAPlaceAndALength() throws {
        var t = Timeline()
        let id = t.cover(clip(30, from: 4), over: .init(start: 1, end: 3))
        let l = try XCTUnwrap(t.layer(id))
        XCTAssertEqual([l.start, l.end, l.from], [1, 3, 4])
        XCTAssertEqual([l.clip, l.name, l.by], ["c1", "Dirt road", Layer.you])
        XCTAssertNil(l.asset)
        XCTAssertEqual(t.libraryClips, ["c1"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(l), as: UTF8.self).contains("/"), "never a path")
    }

    func testAShortClipCoversWhatItCanAndAMomentNearTheEndStartsEarlier() throws {
        var t = Timeline()
        var id = t.cover(clip(1.5), over: .init(start: 1, end: 3))
        let short = try XCTUnwrap(t.layer(id))
        XCTAssertEqual(short.end, 2.5)
        t = Timeline()
        id = t.cover(clip(10, from: 9.5), over: .init(start: 1, end: 3))
        let late = try XCTUnwrap(t.layer(id))
        XCTAssertEqual([late.from, late.end], [8, 3])
    }

    func testAnotherClipOnACoveredSentenceTakesItsPlace() throws {
        var t = Timeline()
        let id = t.cover(clip(30), over: .init(start: 1, end: 3))
        t.changeLayer(id) { $0.box = .init(x: 0.5, y: 0, width: 0.5, height: 0.5) }
        XCTAssertEqual(t.cover(Cover(.made(.init(job: "j1", file: "made-road.mp4")), name: "A road", length: 5), over: .init(start: 1.1, end: 2.8)), id)
        let l = try XCTUnwrap(t.layer(id))
        XCTAssertEqual(t.layers?.count, 1)
        XCTAssertNil(l.clip)
        XCTAssertEqual(l.asset, .init(job: "j1", file: "made-road.mp4"))
        XCTAssertEqual([l.start, l.end, l.box.width], [1, 3, 0.5], "its place and size stay")
        XCTAssertEqual(t.libraryClips, [], "a made clip isn't the library's")
        XCTAssertNotEqual(t.cover(clip(30), over: .init(start: 4, end: 5)), id)
    }

    // MARK: search_footage

    func testAnAIProgramSeesWhatIsInTheClipsAndNotWhereTheyAre() async throws {
        let f = FakeFootage.archived(archive: false), room = FootageRoom(f)
        let hits = try await room.search(.init(words: "tomatoes"))
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hits.map(\.id), ["a"])
        XCTAssertEqual([hit.title, hit.sections.first, hit.tags.first], ["Harvest plan", "Talking", "keep"])
        XCTAssertEqual(hit.length, 12.5)
        XCTAssertEqual(hit.usedIn, ["Spring film", "Short one"])
        XCTAssertEqual(hit.moments, [.init(start: 5, text: "tomatoes first.")])
        for h in try await room.search(.init(words: "")) { XCTAssertFalse("\(h)".contains("/"), "no path in \(h)"); XCTAssertFalse("\(h)".contains("Films")) }
        XCTAssertTrue(f.calls.allSatisfy { ["clips", "transcript"].contains($0[0]) }, "only reads")
    }

    func testSearchBySectionNotUsedAndHalfOfTheWords() async throws {
        let room = FootageRoom(FakeFootage.archived(archive: false))
        func ids(_ q: FootageQuestion) async throws -> [String] { try await room.search(q).map(\.id) }
        var r = try await ids(.init(words: "", section: "b-roll"))
        XCTAssertEqual(Set(r), ["b", "c"])
        r = try await ids(.init(words: "", section: "B-roll", unused: true))
        XCTAssertEqual(r, ["b"])
        r = try await ids(.init(words: "cafe window at night"))
        XCTAssertEqual(r.first, "b", "the one with the most words, when none has them all")
        r = try await ids(.init(words: "old harvest"))
        XCTAssertFalse(r.contains("z"), "Its drive isn't plugged in, so it would show nothing")
        r = try await ids(.init(words: "submarine"))
        XCTAssertEqual(r, [])
        r = try await ids(.init(words: "", limit: 1))
        XCTAssertEqual(r.count, 1)
    }

    func testTroubleNamesNoFolder() async {
        let f = FakeFootage()
        f.answer("clips") { _ in throw FootageTrouble.said("Can't open /Volumes/Films/library.db") }
        do { _ = try await FootageRoom(f).search(.init(words: "x")); XCTFail("should fail") } catch { XCTAssertFalse(error.localizedDescription.contains("/")) }
    }
}
