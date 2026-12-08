import AVFoundation
import SwiftUI
import XCTest
@testable import Document
@testable import Interop
@testable import Recorder
@testable import Render

/// A camera switched from 4:3 to 16:9 in the middle of a file that kept its 4:3 size. Made-up files, nothing is played.
final class ShapeFixTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private let size = (w: 320, h: 240)
    /// The first frame after the gap, in the file's time.
    private let switched = 4.5

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// A white disc on gray. `tall` stretches it up and down by 4/3, the way a 16:9 picture looks in a 4:3 file.
    private func picture(tall: Bool) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: size.w * size.h * 4)
        let ry = tall ? 50.0 * 4 / 3 : 50.0
        for y in 0..<size.h {
            for x in 0..<size.w {
                let dx = (Double(x) + 0.5 - Double(size.w) / 2) / 50, dy = (Double(y) + 0.5 - Double(size.h) / 2) / ry
                let v: UInt8 = dx * dx + dy * dy <= 1 ? 255 : 60
                let p = (y * size.w + x) * 4
                out[p] = v; out[p + 1] = v; out[p + 2] = v
            }
        }
        return out
    }

    /// Frames at these times. Round before `switched`, stretched from it.
    private func movie(_ name: String, times: [Double], end: Double, stretchedFrom: Double? = nil) async throws -> URL {
        let url = dir.appendingPathComponent(name)
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.w, AVVideoHeightKey: size.h])
        let adapt = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.w, kCVPixelBufferHeightKey as String: size.h])
        v.expectsMediaDataInRealTime = true
        w.add(v)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        let round = picture(tall: false), stretched = picture(tall: true)
        for t in times {
            while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var out: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adapt.pixelBufferPool!, &out)
            CVPixelBufferLockBaseAddress(out!, [])
            let base = CVPixelBufferGetBaseAddress(out!)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(out!)
            let late = stretchedFrom.map { t >= $0 } ?? false
            let bytes = late ? stretched : round
            let line = size.w * 4
            bytes.withUnsafeBufferPointer { (src: UnsafeBufferPointer<UInt8>) in
                for y in 0..<size.h { memcpy(base + y * row, src.baseAddress! + y * line, line) }
            }
            CVPixelBufferUnlockBaseAddress(out!, [])
            XCTAssertTrue(adapt.append(out!, withPresentationTime: CMTime(seconds: t, preferredTimescale: 600)))
        }
        w.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 600))
        v.markAsFinished()
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed, "\(String(describing: w.error))")
        return url
    }

    /// 0 to 3.9, then the camera was switched, then 4.5 to 7.9.
    private func switchedMovie(_ name: String = "a.mov") async throws -> URL {
        let first: [Double] = (0..<40).map { Double($0) / 10 }
        let second: [Double] = (0..<35).map { 4.5 + Double($0) / 10 }
        return try await movie(name, times: first + second, end: 8, stretchedFrom: switched)
    }

    private func bytes(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let c = CGContext(data: &out, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: info)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return out
    }

    /// The white part: its width and height in pixels, and the gray at the four corners.
    private func disc(_ image: CGImage) -> (w: Int, h: Int, corners: [Int]) {
        let b = bytes(image)
        var x0 = image.width, x1 = -1, y0 = image.height, y1 = -1
        for y in 0..<image.height { for x in 0..<image.width where b[(y * image.width + x) * 4] > 160 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        func at(_ x: Int, _ y: Int) -> Int { Int(b[(y * image.width + x) * 4]) }
        return (x1 - x0 + 1, y1 - y0 + 1, [at(3, 3), at(image.width - 4, 3), at(3, image.height - 4), at(image.width - 4, image.height - 4)])
    }

    private func frame(_ media: EditMedia, _ t: Timeline, at output: Double) async throws -> CGImage {
        let still = try await media.still(t, pieces: media.pieces(t), at: output, size: 4000)
        return try XCTUnwrap(still.drawn([], at: 0))
    }

    // MARK: The file

    func testSaved() throws {
        var t = Timeline()
        XCTAssertNil(t.shapes)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(t), as: UTF8.self).contains("shapes"))
        t.fixShape("a.mov", from: 4.5, width: 16, height: 9)
        let back = try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back, t)
        XCTAssertEqual(back.shapes?["a.mov"], [.init(from: 4.5, width: 16, height: 9)])
        XCTAssertEqual(back.shapeFix("a.mov", at: 5)?.ratio ?? 0, 16.0 / 9, accuracy: 1e-9)
        XCTAssertNil(back.shapeFix("a.mov", at: 4))
        XCTAssertNil(back.shapeFix("b.mov", at: 5))
        // Picking again replaces it. Removing leaves nothing behind.
        t.fixShape("a.mov", from: 6, width: 4, height: 3)
        XCTAssertEqual(t.shapes?["a.mov"]?.count, 1)
        XCTAssertEqual(t.shapeFix("a.mov", at: 5), nil)
        XCTAssertEqual(t.shapeFix("a.mov", at: 7)?.ratio ?? 0, 4.0 / 3, accuracy: 1e-9)
        t.removeShapeFix("a.mov")
        XCTAssertNil(t.shapes)
        // Takes from before open, and what is not understood is left alone.
        let old = try JSONEncoder().encode(Timeline())
        XCTAssertNil(try JSONDecoder().decode(Timeline.self, from: old).shapes)
        var doc = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        doc["shapes"] = ["a.mov": [["from": 1, "width": 0, "height": 9, "kind": "new"], ["from": 2, "to": 3, "width": 4, "height": 3]]]
        let odd = try JSONDecoder().decode(Timeline.self, from: JSONSerialization.data(withJSONObject: doc))
        XCTAssertNil(odd.shapeFix("a.mov", at: 1.5))
        XCTAssertNotNil(odd.shapeFix("a.mov", at: 2.5))
        XCTAssertNil(odd.shapeFix("a.mov", at: 3.5))
    }

    // MARK: Where it starts

    func testSnapsToTheGap() async throws {
        let gaps = Timeline.gaps(in: [0, 0.1, 0.2, 0.7, 0.8, 5, 5.1])
        XCTAssertEqual(gaps.map { [$0.before, $0.after] }, [[0.2, 0.7], [0.8, 5]])
        // Within three seconds of the gap, it starts at the first frame after it.
        XCTAssertEqual(Timeline.snapped(0.25, to: gaps), 0.7)
        XCTAssertEqual(Timeline.snapped(3.0, to: gaps), 5)  // the nearer one
        XCTAssertEqual(Timeline.snapped(8.0, to: gaps), 5)
        XCTAssertEqual(Timeline.snapped(8.1, to: [(0.2, 0.7)]), 8.1)  // too far
        XCTAssertEqual(Timeline.snapped(3.5, to: [(0.2, 0.7)]), 0.7)  // 2.8 away from the gap's end
        XCTAssertEqual(Timeline.snapped(3.8, to: [(0.2, 0.7)]), 3.8)  // 3.1 away
        XCTAssertEqual(Timeline.snapped(4.0, to: [(0.2, 0.7)]), 4.0)
        XCTAssertEqual(Timeline.snapped(4, to: []), 4)
        // Frames 0.4 apart are not a gap.
        XCTAssertTrue(Timeline.gaps(in: [0, 0.4, 0.8]).isEmpty)

        // Read from a file.
        let media = try await EditMedia.open(movie: try await switchedMovie(), wav: nil)
        let times = await media.frameTimes()
        XCTAssertEqual(times.count, 75)
        let found = Timeline.gaps(in: times)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].before, 3.9, accuracy: 0.01)
        XCTAssertEqual(found[0].after, 4.5, accuracy: 0.01)
    }

    // MARK: Time

    func testTimeFollowsTheFileThroughCutsAndParts() async throws {
        var t = Timeline()
        t.fixShape("a.mov", from: switched, width: 16, height: 9)
        t.frame = .wide  // everything is drawn, in one instruction
        let a = try await EditMedia.open(movie: try await switchedMovie(), wav: nil)
        func instruction(_ media: EditMedia, _ t: Timeline) throws -> SceneInstruction {
            let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: false)
            return try XCTUnwrap(built.video?.instructions.first as? SceneInstruction)
        }
        let wide = 16.0 / 9
        // As it is: from 4.5 on.
        var one = try instruction(a, t)
        XCTAssertNil(one.shapeRatio(at: 4.4))
        XCTAssertEqual(one.shapeRatio(at: 4.55) ?? 0, wide, accuracy: 1e-9)
        // Two seconds cut out before it: it starts two seconds earlier on the edited video.
        t.cuts = [.init(start: 1, end: 3, why: "Cut")]
        one = try instruction(a, t)
        XCTAssertNil(one.shapeRatio(at: 2.45))
        XCTAssertEqual(one.shapeRatio(at: 2.55) ?? 0, wide, accuracy: 1e-9)
        // A cut inside it does not move where it starts.
        t.cuts = [.init(start: 5, end: 6, why: "Cut")]
        one = try instruction(a, t)
        XCTAssertNil(one.shapeRatio(at: 4.4))
        XCTAssertEqual(one.shapeRatio(at: 4.6) ?? 0, wide, accuracy: 1e-9)
        XCTAssertEqual(one.shapeRatio(at: 5.5) ?? 0, wide, accuracy: 1e-9)  // 6.5 in the file
        // Another recording after it: its own fix, in its own time.
        let other = try await movie("b.mov", times: (0..<30).map { Double($0) / 10 }, end: 3)
        var long = a
        long.more = [(length: 3, media: try await EditMedia.open(movie: other, wav: nil))]
        t.cuts = []
        t.fixShape("b.mov", from: 1, width: 4, height: 3)
        one = try instruction(long, t)
        XCTAssertEqual(one.shapeRatio(at: 6) ?? 0, wide, accuracy: 1e-9)  // a.mov 6
        XCTAssertNil(one.shapeRatio(at: 8.5))  // b.mov 0.5
        XCTAssertEqual(one.shapeRatio(at: 9.5) ?? 0, 4.0 / 3, accuracy: 1e-9)  // b.mov 1.5
        // The first recording's fix does not leak into the second: both are 8 seconds of 4:3 here, so 16:9 shows only in the first.
        t.removeShapeFix("b.mov")
        one = try instruction(long, t)
        XCTAssertNil(one.shapeRatio(at: 9.5))
    }

    // MARK: Pixels

    func testRoundAndFilling() async throws {
        let media = try await EditMedia.open(movie: try await switchedMovie(), wav: nil)
        var t = Timeline()
        t.frame = .wide
        // Before: the disc is an egg, 4/3 as tall as it is wide, in the second half.
        let before = disc(try await frame(media, t, at: 6))
        XCTAssertEqual(Double(before.h) / Double(before.w), 4.0 / 3, accuracy: 0.05)
        let early = try await frame(media, t, at: 2)
        t.fixShape("a.mov", from: switched, width: 16, height: 9)
        // After: round, and big enough to fill the 16:9 frame to its edges with no black.
        let image = try await frame(media, t, at: 6)
        XCTAssertEqual(image.width, 1920)
        XCTAssertEqual(image.height, 1080)
        let after = disc(image)
        XCTAssertEqual(Double(after.h) / Double(after.w), 1, accuracy: 0.03)
        XCTAssertEqual(Double(after.w), 600, accuracy: 24)
        for gray in after.corners { XCTAssertEqual(gray, 60, accuracy: 14) }
        // The first half is the same pixels as before.
        let again = try await frame(media, t, at: 2)
        XCTAssertEqual(bytes(again), bytes(early))
        // Replaced by 4:3, which is what the file already is: nothing to undo.
        t.fixShape("a.mov", from: switched, width: 4, height: 3)
        let same = disc(try await frame(media, t, at: 6))
        XCTAssertEqual(Double(same.h) / Double(same.w), 4.0 / 3, accuracy: 0.05)
    }

    /// With nothing else to draw, what the fix does not touch is not drawn at all.
    func testTheRestTakesTheFastPath() async throws {
        let url = try await switchedMovie()
        let media = try await EditMedia.open(movie: url, wav: nil)
        var t = Timeline()
        let plain = try media.build(t, pieces: media.pieces(t), picture: true, voice: false)
        XCTAssertNil(plain.video)
        t.fixShape("a.mov", from: switched, width: 16, height: 9)
        let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: false)
        let list = try XCTUnwrap(built.video?.instructions as? [SceneInstruction])
        XCTAssertEqual(list.count, 2)
        XCTAssertNotEqual(list[0].passthroughTrackID, kCMPersistentTrackID_Invalid)
        XCTAssertEqual(list[0].timeRange.end.seconds, switched, accuracy: 0.01)
        XCTAssertEqual(list[1].passthroughTrackID, kCMPersistentTrackID_Invalid)
        XCTAssertEqual(list[1].timeRange.end.seconds, 8, accuracy: 0.05)
        // The first half is exactly what the file holds.
        let maker = AVAssetImageGenerator(asset: built.asset)
        maker.videoComposition = built.video
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = .zero
        let raw = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        raw.requestedTimeToleranceBefore = .zero
        raw.requestedTimeToleranceAfter = .zero
        let at = CMTime(seconds: 2, preferredTimescale: 600)
        let mine = try await maker.image(at: at).image, theirs = try await raw.image(at: at).image
        XCTAssertEqual(bytes(mine), bytes(theirs))
        // The second half is round, and fills the frame of the file's own shape.
        let late = disc(try await maker.image(at: CMTime(seconds: 6, preferredTimescale: 600)).image)
        XCTAssertEqual(Double(late.h) / Double(late.w), 1, accuracy: 0.03)
        for gray in late.corners { XCTAssertEqual(gray, 60, accuracy: 14) }
    }

    // MARK: In the editor

    @MainActor
    func testInTheEditor() async throws {
        let folder = dir.appendingPathComponent("Test.ftc/media")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("REC_1.mov")
        try FileManager.default.moveItem(at: try await switchedMovie(), to: url)
        try Package.create(dir.appendingPathComponent("Test.ftc"))
        let edit = EditorModel(await TakeLibrary.item(url))
        defer { edit.close() }
        for _ in 0..<100 where edit.media == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(edit.canFixShape)
        XCTAssertFalse(edit.hasShapeFix())
        // Near the gap, it starts at the first frame after it. Far from one, where it was asked.
        await edit.fixingShape(width: 16, height: 9, atRecorded: 4.2)
        XCTAssertEqual(edit.timeline.shapes?["REC_1.mov"]?.first?.from ?? 0, 4.5, accuracy: 0.01)
        XCTAssertEqual(edit.undoName, "Fix Stretched Picture")
        XCTAssertNotNil(edit.shapeFix(atRecorded: 6))
        XCTAssertNil(edit.shapeFix(atRecorded: 2))
        XCTAssertEqual(try TakeStore.read(url).edit?.timeline?.shapes?["REC_1.mov"]?.count, 1)
        // Picking again replaces it, and it is still one step.
        await edit.fixingShape(width: 4, height: 3, atRecorded: 7)
        XCTAssertEqual(edit.timeline.shapes?["REC_1.mov"]?.count, 1)
        XCTAssertEqual(edit.shapeFix(atRecorded: 6)?.ratio ?? 0, 4.0 / 3, accuracy: 1e-9)
        edit.undo()
        XCTAssertEqual(edit.shapeFix(atRecorded: 6)?.ratio ?? 0, 16.0 / 9, accuracy: 1e-9)
        edit.undo()
        XCTAssertNil(edit.timeline.shapes)
        edit.redo()
        XCTAssertNotNil(edit.timeline.shapes)
        edit.removeShapeFix(atRecorded: 1)
        XCTAssertNil(edit.timeline.shapes)
        XCTAssertEqual(edit.undoName, "Remove Picture Fix")
        edit.undo()
        XCTAssertNotNil(edit.shapeFix(atRecorded: 6))
    }
}
