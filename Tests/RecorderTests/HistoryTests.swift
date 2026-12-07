import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
@testable import Transcription

final class HistoryTests: XCTestCase {
    func testSteps() throws {
        var e = Edit()
        XCTAssertNil(e.undo())
        for i in 1...12 {
            e.step("Step \(i)")
            e.more = [.init(file: "\(i)", length: 1)]
        }
        XCTAssertEqual(e.history?.past.count, 10)
        e = try JSONDecoder().decode(Edit.self, from: JSONEncoder().encode(e))
        XCTAssertEqual(e.files, Set((2...12).map(String.init)))
        XCTAssertEqual(e.undo(), "Step 12")
        XCTAssertEqual(e.undo(), "Step 11")
        XCTAssertEqual(e.more?[0].file, "10")
        XCTAssertEqual(e.redo(), "Step 11")
        XCTAssertEqual(e.more?[0].file, "11")
        XCTAssertTrue(e.files.contains("12"))
        e.step("New")
        XCTAssertNil(e.redo())
        XCTAssertFalse(e.files.contains("12"))
        while e.undo() != nil {}
        XCTAssertEqual(e.more?[0].file, "2")
    }

    func testDelete() {
        var t = Timeline()
        t.stars = [2, 6]
        _ = t.addCut(1.5, 2.5, why: "Scrap", in: 10)
        t.insert(.init(file: "x", parts: [.init(start: 0, end: 1)]), at: 2)
        t.delete(.init(start: 1, end: 3), in: 10)
        t.delete(.init(start: 5, end: 6), in: 10)
        XCTAssertEqual(t.cuts.count, 2)
        XCTAssertEqual(t.stars, [6])
        XCTAssertEqual(t.kept(in: 10).map(\.length), [1, 2, 4])
        // An added part takes up room, and everything after it moves over.
        let id = UUID()
        let b = Timeline.Axis(gone: [.init(start: 2, end: 4)], length: 10, inserts: [(id, 6, 3), (UUID(), 8, 1)])
        XCTAssertEqual(b.total, 12)
        XCTAssertEqual([b.view(6), b.view(6.5), b.view(9)], [4, 7.5, 11])
        XCTAssertEqual([b.time(3.5), b.time(5), b.time(7.5), b.time(11)], [5.5, 6, 6.5, 9])
        XCTAssertEqual(b.inside(5)?.part.id, id)
        XCTAssertEqual(b.inside(5)?.seconds, 1)
        XCTAssertNil(b.inside(7.5))
        let a = Timeline.Axis(gone: t.gone(in: 10), length: 10)
        XCTAssertEqual(a.total, 7)
        for (time, view) in [(0.5, 0.5), (1, 1), (2, 1), (3, 1), (4, 2), (5.5, 3), (6, 3), (10, 7)] as [(Double, Double)] { XCTAssertEqual(a.view(time), view) }
        for (view, time) in [(0.5, 0.5), (1, 3), (2, 4), (3, 6), (7, 10)] as [(Double, Double)] { XCTAssertEqual(a.time(view), time) }

        t = Timeline()
        t.recordOver(.init(start: 1, end: 3), with: .init(file: "x", parts: [.init(start: 0, end: 1)]), in: 10)
        t.insert(.init(file: "y", parts: [.init(start: 0, end: 1)]), at: 5)
        t.deletePart(t.cuts[1].id, in: 10)
        XCTAssertEqual(t.cuts.count, 1)
        t.deletePart(t.cuts[0].id, in: 10)
        XCTAssertNil(t.cuts[0].fill)
        XCTAssertEqual(t.gone(in: 10), [.init(start: 1, end: 3)])
    }

    /// A retake that was undone is thrown away only when nothing can bring it back.
    func testUnused() {
        func item(_ name: String, needs: Set<String>?, partOf: String? = nil) -> TakeItem {
            TakeItem(name: name, movie: URL(fileURLWithPath: "/x/\(name).mov"), wav: nil, project: nil, title: "", date: Date(), length: 1, bytes: 1,
                     width: 0, height: 0, marks: [], cuts: 0, stars: 0, needs: needs, partOf: partOf)
        }
        func unused(_ takes: TakeItem...) -> [String] { TakeLibrary.unused(in: ["A"], of: takes).map(\.name) }
        XCTAssertEqual(unused(item("A", needs: ["B.mov"]), item("B", needs: [], partOf: "A")), [])
        XCTAssertEqual(unused(item("A", needs: []), item("B", needs: [], partOf: "A"), item("C", needs: [])), ["B"])
        XCTAssertEqual(unused(item("A", needs: nil), item("B", needs: [], partOf: "A")), [])
        XCTAssertEqual(unused(item("A", needs: []), item("B", needs: [], partOf: "A"), item("C", needs: ["B.mov"])), [])
        XCTAssertEqual(unused(item("A", needs: []), item("B", needs: [], partOf: "gone")), [])
        XCTAssertEqual(unused(item("D", needs: []), item("B", needs: [], partOf: "D")), [])
    }

    @MainActor
    func testAcrossRestarts() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["RECORDER_TAKE"] else { throw XCTSkip("no RECORDER_TAKE") }
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let all = await TakeLibrary.scan(URL(fileURLWithPath: path)).0
        let source = try XCTUnwrap(all.first)
        let folder = root.appendingPathComponent("Test.ftc/media")
        try Package.create(root.appendingPathComponent("Test.ftc"))
        var movies: [URL] = []
        for name in ["REC_1", "REC_2", "REC_3"] {
            let m = folder.appendingPathComponent("\(name).mov")
            try fm.copyItem(at: source.movie, to: m)
            try fm.copyItem(at: XCTUnwrap(source.wav), to: folder.appendingPathComponent("\(name).WAV"))
            movies.append(m)
        }
        let take = await TakeLibrary.item(movies[0])
        try await EditorModel.record(.init(take: take, start: 1), with: movies[1], marks: [])
        try await EditorModel.record(.init(take: take, start: 0, kind: .more), with: movies[2], marks: [])
        // A part that was added has its own place on the timeline, and the playhead moves through it.
        do {
            let other = root.appendingPathComponent("Other.ftc/media")
            try Package.create(root.appendingPathComponent("Other.ftc"))
            for name in ["REC_1", "REC_2", "REC_3"] {
                try fm.copyItem(at: source.movie, to: other.appendingPathComponent("\(name).mov"))
                try fm.copyItem(at: XCTUnwrap(source.wav), to: other.appendingPathComponent("\(name).WAV"))
            }
            let movies = ["REC_1", "REC_2", "REC_3"].map { other.appendingPathComponent("\($0).mov") }
            let item = await TakeLibrary.item(movies[0])
            defer { try? fm.removeItem(at: root.appendingPathComponent("Other.ftc")) }
            try await EditorModel.record(.init(take: item, start: 3, kind: .insert), with: movies[1], marks: [])
            try await EditorModel.record(.init(take: item, start: 0, kind: .more), with: movies[2], marks: [])
            let e = EditorModel(item)
            defer { e.close() }
            try await Task.sleep(for: .seconds(3))
            let part = try XCTUnwrap(e.axis.inserts.first)
            XCTAssertEqual(part.view, 3, accuracy: 0.01)
            XCTAssertEqual(e.axis.total, e.length + part.length, accuracy: 0.01)
            XCTAssertEqual(Double(e.partPeaks["REC_2.mov"]?.count ?? 0) / 100, part.length, accuracy: 1)
            let fill = Timeline.Fill(file: "a", parts: [.init(start: 1, end: 2), .init(start: 5, end: 8)])
            XCTAssertEqual([0, 0.5, 1, 3, 9].map(fill.time), [1, 1.5, 5, 7, 8])
            // While a part is recorded, what is after it waits at its end.
            e.seek(1)
            e.grow(.insert)
            var g = try XCTUnwrap(e.growing)
            XCTAssertEqual(g.start, 1, accuracy: 0.01)
            XCTAssertEqual(e.rest(after: 2, g), 1, accuracy: 0.01)
            XCTAssertGreaterThan(g.left(100), g.left(50))
            e.grow(.from)
            g = try XCTUnwrap(e.growing)
            XCTAssertEqual(e.rest(after: 1.5, g), 2.5, accuracy: 0.01)
            if let out = env["RECORDER_SHOTS"] {
                let model = AppModel.shared
                model.clock.time = 4
                model.clock.bar.pictures = e.pictures.prefix(2).enumerated().map { .init(image: $1.image, t: Double($0) * 2) }
                model.clock.bar.sound = (0..<80).map { .init(t: Double($0) * 0.05, db: Float(-50 + ($0 * 7) % 45)) }
                for kind in [AppModel.Over.Kind.from, .insert] {
                    e.grow(kind)
                    let host = NSHostingView(rootView: EditTimeline(edit: e, recorder: model).preferredColorScheme(.dark))
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: .darkAqua)
                    window.contentView = host
                    try await Task.sleep(for: .seconds(1))
                    let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("growing-\(kind).png"))
                }
                model.clock.time = 0
                model.clock.bar = RecordingBar()
            }
            e.stopGrowing()
            e.scrub(to: 3 + part.length / 2)
            XCTAssertEqual(e.head.time, 3, accuracy: 0.01)
            XCTAssertEqual(e.head.inside, part.length / 2, accuracy: 0.01)
            e.select(view: 3 + part.length / 2)
            XCTAssertEqual(e.selection, .cut(part.id))
            e.scrub(to: 3 + part.length + 1)
            XCTAssertEqual(e.head.time, 4, accuracy: 0.01)
            XCTAssertEqual(e.head.inside, 0)
            XCTAssertEqual(e.blocks.count, 3)
            if let out = env["RECORDER_SHOTS"] {
                let host = NSHostingView(rootView: EditTimeline(edit: e).preferredColorScheme(.dark))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                try await Task.sleep(for: .seconds(1))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("parts.png"))
            }
        }
        let edit = EditorModel(await TakeLibrary.item(movies[0]))
        defer { edit.close() }
        try await Task.sleep(for: .seconds(2))
        let both = edit.length
        XCTAssertEqual(edit.undoName, "Continue Recording")
        XCTAssertEqual(edit.timeline.cuts.filter { $0.fill != nil }.count, 1)
        edit.undo()
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(edit.length, both / 2, accuracy: 0.2)
        XCTAssertEqual(edit.undo(), "Record Over")
        XCTAssertTrue(edit.timeline.cuts.allSatisfy { $0.fill == nil })
        let gone = await TakeLibrary.scan(root).0
        XCTAssertEqual(TakeLibrary.unused(in: ["REC_1"], of: gone).count, 0)  // redo could bring them back
        edit.redo()
        edit.redo()
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(edit.length, both, accuracy: 0.2)
        edit.undo()
        edit.star()
        let now = await TakeLibrary.scan(root).0
        XCTAssertEqual(TakeLibrary.unused(in: ["REC_1"], of: now).map(\.name), ["REC_3"])
        // Deleting a part: the rest closes up, and undo opens it again.
        edit.select(at: 0.5)
        let before = edit.axis.total
        edit.deleteSelection()
        XCTAssertLessThan(edit.axis.total, before)
        XCTAssertEqual(try TakeStore.read(movies[0]).edit?.timeline, edit.timeline)
        XCTAssertEqual(edit.undo(), "Delete Part")
        XCTAssertEqual(edit.axis.total, before)
    }
}
