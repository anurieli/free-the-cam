import Foundation
import XCTest
@testable import Document
@testable import Editing

final class LayerTests: XCTestCase {
    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("layers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func runs(_ t: Timeline, _ length: Double = 20, files: Set<String> = []) -> [[Double]] {
        t.layerRuns(t.pieces(in: length, files: files)).map { [$0.start, $0.end, $0.played].map { ($0 * 1000).rounded() / 1000 } }
    }

    private func timeline(_ start: Double, _ end: Double, _ kind: Layer.Kind = .broll) -> Timeline {
        var t = Timeline()
        t.layers = [Layer(kind, start: start, end: end, by: "job-1", id: "a")]
        return t
    }

    // MARK: The format

    func testWhatANewerVersionWroteIsKept() throws {
        let text = #"{"cuts":[],"splits":[],"quiet":[],"stars":[],"voiceOn":true,"pictureOn":true,"volume":1,"clean":false,"layers":[{"id":"x","kind":"hologram","start":1,"end":2,"glow":{"deep":[1,null,true,9007199254740995]}},{"id":"z","kind":"zoom","start":3,"end":4,"amount":1.4,"curve":"new","box":{"x":0,"y":0,"width":1,"height":0.5,"tilt":12}},"not an object",{"id":"late","kind":"caption","start":"soon","end":5}]}"#
        var t = try JSONDecoder().decode(Timeline.self, from: Data(text.utf8))
        XCTAssertEqual(t.layers?.count, 4)
        XCTAssertNil(t.layers?[0].kind)
        XCTAssertEqual(t.layers(.zoom).map(\.amount), [1.4])
        XCTAssertEqual(t.layers(.caption).count, 0)
        t.changeLayer("z") { $0.amount = 2; $0.box = .init(x: 0.1, y: 0, width: 0.5, height: 0.5) }
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as! [String: Any], all = saved["layers"] as! [Any]
        let was = (try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any])["layers"] as! [Any]
        XCTAssertEqual(all[0] as! NSDictionary, was[0] as! NSDictionary)
        XCTAssertEqual(all[2] as? String, "not an object")
        XCTAssertEqual(all[3] as! NSDictionary, was[3] as! NSDictionary)
        let z = all[1] as! [String: Any]
        XCTAssertEqual(z["curve"] as? String, "new")
        XCTAssertEqual((z["box"] as? [String: Any])?["tilt"] as? Double, 12)
        XCTAssertEqual(z["amount"] as? Double, 2)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(Timeline()), as: UTF8.self).contains("layers"))
    }

    /// An older version reads what it knows and writes only that. The layers come back from the file beside the take's document.
    func testLayersComeBackAfterAnOlderVersionSaved() throws {
        for package in [true, false] {
            let dir = try folder(), project = dir.appendingPathComponent("P.ftc")
            if package { try Package.create(project) }
            let movie = package ? project.appendingPathComponent("media/REC_1.mov") : dir.appendingPathComponent("REC_1.mov")
            var edit = Edit(timeline: timeline(2, 6))
            edit.step("Cut")
            edit.timeline?.cuts = [.init(start: 8, end: 9, why: "Cut")]
            try edit.save(for: movie)
            XCTAssertEqual(try Edit.load(for: movie), edit)
            XCTAssertTrue(LayersFile.url(for: movie).lastPathComponent.hasPrefix("REC_1."), "so it moves and is deleted with the take")

            // What 1.64 does: every key it doesn't know is gone, in the undo steps too.
            let document = TakeStore.url(for: movie) ?? Edit.url(for: movie)
            func strip(_ any: Any) -> Any {
                if var d = any as? [String: Any] { d["layers"] = nil; return d.mapValues(strip) }
                return (any as? [Any])?.map(strip) ?? any
            }
            try JSONSerialization.data(withJSONObject: strip(JSONSerialization.jsonObject(with: Data(contentsOf: document)))).write(to: document)
            XCTAssertFalse(try String(contentsOf: document, encoding: .utf8).contains("layers"))

            var back = try Edit.load(for: movie)
            XCTAssertEqual(back.timeline?.layers, edit.timeline?.layers)
            XCTAssertNotNil(back.undo())
            XCTAssertEqual(back.timeline?.layers, edit.timeline?.layers)

            // Deleted on purpose: they stay deleted.
            back.timeline?.removeLayers(by: "job-1")
            try back.save(for: movie)
            XCTAssertEqual(try Edit.load(for: movie).timeline?.layers, [])
        }
    }

    func testATakeWithoutLayersIsSavedAsBefore() throws {
        let movie = try folder().appendingPathComponent("REC_1.mov")
        try Edit(timeline: Timeline()).save(for: movie)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LayersFile.url(for: movie).path))
        XCTAssertFalse(try String(contentsOf: Edit.url(for: movie), encoding: .utf8).contains("layers"))
    }

    func testALayersFileFromANewerVersionIsLeftAlone() throws {
        let movie = try folder().appendingPathComponent("REC_1.mov"), file = LayersFile.url(for: movie)
        let newer = Data(#"{"schema":"freethecam.layers/2","layers":{"new":1}}"#.utf8)
        try newer.write(to: file)
        try Edit(timeline: Timeline()).save(for: movie)
        XCTAssertEqual(try Data(contentsOf: file), newer)
        XCTAssertNil(try Edit.load(for: movie).timeline?.layers)
    }

    func testAFileIsOnlyFoundInsideTheJobsAssets() throws {
        let dir = try folder(), movie = dir.appendingPathComponent("REC_1.mov"), fm = FileManager.default
        let assets = dir.appendingPathComponent("jobs/j1/assets")
        try fm.createDirectory(at: assets.appendingPathComponent("in"), withIntermediateDirectories: true)
        try Data([1]).write(to: assets.appendingPathComponent("in/a.mov"))
        try Data([1]).write(to: dir.appendingPathComponent("secret.mov"))
        try fm.createSymbolicLink(at: assets.appendingPathComponent("link.mov"), withDestinationURL: dir.appendingPathComponent("secret.mov"))
        try fm.createSymbolicLink(at: assets.appendingPathComponent("out"), withDestinationURL: dir)
        func found(_ file: String, _ job: String = "j1") -> String? { Layer.find(.init(job: job, file: file), near: movie)?.lastPathComponent }
        XCTAssertEqual(found("in/a.mov"), "a.mov")
        for bad in ["../../../secret.mov", "in/../in/a.mov", "/etc/hosts", "link.mov", "out/secret.mov", "", "in", "in//a.mov", "~/a.mov", "./in/a.mov", "nope.mov"] { XCTAssertNil(found(bad), bad) }
        for bad in ["..", ".", "", "a/b", "../j1"] { XCTAssertNil(found("in/a.mov", bad), bad) }
        try fm.createSymbolicLink(at: dir.appendingPathComponent("jobs/j2"), withDestinationURL: dir.appendingPathComponent("jobs/j1"))
        XCTAssertNil(found("in/a.mov", "j2"))
    }

    // MARK: Changing

    func testMoveTrimSlideDuplicateAndUndoAJob() {
        var t = timeline(4, 8)
        t.addLayer(Layer(.graphic, start: 1, end: 3, by: "job-2", id: "g"))
        t.changeLayer("a") { $0.from = 1; $0.asset = .init(job: "job-1", file: "b.mov") }
        t.moveLayer("a", to: 18, in: 20)
        XCTAssertEqual([t.layer("a")!.start, t.layer("a")!.end], [16, 20])
        t.moveLayer("a", to: 4, in: 20)
        t.trimLayer("a", start: true, to: 5, in: 20)
        XCTAssertEqual([t.layer("a")!.start, t.layer("a")!.end, t.layer("a")!.from], [5, 8, 2])
        t.trimLayer("a", start: true, to: 0, in: 20)
        XCTAssertEqual([t.layer("a")!.start, t.layer("a")!.from], [3, 0], "a clip has nothing before its first frame")
        t.trimLayer("a", start: false, to: 1, in: 20)
        XCTAssertEqual(t.layer("a")!.length, Layer.shortest, accuracy: 1e-9)
        t.trimLayer("a", start: false, to: 9, in: 20)
        t.slideLayer("a", from: 30, clip: 10)
        XCTAssertEqual(t.layer("a")!.from, 4)
        t.trimLayer("g", start: true, to: 2, in: 20)
        XCTAssertEqual(t.layer("g")!.from, 0, "a graphic always comes in from its first frame")
        let copy = t.duplicateLayer("a", in: 20)!
        XCTAssertEqual([t.layer(copy)!.start, t.layer(copy)!.end], [9, 15])
        XCTAssertEqual(t.layerOwners.map(\.by), ["you", "job-2", "job-1"])
        t.removeLayers(by: "job-1")
        XCTAssertEqual(t.layers?.map(\.by), ["job-2", "you"])
        XCTAssertEqual(t.layer(copy)!.asset, .init(job: "job-1", file: "b.mov"), "the copy still finds the job's file")
    }

    // MARK: Cuts and moves

    func testCutsCloseUpUnderALayer() {
        var t = timeline(4, 10)
        XCTAssertEqual(runs(t), [[4, 10, 0]])
        t.cuts = [.init(start: 1, end: 2, why: "Cut"), .init(start: 6, end: 7, why: "Cut")]
        XCTAssertEqual(runs(t), [[3, 8, 0]], "it plays on over the cut without a jump")
        t.cuts = [.init(start: 3, end: 6, why: "Cut")]
        XCTAssertEqual(runs(t), [[3, 7, 0]], "its start was cut, so it starts where the cut closes")
        t.cuts = [.init(start: 3, end: 11, why: "Cut")]
        XCTAssertEqual(runs(t), [])
    }

    func testSplitDoesNothingAndMovedAndCopiedPartsTakeTheirLayers() {
        var t = timeline(2, 8)
        t.splits = [5, 12]
        XCTAssertEqual(runs(t), [[2, 8, 0]])
        var moved = t
        moved.move(.clip(.init(start: 5, end: 12)), before: nil, in: 20)
        XCTAssertEqual(runs(moved), [[2, 5, 0], [13, 16, 3]], "the rest of it goes along, from where it was")
        var copied = t
        copied.duplicate(.clip(.init(start: 0, end: 12)), in: 20)
        XCTAssertEqual(runs(copied), [[2, 8, 0], [14, 20, 0]], "a copy starts over")
    }

    func testRecordedOverAndInsertedParts() {
        var t = timeline(2, 8)
        t.cuts = [.init(start: 4, end: 6, why: "New", fill: .init(file: "REC_2.mov", parts: [.init(start: 0, end: 5)]))]
        XCTAssertEqual(runs(t, files: ["REC_2.mov"]), [[2, 11, 0]], "it stays over a longer new part")
        t.cuts = [.init(start: 5, end: 5, why: "New", fill: .init(file: "REC_2.mov", parts: [.init(start: 0, end: 3)]))]
        XCTAssertEqual(runs(t, files: ["REC_2.mov"]), [[2, 11, 0]])
        t.cuts = [.init(start: 2, end: 2, why: "New", fill: .init(file: "REC_2.mov", parts: [.init(start: 0, end: 3)]))]
        XCTAssertEqual(runs(t, files: ["REC_2.mov"]), [[5, 11, 0]], "put in just before it: it starts after")
    }
}
