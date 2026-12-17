@testable import Agents
import AppKit
import AVFoundation
@testable import Document
@testable import Editing
@testable import Recorder
@testable import Render
import SwiftUI
@testable import Transcription
import XCTest

/// Where captions go on the picture: the math for each place, staying off the face, all of them at once, and Claude doing it.
final class CaptionPlaceTests: XCTestCase {
    private typealias Box = Layer.Box
    private let wide = 16.0 / 9, tall = 9.0 / 16
    private func inside(_ b: Box) -> Bool { b.x >= 0 && b.y >= 0 && b.x + b.width <= 1.0001 && b.y + b.height <= 1.0001 }
    private func face(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Box { .init(x: x, y: y, width: w, height: h) }

    func testFixedPlaces() {
        for aspect in [wide, tall] {
            for show in CaptionShow.allCases {
                for size in CaptionSize.allCases {
                    let all = Dictionary(uniqueKeysWithValues: CaptionPlace.allCases.map { ($0, $0.box(show, size, aspect: aspect)) })
                    for (p, b) in all { XCTAssertTrue(inside(b), "\(p) \(show) \(size) \(aspect): \(b)") }
                    XCTAssertEqual(all[.bottom], show.box(size, aspect: aspect), "as before")
                    XCTAssertEqual(all[.smart], all[.bottom], "nobody is seen")
                    XCTAssertEqual(all[.middle]!.midY, 0.5, accuracy: 0.001)
                    XCTAssertGreaterThanOrEqual(all[.bottom]!.midY, all[.middle]!.midY)
                    XCTAssertLessThanOrEqual(all[.top]!.midY, all[.middle]!.midY)
                    XCTAssertEqual(all[.left]!.width, 0.4, accuracy: 0.001)
                    XCTAssertLessThan(all[.left]!.x + all[.left]!.width, 0.5)
                    XCTAssertGreaterThan(all[.right]!.x, 0.5)
                }
            }
        }
        let word = CaptionPlace.allCases.map { $0.box(.word, .medium, aspect: wide).midY }
        XCTAssertEqual(word[1], 0.76, accuracy: 0.001)
        XCTAssertEqual(word[3], 0.145, accuracy: 0.001)
    }

    /// Wherever the head is, Smart never covers it, and stays in the picture.
    func testSmartNeverCoversTheFace() {
        for aspect in [wide, tall] {
            for show in CaptionShow.allCases {
                for size in CaptionSize.allCases {
                    for x in stride(from: 0.02, through: 0.8, by: 0.06) {
                        for y in stride(from: 0.05, through: 0.75, by: 0.05) {
                            for h in [0.12, 0.2, 0.32] {
                                let f = face(x, y, h * 0.75 / aspect, h)
                                guard inside(f) else { continue }
                                let scene = CaptionPlace.Scene(faces: [[f]]), b = CaptionPlace.smart.box(show, size, aspect: aspect, in: scene)
                                XCTAssertTrue(inside(b), "\(b)")
                                XCTAssertFalse(b.meets(f), "\(show) \(size) \(aspect) face \(f) caption \(b)")
                                XCTAssertFalse(b.meets(scene.head!), "\(show) \(size) \(aspect) head \(scene.head!) caption \(b)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testSmartGoesUnderTheChinOrBeside() {
        // A usual talking head: the chin a little over the middle.
        for aspect in [wide, tall] {
            let f = face(0.4, 0.2, 0.2, 0.25), b = CaptionPlace.smart.box(.word, .medium, aspect: aspect, in: .init(faces: [[f]]))
            XCTAssertGreaterThan(b.y, 0.45)
            XCTAssertLessThan(b.y, 0.5, "just under the chin")
            XCTAssertEqual(b.midX, 0.5, accuracy: 0.001)
        }
        // Low in the picture and to the right: the free side is the left.
        let low = face(0.6, 0.55, 0.2, 0.35), left = CaptionPlace.smart.box(.word, .medium, aspect: wide, in: .init(faces: [[low]]))
        XCTAssertLessThan(left.x + left.width, 0.6)
        XCTAssertEqual(left.midY, CaptionPlace.Scene(faces: [[low]]).head!.midY, accuracy: 0.05, "at the height of the head")
        XCTAssertGreaterThan(CaptionPlace.smart.box(.word, .medium, aspect: wide, in: .init(faces: [[face(0.2, 0.55, 0.2, 0.35)]])).x, 0.4)
        // Under someone who stands to the side: under them, not under the middle.
        let aside = CaptionPlace.smart.box(.word, .medium, aspect: wide, in: .init(faces: [[face(0.65, 0.2, 0.12, 0.25)]]))
        XCTAssertEqual(aside.midX, 0.71, accuracy: 0.01)
        XCTAssertTrue(inside(aside))
        // The head moves while the caption shows: under the lowest chin.
        let moved = CaptionPlace.smart.box(.word, .medium, aspect: wide, in: .init(faces: [[face(0.4, 0.15, 0.2, 0.25)], [face(0.42, 0.3, 0.2, 0.25)]]))
        XCTAssertGreaterThan(moved.y, 0.55)
        // Someone small on a poster doesn't count.
        XCTAssertEqual(CaptionPlace.Scene(faces: [[face(0.4, 0.2, 0.2, 0.25), face(0.9, 0.8, 0.02, 0.03)]]).others, [])
        // A face over the whole frame: nowhere is free, and the caption still shows.
        XCTAssertTrue(inside(CaptionPlace.smart.box(.word, .large, aspect: wide, in: .init(faces: [[face(0, 0, 1, 1)]]))))
    }

    func testBesideMeAndOtherPictures() {
        let f = face(0.42, 0.25, 0.16, 0.3), scene = CaptionPlace.Scene(faces: [[f]]), head = scene.head!
        let l = CaptionPlace.left.box(.word, .medium, aspect: wide, in: scene), r = CaptionPlace.right.box(.rows, .medium, aspect: wide, in: scene)
        XCTAssertFalse(l.meets(head))
        XCTAssertFalse(r.meets(head))
        XCTAssertLessThan(l.midX, head.x)
        XCTAssertGreaterThan(r.midX, head.x + head.width)
        XCTAssertEqual(l.midY, head.midY, accuracy: 0.01)
        XCTAssertLessThanOrEqual(l.width, 0.4)
        // A picture where the words would go.
        let below = Box(x: 0.1, y: 0.6, width: 0.8, height: 0.35), b = CaptionPlace.smart.box(.word, .medium, aspect: wide, in: .init(faces: [[f]], taken: [below]))
        XCTAssertFalse(b.meets(below))
        XCTAssertFalse(b.meets(head))
        XCTAssertTrue(inside(b))
    }

    /// A head that only sways doesn't make the words jump from caption to caption.
    func testTheyDontJump() {
        let all = (0..<4).map { n -> Layer in var l = Layer(.caption, start: Double(n), end: Double(n) + 1, id: "\(n)"); l.words = "one two"; l.show = .word; return l }
        let sway = [0.4, 0.41, 0.395, 0.1], boxes = Timeline.boxes(.smart, for: all, aspect: wide, scenes: Dictionary(uniqueKeysWithValues: all.indices.map { ("\($0)", .init(faces: [[face(sway[$0], 0.2 - Double($0) * 0.01, 0.2, 0.25)]])) }))
        XCTAssertEqual(boxes["0"], boxes["1"])
        XCTAssertEqual(boxes["0"], boxes["2"])
        XCTAssertNotEqual(boxes["0"], boxes["3"], "they really moved")
    }

    func testPutAllHere() {
        var t = Timeline()
        func caption(_ id: String, _ size: CaptionSize, _ style: String = "Editorial") -> Layer {
            var l = Layer(.caption, start: 0, end: 1, id: id)
            l.words = "Hi"
            CaptionLook(show: .word, size: size, style: style).put(on: &l, aspect: wide, keepPlace: false)
            return l
        }
        var model = caption("a", .medium), old = caption("c", .medium), zoom = Layer(.picture, start: 0, end: 1, id: "p")
        model.box = .init(x: 0.05, y: 0.1, width: 0.4, height: 0.3)
        (old.show, old.style, old.box) = (nil, "Clean", .init(x: 0.3, y: 0.8, width: 0.4, height: 0.1))
        zoom.box = .init(x: 0.6, y: 0.6, width: 0.2, height: 0.2)
        t.layers = [model, caption("b", .medium), old, zoom, caption("d", .small)]
        t.putCaptions(where: "a")
        XCTAssertEqual(t.layer("a")?.box, model.box)
        XCTAssertEqual(t.layer("b")?.box, model.box)
        XCTAssertEqual(t.layer("p")?.box, zoom.box, "only captions")
        for id in ["c", "d"] {
            XCTAssertTrue(inside(t.layer(id)!.box))
            XCTAssertEqual(t.layer(id)!.box.midY, model.box.midY, accuracy: 0.001)
        }
        XCTAssertEqual(t.layer("c")!.box.midX, model.box.midX, accuracy: 0.001)
        XCTAssertEqual(t.layer("c")!.box.width, 0.4, "its own size")

        // Another look beside the person stays beside them.
        t.changeLayer("b") { CaptionLook(show: .word, size: .large).put(on: &$0, aspect: wide) }
        XCTAssertEqual(t.layer("b")!.box.midX, model.box.midX, accuracy: 0.001)
        XCTAssertLessThanOrEqual(t.layer("b")!.box.width, 0.4)
    }

    /// Another look leaves a caption where it is, also one that was squeezed under a chin or up at the top.
    func testAnotherLookStaysThere() {
        let f = face(0.4, 0.22, 0.2, 0.3), scene = CaptionPlace.Scene(faces: [[f]])
        for place in CaptionPlace.allCases {
            for show in CaptionShow.allCases {
                var l = Layer(.caption, start: 0, end: 1)
                l.words = "Hi"
                CaptionLook(show: show).put(on: &l, aspect: wide, keepPlace: false)
                l.box = place.box(show, .medium, aspect: wide, in: scene)
                let was = l.box
                CaptionLook(show: show, style: "Magazine").put(on: &l, aspect: wide)
                XCTAssertEqual(l.box, was, "only the style")
                for size in [CaptionSize.small, .large] {
                    var new = l
                    CaptionLook(show: show, size: size).put(on: &new, aspect: wide)
                    XCTAssertEqual(new.box.midY, was.midY, accuracy: 0.002, "\(place) \(show) \(size)")
                    XCTAssertTrue(inside(new.box))
                    if place == .smart, show == .rows { XCTAssertFalse(new.box.meets(f)) }
                }
            }
        }
    }

    // MARK: On real frames

    private var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    @MainActor
    private func open(_ n: Int, wide: Bool = true, seconds: Double = 12, draw: @escaping (CGContext, CGSize, Double) -> Void) async throws -> EditorModel {
        let movie = try await DrawnTakes.make(dir, n, title: "Captions", wide: wide, seconds: seconds, draw: draw)
        let cache = Transcript.cache(for: movie.deletingPathExtension().appendingPathExtension("WAV"))
        addTeardownBlock { try? FileManager.default.removeItem(at: cache) }
        let e = EditorModel(await TakeLibrary.item(movie))
        for _ in 0..<200 where !e.ready { try await Task.sleep(for: .milliseconds(50)) }
        for _ in 0..<60 { if case .ready = e.words { break }; try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(e.said.isEmpty)
        return e
    }

    @MainActor
    private func placed(_ e: EditorModel) async throws { for _ in 0..<600 where e.placing != nil { try await Task.sleep(for: .milliseconds(50)) }; XCTAssertNil(e.placing) }

    /// The whole way, with Apple's own face finder on a drawn face that moves from the left to the right halfway.
    @MainActor
    func testSmartInTheEditor() async throws {
        let e = try await open(3) { c, s, t in DrawnTakes.face(c, s, chin: CGPoint(x: t < 6 ? 0.3 : 0.7, y: 0.5), tall: 0.28) }
        defer { e.close() }
        e.addCaptions(.init(), at: .smart)
        XCTAssertNotNil(e.placing)
        XCTAssertTrue(e.captions.isEmpty, "all at once, when the places are known")
        try await placed(e)
        XCTAssertGreaterThan(e.captions.count, 3)
        for l in e.captions {
            XCTAssertTrue(inside(l.box))
            XCTAssertGreaterThan(l.box.y, 0.48, "\(l.box)")
            XCTAssertLessThan(l.box.y, 0.62, "just under the chin \(l.box)")
            if l.end < 6 { XCTAssertEqual(l.box.midX, 0.3, accuracy: 0.05) }
            if l.start > 6.2 { XCTAssertEqual(l.box.midX, 0.7, accuracy: 0.05) }
        }
        XCTAssertEqual(try Edit.load(for: e.take.movie).timeline?.layers?.count, e.captions.count, "saved")

        // One moved by hand, then all of them there, then each undone in one step.
        let before = e.captions.map(\.box), first = e.captions[0].id
        e.changeLayer(first) { $0.box = .init(x: 0.5, y: 0.05, width: 0.4, height: 0.3) }
        e.putAllCaptions(where: first)
        XCTAssertTrue(e.captions.allSatisfy { $0.box == e.captions[0].box })
        XCTAssertEqual(e.undo(), "Put All Captions Here")
        XCTAssertEqual(Array(e.captions.map(\.box).dropFirst()), Array(before.dropFirst()))

        e.lookOfAllCaptions(.init(show: .word, size: .small), at: .right)
        try await placed(e)
        for l in e.captions where l.end < 6 { XCTAssertGreaterThan(l.box.x, 0.35) }
        XCTAssertEqual(e.undo(), "Change All Captions")
        e.placeCaption(first, at: .top)
        XCTAssertLessThan(e.timeline.layer(first)!.box.midY, 0.3)
        XCTAssertEqual(e.undo(), "Move Caption")

        // Stopped: nothing changes.
        let now = e.timeline
        e.lookOfAllCaptions(.init(size: .large), at: .smart)
        e.stopPlacing()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(e.timeline, now)
        XCTAssertEqual(e.undo(), "Change Caption")
        XCTAssertEqual(e.undo(), "Add Captions", "one step, places and all")
        XCTAssertTrue(e.captions.isEmpty)
    }

    /// Each frame is looked at once, never where B-roll hides the person, and in the picture as a zoom shows it.
    func testLooksOnceAndKnowsWhatHidesThePerson() async throws {
        let movie = try await DrawnTakes.make(dir, 4, title: "x", wide: true, seconds: 8), media = try await EditMedia.open(movie: movie, wav: nil)
        let seen = Seen(), finder = FaceFinder { _ in seen.add(); return [.init(x: 0.4, y: 0.2, width: 0.2, height: 0.25)] }
        let captions = (0..<4).map { n -> Layer in var l = Layer(.caption, start: Double(n) * 2, end: Double(n) * 2 + 2, id: "\(n)"); l.words = "one two"; l.show = .word; return l }
        var t = Timeline(), over = Layer(.broll, start: 1.9, end: 4.1), corner = Layer(.picture, start: 4.5, end: 5)
        corner.box = .init(x: 0.7, y: 0.1, width: 0.2, height: 0.2)
        over.clip = "x"
        t.layers = [over, corner]
        let scenes = try await finder.scenes(for: captions, in: t, media), n = seen.count
        XCTAssertEqual(scenes["1"]?.faces, [])
        XCTAssertNil(scenes["1"]?.head)
        XCTAssertEqual(scenes["2"]?.taken, [corner.box])
        XCTAssertEqual(scenes["0"]?.faces.isEmpty, false)
        XCTAssertGreaterThan(n, 3)
        let boxes = Timeline.boxes(.smart, for: captions, aspect: wide, scenes: scenes)
        XCTAssertEqual(boxes["1"], CaptionPlace.bottom.box(.word, .medium, aspect: wide), "over B-roll: lower middle")
        XCTAssertEqual(boxes["0"], boxes["3"])
        _ = try await finder.scenes(for: captions, in: t, media)
        XCTAssertEqual(seen.count, n, "kept")
        t.layers?.append(Layer(.zoom, start: 0, end: 8))
        _ = try await finder.scenes(for: captions, in: t, media)
        XCTAssertGreaterThan(seen.count, n, "a zoom moves the face")
        // A cut caption has no moment, and is fine.
        t.cuts = [.init(start: 0, end: 2, why: "x")]
        let cut = try await finder.scenes(for: captions, in: t, media)
        XCTAssertEqual(cut["0"]?.faces, [])
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var count: Int { lock.withLock { n } }
        func add() { lock.withLock { n += 1 } }
    }

    // MARK: Claude

    @MainActor
    func testClaudePlacesThem() async throws {
        let e = try await open(5) { c, s, _ in DrawnTakes.face(c, s, chin: CGPoint(x: 0.5, y: 0.5), tall: 0.28) }
        defer { e.close() }
        e.addCaptions(.init(), at: .top)
        let ids = e.captions.map(\.id), was = e.captions.map(\.box)
        func ask(_ take: (inout AgentRequest) -> Void) async -> AgentAnswer {
            var r = AgentRequest(from: "Claude", what: .placeCaptions, until: Date())
            take(&r)
            return await AppModel.placeCaptions(r, on: e.take, open: { e })
        }
        var a = await ask { $0.place = "smart" }
        XCTAssertTrue(a.ok && a.message.contains("Placed \(ids.count) captions"), a.message)
        XCTAssertFalse(a.message.contains("No face"), a.message)
        XCTAssertTrue(e.captions.allSatisfy { $0.box.y > 0.48 && $0.box.y < 0.62 })
        XCTAssertEqual(e.undo(), "Claude: Place \(ids.count) Captions")
        XCTAssertEqual(e.captions.map(\.box), was)
        a = await ask { $0.x = 0.5; $0.y = 0.9; $0.ids = [ids[1]] }
        XCTAssertTrue(a.ok, a.message)
        XCTAssertNotEqual(e.captions[1].box, was[1])
        XCTAssertEqual(e.captions[0].box, was[0])
        a = await ask { $0.place = "left"; $0.ids = ["nope"] }
        XCTAssertFalse(a.ok)

        // The same for a take that isn't open.
        e.close()
        var r = AgentRequest(from: "Claude", what: .placeCaptions, until: Date())
        r.place = "bottom"
        a = await AppModel.placeCaptions(r, on: await TakeLibrary.item(e.take.movie), open: { nil })
        XCTAssertTrue(a.ok, a.message)
        let saved = try XCTUnwrap(Edit.load(for: e.take.movie).timeline?.layers)
        XCTAssertTrue(saved.allSatisfy { $0.box == CaptionPlace.bottom.box(.word, .medium, aspect: wide) })

        // What the tool refuses before the app is asked.
        let root = dir!, notes = root.appendingPathComponent("notes"), id = AgentLibrary.id(e.take.movie)
        func call(_ given: [String: Any], may: Bool = true) async throws -> String {
            let s = AgentServer(library: { AgentLibrary(root: root) }, folder: notes, mayCut: { may }, patience: 0)
            let line = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "place_captions", "arguments": given.merging(["take": id]) { $1 }]] as [String: Any])
            return await s.answer(String(decoding: line, as: UTF8.self)) ?? ""
        }
        for (given, why) in [([:], "Give place, or x and y"), (["place": "smart", "x": 0.5], "One of them"), (["place": "up"], "place is smart"), (["x": 0.5], "both needed"), (["x": 5, "y": 0.5], "from 0 to 1"),
                             (["place": "top", "ids": ["x"]], "no caption x"), (["place": "top", "ids": [String]()], "ids is empty"), (["place": "top"], "isn't open")] as [([String: Any], String)] {
            let out = try await call(given)
            XCTAssertTrue(out.contains(why), "\(given): \(out)")
        }
        let off = try await call(["place": "top"], may: false)
        XCTAssertTrue(off.contains("Let agents edit directly"), off)
    }

    // MARK: Pictures

    /// Each place over a drawn person, wide and tall, when a folder for them is given.
    @MainActor
    func testPicturesOfEachPlace() async throws {
        guard let out = ProcessInfo.processInfo.environment["CAPTION_SHOTS"] else { throw XCTSkip("CAPTION_SHOTS is not set") }
        let folder = URL(fileURLWithPath: out)
        // Chin and size of the face: a usual one, one low in the picture, and one to the side.
        let scenes: [(String, Bool, CGPoint, Double)] = [("wide", true, .init(x: 0.5, y: 0.52), 0.32), ("tall", false, .init(x: 0.5, y: 0.45), 0.2), ("low", true, .init(x: 0.66, y: 0.86), 0.4), ("side", true, .init(x: 0.3, y: 0.45), 0.26)]
        for (n, s) in scenes.enumerated() {
            let e = try await open(6 + n, wide: s.1, seconds: 8) { c, size, _ in DrawnTakes.face(c, size, chin: s.2, tall: s.3) }
            for place in s.0 == "low" || s.0 == "side" ? [.smart] : CaptionPlace.allCases {
                for show in place == .smart || place == .right ? CaptionShow.allCases : [.word] {
                    let look = CaptionLook(show: show)
                    if e.captions.isEmpty { e.addCaptions(look, at: place) } else { e.lookOfAllCaptions(look, at: place) }
                    try await placed(e)
                    let media = try XCTUnwrap(e.media), pieces = media.pieces(e.timeline), built = try media.build(e.timeline, pieces: pieces, picture: true, voice: false)
                    let maker = AVAssetImageGenerator(asset: built.asset)
                    maker.videoComposition = built.video
                    (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
                    let l = e.captions[min(2, e.captions.count - 1)], image = try await maker.image(at: EditMedia.time(l.end - 0.1)).image
                    let rep = NSBitmapImageRep(cgImage: image)
                    try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])?.write(to: folder.appendingPathComponent("\(s.0)-\(place.rawValue)-\(show.rawValue).jpg"))
                }
            }
            e.close()
        }
    }
}
