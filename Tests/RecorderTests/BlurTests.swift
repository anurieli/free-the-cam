import AVFoundation
import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
@testable import Transcription

final class BlurTests: XCTestCase {
    func testPlaces() {
        var b = Blur(.box, box: .init(x: 0, y: 0, width: 0.2, height: 0.2), from: 1, to: 5)
        b.place(.init(x: 0.1, y: 0, width: 0.2, height: 0.2), at: 3)
        XCTAssertEqual(b.keys.count, 1)
        XCTAssertEqual(b.box(at: 1).x, 0.1)
        b.setMoves(true, at: 1)
        b.place(.init(x: 0.5, y: 0.4, width: 0.4, height: 0.2), at: 3)
        b.place(.init(x: 0.5, y: 0.4, width: 0.4, height: 0.2), at: 3.01)
        XCTAssertEqual(b.keys.count, 2)
        XCTAssertEqual(b.box(at: 2).x, 0.3, accuracy: 0.0001)
        XCTAssertEqual(b.box(at: 2).width, 0.3, accuracy: 0.0001)
        XCTAssertEqual(b.box(at: 0).x, 0.1)
        XCTAssertEqual(b.box(at: 9).x, 0.5)
        b.shift(100, in: 8)
        XCTAssertEqual([b.start, b.end, b.keys[1].at], [4, 8, 6])
        b.moveEnd(start: true, to: 20, in: 8)
        XCTAssertEqual(b.start, 7.9)
        b.removeKey(at: 6)
        b.removeKey(at: 4)
        XCTAssertEqual(b.keys.count, 1)
        let d = Blur(drawn: [.init(x: 0.2, y: 0.2), .init(x: 0.6, y: 0.2), .init(x: 0.4, y: 0.8)], from: 0, to: 1)
        XCTAssertTrue(d.path(at: 0, in: CGSize(width: 100, height: 100)).contains(CGPoint(x: 40, y: 50)))
        XCTAssertFalse(d.path(at: 0, in: CGSize(width: 100, height: 100)).contains(CGPoint(x: 22, y: 70)))
    }

    func testSaved() throws {
        var t = Timeline()
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(t), as: UTF8.self).contains("blurs"))
        t.blurs = [Blur(.oval, box: .init(x: 0, y: 0, width: 1, height: 1), from: 0, to: 3), Blur(.box, box: .init(x: 0, y: 0, width: 1, height: 1), from: 1, to: 2),
                   Blur(.box, box: .init(x: 0, y: 0, width: 1, height: 1), from: 3, to: 4)]
        XCTAssertEqual(t.blurRows.map(\.row), [0, 1, 0])
        XCTAssertEqual(try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(t)), t)
        for b in t.hidden { t.removeBlur(b.id) }
        XCTAssertNil(t.blurs)
    }

    /// Thin black and white stripes. Hidden, they turn gray.
    private func movie(_ url: URL) async throws {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        CVPixelBufferLockBaseAddress(out!, [])
        let base = CVPixelBufferGetBaseAddress(out!)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(out!)
        for y in 0..<720 { for x in 0..<1280 { for c in 0..<4 { base[y * row + x * 4 + c] = c == 3 || (x / 8) % 2 == 0 ? 255 : 0 } } }
        CVPixelBufferUnlockBaseAddress(out!, [])
        let w = ScreenWriter(url: url)
        for i in 0..<180 {
            w.append(out!, at: CMTime(seconds: Double(i) / 30, preferredTimescale: 600))
            try await Task.sleep(for: .milliseconds(5))
        }
        let problem: String? = await withCheckedContinuation { c in w.finish(at: 6) { c.resume(returning: $0) } }
        XCTAssertNil(problem)
    }

    /// How far apart the stripes still are, 0 to 255, around a place.
    private func contrast(_ image: CGImage, _ x: Double, _ y: Double) -> Int {
        var p = [UInt8](repeating: 0, count: 16 * 4)
        let c = CGContext(data: &p, width: 16, height: 1, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = Double(image.width), h = Double(image.height)
        c.draw(image, in: CGRect(x: -w * x, y: -h * (1 - y), width: w, height: h))
        let v = stride(from: 0, to: 64, by: 4).map { Int(p[$0]) }
        return v.max()! - v.min()!
    }

    func testExport() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("REC_1.mov")
        try await movie(url)
        let media = try await EditMedia.open(movie: url, wav: nil)
        var still = Blur(.box, box: .init(x: 0.1, y: 0.1, width: 0.3, height: 0.3), from: 3, to: 4.5)
        still.strength = 0
        var moving = Blur(.oval, box: .init(x: 0.6, y: 0.0, width: 0.2, height: 0.3), from: 0, to: 6)
        moving.moves = true
        moving.place(.init(x: 0.6, y: 0.7, width: 0.2, height: 0.3), at: 5)
        let drawn = Blur(drawn: [.init(x: 0.1, y: 0.6), .init(x: 0.4, y: 0.6), .init(x: 0.1, y: 0.95)], from: 0, to: 1)
        var t = Timeline()
        t.blurs = [still, moving, drawn]
        t.cuts = [.init(start: 1.5, end: 2.5, why: "Cut")]  // so 3 is at 2, and 5 is at 4
        let session = try ExportKind.hevc.session(media, t)
        await session.export()
        XCTAssertEqual(session.status, .completed, String(describing: session.error))
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: session.outputURL!))
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        func look(_ at: Double, _ x: Double, _ y: Double, hidden: Bool, line: UInt = #line) async throws {
            let image = try await gen.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
            XCTAssertEqual(image.width, 1280)
            let c = contrast(image, x, y)
            if hidden { XCTAssertLessThan(c, 60, line: line) } else { XCTAssertGreaterThan(c, 150, line: line) }
        }
        try await look(1.8, 0.2, 0.2, hidden: false)
        try await look(2.1, 0.2, 0.2, hidden: true)
        try await look(2.1, 0.11, 0.11, hidden: true)
        try await look(2.1, 0.38, 0.39, hidden: true)
        try await look(3.4, 0.2, 0.2, hidden: true)
        try await look(3.6, 0.2, 0.2, hidden: false)
        try await look(2.1, 0.2, 0.5, hidden: false)
        try await look(0.1, 0.7, 0.15, hidden: true)
        try await look(0.1, 0.7, 0.85, hidden: false)
        try await look(4.5, 0.7, 0.85, hidden: true)
        try await look(4.5, 0.7, 0.15, hidden: false)
        try await look(0.5, 0.15, 0.7, hidden: true)
        try await look(0.5, 0.38, 0.9, hidden: false)
        try await look(1.2, 0.15, 0.7, hidden: false)
    }

    func testDuplicate() throws {
        var t = Timeline()
        let b = Blur(.oval, box: .init(x: 0.2, y: 0.7, width: 0.3, height: 0.28), from: 1, to: 5)
        t.blurs = [b]
        let id = try XCTUnwrap(t.duplicateBlur(b.id))
        let copy = try XCTUnwrap(t.blur(id))
        XCTAssertEqual(t.hidden.count, 2)
        XCTAssertNotEqual(copy.id, b.id)
        XCTAssertEqual([copy.start, copy.end], [1, 5])
        XCTAssertEqual(copy.box(at: 2).x, 0.24, accuracy: 0.001)
        XCTAssertEqual(copy.box(at: 2).y, 0.66, accuracy: 0.001)
        XCTAssertNil(t.duplicateBlur(UUID()))
    }

    func testEveryLook() {
        let stripes = CIFilter(name: "CIStripesGenerator", parameters: ["inputWidth": 8])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let size = CGSize(width: 640, height: 360), context = CIContext()
        for shape in Blur.Shape.allCases {
            for (pixels, feather) in [(false, 0.0), (false, 1), (true, 0), (true, 1)] {
                var b = shape == .drawn ? Blur(drawn: [.init(x: 0.5, y: 0.2), .init(x: 0.9, y: 0.8), .init(x: 0.1, y: 0.8)], from: 0, to: 1)
                    : Blur(shape, box: .init(x: 0.25, y: 0.25, width: 0.5, height: 0.5), from: 0, to: 1)
                b.pixels = pixels
                b.feather = feather
                let image = context.createCGImage(Blur.draw([b], at: 0.5, on: stripes, size: size), from: CGRect(origin: .zero, size: size))!
                XCTAssertLessThan(contrast(image, 0.5, 0.5), pixels ? 256 : 40)
                XCTAssertGreaterThan(contrast(image, 0.02, 0.05), 150)
                if pixels { XCTAssertNotEqual(contrast(image, 0.02, 0.05), -1) }
            }
        }
        // Off the edge, and nowhere at all.
        for x in [-0.4, 5.0] {
            let b = Blur(.oval, box: .init(x: x, y: -0.2, width: 0.5, height: 0.5), from: 0, to: 1)
            XCTAssertNotNil(context.createCGImage(Blur.draw([b], at: 0.5, on: stripes, size: size), from: CGRect(origin: .zero, size: size)))
        }
    }

    @MainActor
    func testInTheEditor() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("Test.ftc/media/REC_1.mov")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await movie(url)
        try Package.create(dir.appendingPathComponent("Test.ftc"))
        let edit = EditorModel(await TakeLibrary.item(url))
        defer { edit.close() }
        try await Task.sleep(for: .seconds(2))
        edit.seek(2)
        edit.startBlur(.box)
        XCTAssertEqual(edit.blurTool, .box)
        edit.addBlur(.box, .init(x: 0.2, y: 0.2, width: 0.3, height: 0.4))
        XCTAssertNil(edit.blurTool)
        let id = try XCTUnwrap(edit.selectedBlur?.id)
        XCTAssertEqual(edit.selectedBlur?.start, 2)
        try await Task.sleep(for: .seconds(2))
        XCTAssertNil(edit.live.image)  // the video shows it now
        // The picture keeps up with the mouse.
        edit.prepareLive()
        try await Task.sleep(for: .seconds(1))
        for x in [0.1, 0.2, 0.3] {
            edit.drag { $0.changeBlur(id) { $0.place($0.box(at: 2).moved(x, 0), at: 2) } }
            try await Task.sleep(for: .milliseconds(150))
            let image = try XCTUnwrap(edit.live.image)
            XCTAssertLessThan(contrast(image, 0.35 + x, 0.4), 60)
            XCTAssertGreaterThan(contrast(image, 0.2 + x - 0.12, 0.4), 150)
        }
        edit.endDrag("Move Masking")
        XCTAssertEqual(edit.selectedBlur!.box(at: 2).x, 0.5, accuracy: 0.001)
        XCTAssertEqual(try TakeStore.read(url).edit?.timeline?.hidden.count, 1)
        edit.undo()
        XCTAssertEqual(edit.selectedBlur!.box(at: 2).x, 0.2, accuracy: 0.001)
        edit.deleteSelection()
        XCTAssertNil(edit.selection)
        XCTAssertNil(edit.timeline.blurs)
        edit.undo()
        edit.startBlur(.drawn)
        edit.blurCorners = [.init(x: 0.6, y: 0.3), .init(x: 0.9, y: 0.4), .init(x: 0.7, y: 0.8)]
        edit.finishDrawing()
        XCTAssertEqual(edit.timeline.hidden.count, 2)
        edit.startBlur(.oval)
        edit.clearSelection()
        XCTAssertNil(edit.blurTool)
        // The Items panel: what is selected here and there, and changing several at once.
        let ids = edit.items(.blurs).map(\.id)
        XCTAssertGreaterThan(ids.count, 1)
        edit.selection = .blur(edit.timeline.hidden[0].id)
        XCTAssertEqual(edit.kind, .blurs)
        XCTAssertEqual(edit.picked, [.blur(edit.timeline.hidden[0].id)])
        edit.items(edit.kind).forEach { edit.pick($0.id, add: !edit.picked.contains($0.id) && !edit.picked.isEmpty) }
        XCTAssertNil(edit.selection)
        edit.changeBlurs(edit.pickedBlurs.map(\.id)) { $0.strength = 0.9 }
        XCTAssertTrue(edit.timeline.hidden.allSatisfy { $0.strength == 0.9 })
        edit.undo()
        edit.items(edit.kind).forEach { edit.pick($0.id, add: !edit.picked.contains($0.id) && !edit.picked.isEmpty) }
        edit.deleteSelection()
        XCTAssertTrue(edit.timeline.hidden.isEmpty)
        XCTAssertTrue(edit.picked.isEmpty)
        XCTAssertEqual(edit.undo(), "Remove Masking")
        XCTAssertEqual(edit.items(.blurs).map(\.id), ids)
        edit.seek(0.5); edit.markIn(); edit.seek(0.8); edit.markOut()
        edit.seek(1.2); edit.markIn(); edit.seek(1.5); edit.markOut()
        edit.show(.cuts)
        let cuts = edit.items(.cuts).map(\.id)
        XCTAssertEqual(cuts.count, 2)
        edit.pick(cuts[0])
        XCTAssertEqual(edit.selectedSection, nil)
        edit.pick(cuts[1], through: true)
        XCTAssertEqual(edit.picked, Set(cuts))
        edit.star()
        edit.select(at: 2)  // a click on the timeline lets them go
        XCTAssertTrue(edit.picked.isEmpty)
        edit.clearSelection()
        edit.undo(); edit.undo(); edit.undo()
        guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { return }
        edit.selection = .blur(edit.timeline.hidden[1].id)
        edit.changeBlur(edit.timeline.hidden[1].id) { $0.setMoves(true, at: 2) }
        edit.seek(3)
        try await Task.sleep(for: .seconds(1))
        let host = NSHostingView(rootView: EditorView(model: .shared, edit: edit).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1260, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .seconds(1))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("blur.png"))
    }
}
