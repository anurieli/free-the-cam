import AVFoundation
import CoreGraphics
import CoreImage
import XCTest
@testable import Document
@testable import Interop
@testable import Recorder
@testable import Render

/// Rooms: the saved room file, the take's pointer to one, and the image math that makes a room. Made-up pictures, no network.
final class RoomTests: XCTestCase {
    private func sample() -> Room {
        Room(id: UUID(), name: "Office", made: Date(timeIntervalSince1970: 1_800_000_000),
             frame: .init(x: 0.2, y: 0.17, width: 0.6, height: 0.6), desk: 0.8,
             camera: .init(width: 1920, height: 1440), size: .medium,
             words: "A bright office", model: "nano-banana-2-1")
    }

    func testRoomRoundTrips() throws {
        let room = sample()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(room)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(Room.self, from: data), room)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["schema", "id", "name", "made", "frame", "desk", "camera", "size", "words", "model"] {
            XCTAssertNotNil(object[key], key)
        }
        XCTAssertEqual(object["schema"] as? String, "freethecam.room/1")
        XCTAssertEqual(object["size"] as? String, "medium")
    }

    func testTimelineWithoutRoomDecodes() throws {
        // A timeline saved before rooms: the same JSON, with no `room` key.
        let old = try JSONEncoder().encode(Timeline())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        XCTAssertNil(object["room"])
        XCTAssertNil(try JSONDecoder().decode(Timeline.self, from: old).room)
    }

    func testTimelineRoomRoundTrips() throws {
        var timeline = Timeline()
        timeline.room = .init(id: UUID(), name: "Office", at: 12.5)
        let back = try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(timeline))
        XCTAssertEqual(back.room, timeline.room)
    }

    func testRoomSizeHeights() {
        XCTAssertEqual(RoomSize.small.height, 0.5)
        XCTAssertEqual(RoomSize.medium.height, 0.6)
        XCTAssertEqual(RoomSize.large.height, 0.7)
        XCTAssertEqual(RoomSize.allCases.map(\.label), ["Small", "Medium", "Large"])
    }

    // MARK: The image math

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func context(_ w: Int, _ h: Int) -> CGContext {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        return c
    }

    private func image(_ bytes: [UInt8], _ w: Int, _ h: Int) -> CGImage {
        let c = context(w, h)
        var copy = bytes
        copy.withUnsafeMutableBytes { raw in
            let to = c.data!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<h { (to + y * c.bytesPerRow).update(from: raw.baseAddress!.assumingMemoryBound(to: UInt8.self) + y * w * 4, count: w * 4) }
        }
        return c.makeImage()!
    }

    /// Seeded noise at three sizes with a few shapes on it. `tint` scales red, green and blue.
    private func noise(_ w: Int, _ h: Int, seed: UInt64, tint: SIMD3<Double> = .one) -> CGImage {
        var rng = Seeded(state: seed)
        func color() -> [Double] { (0..<3).map { Double.random(in: 0.08...0.95, using: &rng) * tint[$0] } }
        let c = context(w, h)
        for (cell, alpha) in [(64, 1.0), (16, 0.55), (5, 0.35)] {
            let cw = w / cell + 3, ch = h / cell + 3
            var bytes = [UInt8](repeating: 255, count: cw * ch * 4)
            for i in 0..<(cw * ch) { let k = color(); for j in 0..<3 { bytes[i * 4 + j] = UInt8(k[j] * 255) } }
            c.setAlpha(alpha)
            c.draw(image(bytes, cw, ch), in: CGRect(x: -cell, y: -cell, width: cw * cell, height: ch * cell))
        }
        c.setAlpha(1)
        for i in 0..<10 {
            let k = color(), s = Double.random(in: 0.05...0.2, using: &rng) * Double(w)
            let r = CGRect(x: Double.random(in: 0...Double(w), using: &rng) - s / 2, y: Double.random(in: 0...Double(h), using: &rng) - s / 2, width: s, height: s * 0.7)
            c.setFillColor(red: k[0], green: k[1], blue: k[2], alpha: 0.8)
            if i % 2 == 0 { c.fill(r) } else { c.fillEllipse(in: r) }
        }
        return c.makeImage()!
    }

    private func bytes(_ i: CGImage) -> [UInt8] { RoomCanvas.rgba(i) }

    private func pixel(_ b: [UInt8], _ w: Int, _ x: Int, _ y: Int) -> SIMD4<Int> {
        let i = (y * w + x) * 4
        return SIMD4(Int(b[i]), Int(b[i + 1]), Int(b[i + 2]), Int(b[i + 3]))
    }

    /// Mean of |a - b| over red, green and blue in a box, 0 to 255.
    private func meanDifference(_ a: [UInt8], _ b: [UInt8], width w: Int, in box: CGRect) -> Double {
        var sum = 0.0, n = 0.0
        for y in Int(box.minY)..<Int(box.maxY) { for x in Int(box.minX)..<Int(box.maxX) {
            let i = (y * w + x) * 4
            for j in 0..<3 { sum += abs(Double(a[i + j]) - Double(b[i + j])) }
            n += 3
        } }
        return sum / n
    }

    /// What the model sends back: `canvas` scaled by (sx, sy) and moved by (dx, dy) from the top left, on a `size` picture, with new noise outside the moved frame.
    private func answer(_ canvas: CGImage, place: CGRect, size: CGSize, sx: Double, sy: Double, dx: Double, dy: Double, rotation: Double = 0, seed: UInt64) -> CGImage {
        let c = context(Int(size.width), Int(size.height))
        c.draw(noise(Int(size.width), Int(size.height), seed: seed), in: CGRect(origin: .zero, size: size))
        // In y-up coordinates: result = flip(rotate(scale(flip(canvas))) + d).
        let r = rotation * .pi / 180
        let fit = CGAffineTransform(a: sx * cos(r), b: sx * sin(r), c: -sy * sin(r), d: sy * cos(r), tx: dx, ty: dy)
        let toTop = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(canvas.height))
        let toBottom = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        c.concatenate(toTop.concatenating(fit).concatenating(toBottom))
        c.clip(to: CGRect(x: place.minX, y: CGFloat(canvas.height) - place.maxY, width: place.width, height: place.height))
        c.draw(canvas, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        return c.makeImage()!
    }

    func testPlaceMediumFourByThree() {
        XCTAssertEqual(RoomCanvas.size, CGSize(width: 3840, height: 2160))
        let p = RoomCanvas.place(camera: CGSize(width: 1920, height: 1440), size: .medium)
        XCTAssertEqual(p, CGRect(x: 1056, y: 367, width: 1728, height: 1296))
    }

    func testPlaceKeepsShape() {
        let canvas = CGRect(origin: .zero, size: RoomCanvas.size)
        for camera in [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920)] {
            for size in RoomSize.allCases {
                let p = RoomCanvas.place(camera: camera, size: size)
                XCTAssertEqual(p.width / p.height, camera.width / camera.height, accuracy: 0.002, "\(camera) \(size)")
                XCTAssertEqual(p.height, (2160 * size.height).rounded())
                XCTAssertEqual(p.midX, canvas.midX, accuracy: 0.5)
                XCTAssertTrue(canvas.contains(p), "\(camera) \(size)")
            }
        }
    }

    func testCanvasKeepsFramePixels() {
        let size = CGSize(width: 1280, height: 720)
        let place = RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: size)
        XCTAssertEqual(place, CGRect(x: 352, y: 122, width: 576, height: 432))
        let frame = noise(Int(place.width), Int(place.height), seed: 1)
        let canvas = RoomCanvas.canvas(frame: frame, place: place, size: size)
        XCTAssertEqual(canvas.width, 1280)
        XCTAssertEqual(canvas.height, 720)
        let c = bytes(canvas), f = bytes(frame), w = 1280, fw = frame.width
        var off = 0
        for y in 0..<frame.height { for x in 0..<fw where pixel(c, w, x + 352, y + 122) != pixel(f, fw, x, y) { off += 1 } }
        XCTAssertEqual(off, 0, "frame pixels changed")
        // Outside the frame: flat mid gray, right up to its edge, where the room goes; and flat dark brown in the shape of an ordinary desk's top, where the desk goes.
        let gray = SIMD4<Int>(128, 128, 128, 255), brown = SIMD4<Int>(64, 44, 34, 255)
        var wrong = 0, high = 0
        for y in 0..<720 { for x in 0..<w where !place.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) {
            let p = pixel(c, w, x, y)
            if p != gray && p != brown { wrong += 1 }
            if p == brown && y < 554 { high += 1 }
        } }
        XCTAssertEqual(wrong, 0, "flat gray or flat brown, nothing between")
        XCTAssertEqual(high, 0, "no desk above the frame's bottom edge")
        XCTAssertEqual(pixel(c, w, 351, 300), gray)
        XCTAssertEqual(pixel(c, w, 351, 553), gray, "beside the frame's last row")
        // The desk's far edge: along the frame's bottom row, and past it to 73% of the width in all, 173 to 1107.
        for x in [352, 600, 927, 180, 1100] { XCTAssertEqual(pixel(c, w, x, 554), brown, "the far edge at \(x)") }
        for x in [0, 100, 165, 1115, 1279] { XCTAssertEqual(pixel(c, w, x, 554), gray, "the room beside the desk's far corner, at \(x)") }
        // Its sides come toward the camera and out to the picture's sides, 96 rows down; under that the desk is the whole width.
        XCTAssertEqual(pixel(c, w, 100, 580), gray, "the floor beside the desk")
        XCTAssertEqual(pixel(c, w, 100, 610), brown, "the desk, nearer the camera")
        XCTAssertEqual(pixel(c, w, 1180, 580), gray)
        XCTAssertEqual(pixel(c, w, 1180, 610), brown)
        XCTAssertEqual(pixel(c, w, 0, 640), gray)
        XCTAssertEqual(pixel(c, w, 0, 660), brown)
        XCTAssertEqual(pixel(c, w, 1279, 640), gray)
        XCTAssertEqual(pixel(c, w, 1279, 660), brown)
        XCTAssertEqual(pixel(c, w, 640, 719), brown)
    }

    /// The desk's shape: its far edge on the frame's bottom row, at least 73% of the canvas wide and 5% of it past a wide frame on each side; its sides aim at a point above the frame's middle.
    func testDeskShape() {
        let size = CGSize(width: 3840, height: 2160)
        // A 4:3 camera: the frame is narrow, so the desk is 73% of the width.
        var s = RoomCanvas.deskShape(place: CGRect(x: 1056, y: 367, width: 1728, height: 1296), size: size)
        XCTAssertEqual(s.count, 6)
        XCTAssertEqual(s[0].x, 518.4, accuracy: 0.01)
        XCTAssertEqual(s[1].x, 3321.6, accuracy: 0.01)
        XCTAssertEqual(s[0].y, 1663)
        XCTAssertEqual(s[1].y, 1663)
        // The left side, from the far corner, carried on along the line from (1920, 885.4): it leaves the canvas at its left side.
        XCTAssertEqual(s[5].x, 0)
        XCTAssertEqual(s[5].y, 1663 + 777.6 * (1920 / 1401.6 - 1), accuracy: 0.01)
        XCTAssertEqual(s[2].x, 3840)
        XCTAssertEqual(s[2].y, s[5].y, accuracy: 0.01)
        XCTAssertEqual(s[3], CGPoint(x: 3840, y: 2160))
        XCTAssertEqual(s[4], CGPoint(x: 0, y: 2160))
        // A 16:9 camera at Large: the frame is wider than that, so the desk goes 5% of the width past it.
        s = RoomCanvas.deskShape(place: CGRect(x: 384, y: 216, width: 3072, height: 1728), size: size)
        XCTAssertEqual(s[0].x, 384 - 192, accuracy: 0.01)
        XCTAssertEqual(s[1].x, 3456 + 192, accuracy: 0.01)
        // A frame as wide as the canvas: the desk is too, and has no sides.
        s = RoomCanvas.deskShape(place: CGRect(x: 0, y: 367, width: 3840, height: 1296), size: size)
        XCTAssertEqual(s[0], CGPoint(x: 0, y: 1663))
        XCTAssertEqual(s[1], CGPoint(x: 3840, y: 1663))
        XCTAssertEqual(s[2].y, 1663)
        XCTAssertEqual(s[5].y, 1663)
    }

    /// The mask KIE gets with the canvas: the canvas's size, solid black exactly over the frame, clear everywhere else, where KIE paints.
    func testMaskKeepsExactlyTheFrame() {
        let size = CGSize(width: 1280, height: 720)
        let place = RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: size)
        let mask = RoomCanvas.mask(place: place, size: size)
        XCTAssertEqual(mask.width, 1280)
        XCTAssertEqual(mask.height, 720)
        let m = bytes(mask)
        var wrong = 0
        for y in 0..<720 { for x in 0..<1280 {
            let inside = place.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5))
            if pixel(m, 1280, x, y) != (inside ? SIMD4(0, 0, 0, 255) : SIMD4(0, 0, 0, 0)) { wrong += 1 }
        } }
        XCTAssertEqual(wrong, 0)
        // The edges, one pixel either side of each.
        XCTAssertEqual(pixel(m, 1280, 352, 122).w, 255)
        XCTAssertEqual(pixel(m, 1280, 351, 122).w, 0)
        XCTAssertEqual(pixel(m, 1280, 352, 121).w, 0)
        XCTAssertEqual(pixel(m, 1280, 927, 553).w, 255)
        XCTAssertEqual(pixel(m, 1280, 928, 553).w, 0)
        XCTAssertEqual(pixel(m, 1280, 927, 554).w, 0)
        // At the real canvas size too, the default.
        let big = RoomCanvas.mask(place: RoomCanvas.place(camera: CGSize(width: 1920, height: 1080), size: .large))
        XCTAssertEqual(CGSize(width: big.width, height: big.height), RoomCanvas.size)
    }

    func testRegisterRecoversScaleAndShift() {
        let size = CGSize(width: 1280, height: 720)
        let place = RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: size)
        let canvas = RoomCanvas.canvas(frame: noise(Int(place.width), Int(place.height), seed: 2), place: place, size: size)
        // 2752x1536 back for 2560x1440 comes to sx about 0.9996 and sy about 1.009 of the expected scale: the last case.
        let cases: [(sx: Double, sy: Double, dx: Double, dy: Double, out: CGSize)] = [
            (1.075, 1.075, -0.4, -5.2, CGSize(width: 1376, height: 774)),
            (1.433, 1.433, 3.3, -2.6, CGSize(width: 1834, height: 1032)),
            (1834.0 / 1280 * 0.9996, 1024.0 / 720 * 1.009, 1.7, -4.4, CGSize(width: 1834, height: 1024)),
        ]
        for (n, k) in cases.enumerated() {
            let result = answer(canvas, place: place, size: k.out, sx: k.sx, sy: k.sy, dx: k.dx, dy: k.dy, seed: 10 + UInt64(n))
            guard let fit = RoomCanvas.register(canvas: canvas, result: result, place: place) else { XCTFail("no fit \(n)"); continue }
            XCTAssertEqual(fit.scaleX, k.sx, accuracy: 0.002, "\(n)")
            XCTAssertEqual(fit.scaleY, k.sy, accuracy: 0.002, "\(n)")
            XCTAssertEqual(fit.dx, k.dx, accuracy: 0.5, "\(n)")
            XCTAssertEqual(fit.dy, k.dy, accuracy: 0.5, "\(n)")
            XCTAssertEqual(fit.rotation, 0, accuracy: 0.02, "\(n)")
            XCTAssertTrue(RoomCanvas.acceptable(fit, canvas: size, result: k.out), "\(n)")
            let aligned = RoomCanvas.aligned(result: result, fit: fit, size: size)
            XCTAssertEqual(aligned.width, 1280)
            XCTAssertEqual(aligned.height, 720)
            XCTAssertLessThan(meanDifference(bytes(aligned), bytes(canvas), width: 1280, in: place.insetBy(dx: 2, dy: 2)), 3, "\(n)")
        }
    }

    func testRegisterSeesRotation() throws {
        let size = CGSize(width: 1280, height: 720)
        let place = RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: size)
        let canvas = RoomCanvas.canvas(frame: noise(Int(place.width), Int(place.height), seed: 3), place: place, size: size)
        let out = CGSize(width: 1376, height: 774)
        let result = answer(canvas, place: place, size: out, sx: 1.075, sy: 1.075, dx: 2, dy: -3, rotation: 1, seed: 20)
        let fit = try XCTUnwrap(RoomCanvas.register(canvas: canvas, result: result, place: place))
        XCTAssertEqual(fit.rotation, 1, accuracy: 0.05)
        XCTAssertFalse(RoomCanvas.acceptable(fit, canvas: size, result: out))
    }

    /// A model that paints through a mask gives the canvas back in place. A fit that reads its pixel jitter as a small shrink and turn is dropped for the answer laid straight;
    /// an answer that really came back another size and moved keeps the fit that was found.
    func testSettledTakesAnAnswerInPlaceAsItIs() throws {
        let size = CGSize(width: 1280, height: 720)
        let place = RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: size)
        let canvas = RoomCanvas.canvas(frame: noise(Int(place.width), Int(place.height), seed: 2), place: place, size: size)
        let inPlace = answer(canvas, place: place, size: size, sx: 1, sy: 1, dx: 0, dy: 0, seed: 20)
        let straight = RoomCanvas.Fit(scaleX: 1, scaleY: 1, dx: 0, dy: 0, rotation: 0)
        let jitter = RoomCanvas.Fit(scaleX: 0.9985, scaleY: 0.9985, dx: 1.2, dy: 0.7, rotation: 0.03)
        XCTAssertEqual(RoomCanvas.settled(jitter, canvas: canvas, result: inPlace, place: place), straight)
        XCTAssertEqual(RoomCanvas.settled(straight, canvas: canvas, result: inPlace, place: place), straight)
        let out = CGSize(width: 1834, height: 1032)
        let moved = answer(canvas, place: place, size: out, sx: 1.433, sy: 1.433, dx: 3.3, dy: -2.6, seed: 21)
        let fit = try XCTUnwrap(RoomCanvas.register(canvas: canvas, result: moved, place: place))
        XCTAssertEqual(RoomCanvas.settled(fit, canvas: canvas, result: moved, place: place), fit, "a real shift is kept")
    }

    func testUnacceptableFit() {
        let canvas = CGSize(width: 3840, height: 2160), result = CGSize(width: 5504, height: 3072)
        let ex = 5504.0 / 3840, ey = 3072.0 / 2160
        XCTAssertTrue(RoomCanvas.acceptable(.init(scaleX: ex * 0.9996, scaleY: ey * 1.009, dx: 2, dy: -5, rotation: 0.1), canvas: canvas, result: result))
        XCTAssertFalse(RoomCanvas.acceptable(.init(scaleX: ex * 1.03, scaleY: ey, dx: 0, dy: 0, rotation: 0), canvas: canvas, result: result))
        XCTAssertFalse(RoomCanvas.acceptable(.init(scaleX: ex, scaleY: ey * 1.03, dx: 0, dy: 0, rotation: 0), canvas: canvas, result: result))
        XCTAssertFalse(RoomCanvas.acceptable(.init(scaleX: ex, scaleY: ey, dx: 0, dy: 0, rotation: 1), canvas: canvas, result: result))
    }

    func testDeskLine() {
        // The frame is 648 tall, so the 6% scan reaches 38 rows, past the 28-row desk.
        let size = CGSize(width: 1920, height: 1080)
        let place = RoomCanvas.place(camera: CGSize(width: 1920, height: 1440), size: .medium, in: size)
        let canvas = noise(1920, 1080, seed: 4)
        XCTAssertNil(RoomCanvas.deskLine(canvas: canvas, aligned: canvas, place: place))
        let c = context(1920, 1080)
        c.draw(canvas, in: CGRect(origin: .zero, size: size))
        c.setFillColor(red: 0.36, green: 0.22, blue: 0.12, alpha: 1)
        c.fill(CGRect(x: 0, y: 1080 - place.maxY, width: 1920, height: 28))
        let line = RoomCanvas.deskLine(canvas: canvas, aligned: c.makeImage()!, place: place)
        XCTAssertEqual(line ?? 0, Double(place.maxY - 28), accuracy: 1)
    }

    /// Wood, about 120 bright.
    private static let wood: [UInt8] = [150, 112, 80]

    /// A `w` x `h` picture: gray 70 above the row `step` (from the top), wood from it down, and a dark mic stripe down the middle tenth of the columns, over both. nil: gray all the way down.
    private func deskPicture(_ w: Int, _ h: Int, step: Int?) -> CGImage {
        var b = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            let c: [UInt8] = abs(x - w / 2) < w / 20 ? [25, 25, 28] : step.map { y >= $0 } == true ? Self.wood : [70, 70, 70]
            for j in 0..<3 { b[i + j] = c[j] }
        } }
        return image(b, w, h)
    }

    private var deskPlace: CGRect { RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: CGSize(width: 1280, height: 720)) }

    func testDeskTop() {
        // The frame's bottom is row 554; 8% of 720 is about 58 rows.
        let place = deskPlace, b = Int(place.maxY)
        XCTAssertEqual(RoomCanvas.deskTop(aligned: deskPicture(1280, 720, step: b + 40), place: place) ?? 0, b + 40, accuracy: 1)
        XCTAssertNil(RoomCanvas.deskTop(aligned: deskPicture(1280, 720, step: nil), place: place), "no step")
        XCTAssertNil(RoomCanvas.deskTop(aligned: deskPicture(1280, 720, step: b + 80), place: place), "a step past 8%")
    }

    func testLayersPullTheDeskUpToTheFrame() {
        let place = deskPlace, b = Int(place.maxY), x0 = Int(place.minX), x1 = Int(place.maxX)
        let frame = flat(Int(place.width), Int(place.height), SIMD3(70, 70, 70)), light = RoomCanvas.cube { $0 }
        let room = bytes(RoomCanvas.layers(aligned: deskPicture(1280, 720, step: b + 40), frame: frame, place: place, desk: nil, light: light).room)
        // Right under the frame's bottom, across its columns (off the mic) and at the picture's far left and right, is the desk.
        for x in [0, x0, x0 + 100, 560, 720, x1 - 1, 1279] {
            let p = pixel(room, 1280, x, b)
            for j in 0..<3 { XCTAssertLessThanOrEqual(abs(p[j] - Int(Self.wood[j])), 3, "at \(x): \(p)") }
        }
        // Above the frame's bottom is still wall: the desk stops at the frame's bottom row.
        for x in [0, x0 - 20, x1 + 20, 1279] { XCTAssertLessThanOrEqual(abs(pixel(room, 1280, x, b - 1)[1] - 70), 3, "above, at \(x)") }
        // No step under the frame: the room as it was.
        let plain = bytes(RoomCanvas.layers(aligned: deskPicture(1280, 720, step: nil), frame: frame, place: place, desk: nil, light: light).room)
        XCTAssertLessThanOrEqual(abs(pixel(plain, 1280, 0, b)[1] - 70), 3)
        // The desk already starts inside the frame: nothing is pulled up, even with a step under it.
        let inside = bytes(RoomCanvas.layers(aligned: deskPicture(1280, 720, step: b + 40), frame: frame, place: place, desk: 20, light: light).room)
        XCTAssertLessThanOrEqual(abs(pixel(inside, 1280, 0, b)[1] - 70), 3)
        // With the brown band the model gets it right: its desk starts right at the frame's bottom edge. Nothing is pulled, and the desk still starts there.
        let right = deskPicture(1280, 720, step: b), kept = bytes(RoomCanvas.layers(aligned: right, frame: frame, place: place, desk: nil, light: light).room), was = bytes(right)
        for x in [0, x0 + 100, x1 + 20, 1279] {
            XCTAssertLessThanOrEqual(abs(pixel(kept, 1280, x, b)[1] - Int(Self.wood[1])), 3, "desk at the edge, at \(x)")
            XCTAssertLessThanOrEqual(abs(pixel(kept, 1280, x, b - 1)[1] - 70), 3, "wall above, at \(x)")
            for y in [b + 20, b + 60, 719] { XCTAssertEqual(pixel(kept, 1280, x, y), pixel(was, 1280, x, y), "below, at \(x), \(y)") }
        }
    }

    /// A laptop and a notebook on a desk that already starts at the frame's bottom edge are not the desk's start: nothing is pulled up, so a mic that crosses the edge is not cut.
    /// (The step `deskTop` finds there is their tops. Pulled up by it, everything under the frame moved up 45 to 80 pixels of 2160.)
    func testThingsOnTheDeskAreNotItsStart() {
        let place = deskPlace, b = Int(place.maxY), x0 = Int(place.minX), x1 = Int(place.maxX), w = 1280, h = 720
        // The camera's last rows are a dark sweater. The model's desk starts at the edge, and 30 rows under it most of the frame's columns are a dark laptop.
        let frame = flat(Int(place.width), Int(place.height), SIMD3(30, 30, 34)), light = RoomCanvas.cube { $0 }
        var px = bytes(deskPicture(w, h, step: b))
        for y in (b + 30)..<(b + 130) { for x in (x0 + 20)..<(x1 - 20) { let i = (y * w + x) * 4; px[i] = 52; px[i + 1] = 52; px[i + 2] = 55 } }
        let aligned = image(px, w, h)
        XCTAssertNotNil(RoomCanvas.deskTop(aligned: aligned, place: place), "the laptop's top reads as a step")
        XCTAssertFalse(RoomCanvas.carriedOn(aligned: aligned, frame: frame, place: place))
        let room = bytes(RoomCanvas.layers(aligned: aligned, frame: frame, place: place, desk: nil, light: light).room)
        for x in [x0 + 100, 560, 720] {
            for y in [b + 4, b + 24] { XCTAssertEqual(pixel(room, w, x, y), pixel(px, w, x, y), "desk kept at \(x), \(y)") }
            XCTAssertEqual(pixel(room, w, x, b + 34), pixel(px, w, x, b + 34), "laptop where it was, at \(x)")
        }
        // The model did paint the sweater on under the edge, and its desk starts 40 rows down: carried on, and pulled up as before.
        let sleeve = flat(Int(place.width), Int(place.height), SIMD3(70, 70, 70))
        XCTAssertTrue(RoomCanvas.carriedOn(aligned: deskPicture(w, h, step: b + 40), frame: sleeve, place: place))
    }

    /// Pulling the desk up moves what stands on it too, in one piece: a white mug across the desk's edge, beside the frame, is still white all the way down, and the wall high above is as it was.
    func testLiftNeverCutsWhatStandsOnTheDesk() throws {
        let w = 1280, h = 720, from = 594, to = 554, ease = 160
        var b = bytes(deskPicture(w, h, step: from))
        for y in (from - 60)..<(from + 60) { for x in 100..<160 { for j in 0..<3 { b[(y * w + x) * 4 + j] = 240 } } }
        let before = b, after = bytes(RoomCanvas.lift(image(b, w, h), from: from, to: to, ease: ease))
        // The desk starts at the frame's bottom row, beside the mug and far from it.
        for x in [20, 300, 1200] {
            XCTAssertLessThanOrEqual(abs(pixel(after, w, x, to + 1).x - Int(Self.wood[0])), 4, "desk at \(x)")
            XCTAssertLessThanOrEqual(abs(pixel(after, w, x, to - 2).x - 70), 4, "wall at \(x)")
        }
        // The mug: one white run down its column, across the desk's edge, with no wall or wood in it.
        let column = (0..<h).map { pixel(after, w, 130, $0).x > 200 }
        let first = try XCTUnwrap(column.firstIndex(of: true)), last = try XCTUnwrap(column.lastIndex(of: true))
        XCTAssertTrue(column[first...last].allSatisfy { $0 }, "the mug is in one piece")
        XCTAssertTrue(first < to && last > to, "it stands across the desk's edge: \(first)...\(last)")
        XCTAssertGreaterThan(last - first, 100, "and keeps its height, about")
        // Above the ease nothing moved.
        XCTAssertEqual(Array(after[0..<((to - ease) * w * 4)]), Array(before[0..<((to - ease) * w * 4)]))
        // With no ease the rows above the edge stay where they were, as before.
        let hard = bytes(RoomCanvas.lift(image(b, w, h), from: from, to: to))
        XCTAssertEqual(Array(hard[0..<(to * w * 4)]), Array(before[0..<(to * w * 4)]))
    }

    /// A `w` x `h` picture of gray 200 with a dark bar from column `bar` 40 wide, top to bottom.
    private func barPicture(_ w: Int, _ h: Int, bar: Int) -> CGImage {
        var b = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let v: UInt8 = x >= bar && x < bar + 40 ? 25 : 200
            for j in 0..<3 { b[(y * w + x) * 4 + j] = v }
        } }
        return image(b, w, h)
    }

    /// The first column of row `y` darker than halfway between the bar and the gray.
    private func barStart(_ p: [UInt8], _ w: Int, _ y: Int) -> Int? {
        (0..<w).first { p[(y * w + $0) * 4] < 112 }
    }

    /// The model drew the frame's bar 12 px right of the real one, and carried its own on below the edge: right under the edge it now starts where the real one ends, back to the model's by `matchReach`.
    func testMatchBelowLinesUpWithTheRealFrame() {
        let place = deskPlace, b = Int(place.maxY), x0 = Int(place.minX), reach = Int((RoomCanvas.matchReach * 720).rounded())
        let aligned = barPicture(1280, 720, bar: 612), frame = barPicture(Int(place.width), Int(place.height), bar: 600 - x0)
        let before = bytes(aligned), after = bytes(RoomCanvas.matchBelow(aligned: aligned, frame: frame, place: place))
        XCTAssertEqual(barStart(after, 1280, b) ?? 0, 600, accuracy: 1, "right under the edge")
        XCTAssertEqual(barStart(after, 1280, b + reach) ?? 0, 612, accuracy: 0, "at the reach")
        XCTAssertEqual(Array(after[0..<(b * 1280 * 4)]), Array(before[0..<(b * 1280 * 4)]), "above the edge")
        // Halfway down it is between the two.
        let half = barStart(after, 1280, b + reach / 2) ?? 0
        XCTAssertTrue((601...611).contains(half), "halfway: \(half)")
    }

    /// Nothing outside the frame's columns moves, however far the model's frame is off: a mug standing just beside the frame keeps its shape.
    func testMatchBelowLeavesWhatIsBesideTheFrameAlone() {
        let place = deskPlace, b = Int(place.maxY), x0 = Int(place.minX), x1 = Int(place.maxX)
        var a = bytes(barPicture(1280, 720, bar: 612))
        // A second bar, 10 px right of the frame, top to bottom.
        for y in 0..<720 { for x in (x1 + 10)..<(x1 + 50) { for j in 0..<3 { a[(y * 1280 + x) * 4 + j] = 25 } } }
        let frame = barPicture(Int(place.width), Int(place.height), bar: 600 - x0)
        let after = bytes(RoomCanvas.matchBelow(aligned: image(a, 1280, 720), frame: frame, place: place))
        XCTAssertEqual(barStart(after, 1280, b) ?? 0, 600, accuracy: 1, "under the frame it is lined up")
        var moved = 0
        for y in 0..<720 { for x in 0..<1280 where (x < x0 || x >= x1) && pixel(after, 1280, x, y) != pixel(a, 1280, x, y) { moved += 1 } }
        XCTAssertEqual(moved, 0, "beside the frame nothing moves")
    }

    /// The model's frame is read from the picture as it was before its desk was pulled up, when one is given.
    func testMatchBelowReadsThePictureItIsGiven() {
        let place = deskPlace, b = Int(place.maxY), x0 = Int(place.minX)
        let frame = barPicture(Int(place.width), Int(place.height), bar: 600 - x0)
        let shown = barPicture(1280, 720, bar: 612), kept = barPicture(1280, 720, bar: 600)
        // Read from a picture whose frame is the real one: nothing moves, though the picture shown is 12 px off.
        XCTAssertEqual(bytes(RoomCanvas.matchBelow(aligned: shown, measured: kept, frame: frame, place: place)), bytes(shown))
        // Read from one that is off: the picture shown is moved by what was read.
        let after = bytes(RoomCanvas.matchBelow(aligned: kept, measured: shown, frame: frame, place: place))
        XCTAssertEqual(barStart(after, 1280, b) ?? 0, 588, accuracy: 1)
    }

    /// With the mask the frame is kept: the model's frame is the real one, so nothing under the edge moves.
    func testMatchBelowLeavesAKeptFrameAlone() {
        let place = deskPlace, x0 = Int(place.minX)
        let aligned = barPicture(1280, 720, bar: 600), frame = barPicture(Int(place.width), Int(place.height), bar: 600 - x0)
        XCTAssertEqual(bytes(RoomCanvas.matchBelow(aligned: aligned, frame: frame, place: place)), bytes(aligned))
    }

    func testMatchBelowLeavesPlainPicturesAlone() {
        let place = deskPlace
        let aligned = flat(1280, 720, SIMD3(120, 110, 100)), frame = flat(Int(place.width), Int(place.height), SIMD3(70, 70, 70))
        XCTAssertEqual(bytes(RoomCanvas.matchBelow(aligned: aligned, frame: frame, place: place)), bytes(aligned))
    }

    /// Applies a cube the way the compositor will.
    private func applied(_ cube: Data, to i: CGImage) -> [UInt8] {
        let out = GradeTools.apply(cube: cube, to: CIImage(cgImage: i))
        return bytes(CIContext().createCGImage(out, from: out.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
    }

    /// The left and right 20% and the top 20%.
    private func inRing(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Bool { x < w / 5 || x >= w - w / 5 || y < h / 5 }

    /// How far apart two pictures' mean colors are where `keep` holds: the sum over red, green and blue, 0 to 765. The cubes match colors as a whole, not pixel by pixel.
    private func colorDistance(_ a: [UInt8], _ b: [UInt8], _ w: Int, _ h: Int, keep: (Int, Int) -> Bool = { _, _ in true }) -> Double {
        var sa = SIMD3<Double>.zero, sb = SIMD3<Double>.zero, n = 0.0
        for y in 0..<h { for x in 0..<w where keep(x, y) {
            let i = (y * w + x) * 4
            sa += SIMD3(Double(a[i]), Double(a[i + 1]), Double(a[i + 2]))
            sb += SIMD3(Double(b[i]), Double(b[i + 1]), Double(b[i + 2]))
            n += 1
        } }
        let d = (sa - sb) / n
        return abs(d.x) + abs(d.y) + abs(d.z)
    }

    func testMatchCubeUsesRings() {
        let w = 320, h = 180
        let reference = noise(w, h, seed: 5, tint: SIMD3(0.5, 0.8, 1))
        var t = bytes(reference)
        let middle = bytes(noise(w, h, seed: 6, tint: SIMD3(1, 0.3, 0.2)))
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            if inRing(x, y, w, h) {
                t[i] = UInt8(min(255, Int(t[i]) + 20)); t[i + 2] = UInt8(max(0, Int(t[i + 2]) - 15))
            } else {
                for j in 0..<3 { t[i + j] = middle[i + j] }
            }
        } }
        let take = image(t, w, h)
        let cube = RoomCanvas.matchCube(reference: reference, take: take)
        XCTAssertEqual(cube.count, 33 * 33 * 33 * 4 * 4)
        let ring = { (x: Int, y: Int) in self.inRing(x, y, w, h) }
        let before = colorDistance(bytes(reference), t, w, h, keep: ring), after = colorDistance(applied(cube, to: reference), t, w, h, keep: ring)
        XCTAssertLessThanOrEqual(after, before / 2, "before \(before), after \(after)")
        // Had it looked at the middle, it would have gone red.
        let red = RoomCanvas.lightCube(model: reference, real: take)
        XCTAssertGreaterThan(colorDistance(applied(red, to: reference), t, w, h, keep: ring), after * 2)
    }

    func testLightCubeMovesModelToReal() {
        let w = 320, h = 180
        let real = noise(w, h, seed: 7, tint: SIMD3(0.6, 0.9, 1))
        var m = bytes(real)
        for i in stride(from: 0, to: m.count, by: 4) { m[i] = UInt8(min(255, Int(m[i]) + 18)); m[i + 2] = UInt8(max(0, Int(m[i + 2]) - 12)) }
        let model = image(m, w, h)
        let cube = RoomCanvas.lightCube(model: model, real: real)
        let r = bytes(real)
        let before = colorDistance(m, r, w, h), after = colorDistance(applied(cube, to: model), r, w, h)
        XCTAssertLessThanOrEqual(after, before / 2, "before \(before), after \(after)")
    }

    func testLightCubeIdentityOnSamePicture() {
        let w = 320, h = 180
        // A plain wall: a soft gradient in the middle tones with a little grain. And a textured picture.
        var rng = Seeded(state: 15)
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4, grain = Int.random(in: -3...3, using: &rng)
            bytes[i] = UInt8(150 + x / 8 + grain); bytes[i + 1] = UInt8(140 + y / 6 + grain); bytes[i + 2] = UInt8(125 + grain)
        } }
        for picture in [image(bytes, w, h), noise(w, h, seed: 16)] {
            let before = self.bytes(picture)
            for cube in [RoomCanvas.lightCube(model: picture, real: picture), RoomCanvas.matchCube(reference: picture, take: picture)] {
                let after = applied(cube, to: picture)
                var worst = 0
                for i in before.indices where i % 4 != 3 { worst = max(worst, abs(Int(before[i]) - Int(after[i]))) }
                XCTAssertLessThanOrEqual(worst, 2)
            }
        }
    }

    func testPlainWallMatchedToItselfChangesNothing() {
        // A neutral gray wall, the same fine grain on red, green and blue: its a and b spreads are tiny and equal.
        let w = 320, h = 180
        var rng = Seeded(state: 17)
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) { let v = UInt8(128 + Int.random(in: -2...2, using: &rng)); bytes[i * 4] = v; bytes[i * 4 + 1] = v; bytes[i * 4 + 2] = v }
        let wall = image(bytes, w, h)
        let colorful = noise(w, h, seed: 18)
        let before = self.bytes(colorful)
        for cube in [RoomCanvas.lightCube(model: wall, real: wall), RoomCanvas.matchCube(reference: wall, take: wall)] {
            let after = applied(cube, to: colorful)
            var worst = 0
            for i in before.indices where i % 4 != 3 { worst = max(worst, abs(Int(before[i]) - Int(after[i]))) }
            XCTAssertLessThanOrEqual(worst, 2)
        }
    }

    func testFits() {
        let w = 640, h = 480
        let reference = noise(w, h, seed: 8)
        XCTAssertEqual(RoomCanvas.fits(reference: reference, take: reference), true)
        func moved(_ dx: Int, middle: Bool = false) -> CGImage {
            let c = context(w, h)
            c.draw(noise(w, h, seed: 9), in: CGRect(x: 0, y: 0, width: w, height: h))
            c.draw(reference, in: CGRect(x: dx, y: 0, width: w, height: h))
            if middle { c.draw(noise(w, h, seed: 30, tint: SIMD3(1, 0.4, 0.3)).cropping(to: CGRect(x: 128, y: 96, width: 384, height: 384))!, in: CGRect(x: 128, y: 0, width: 384, height: 384)) }
            return c.makeImage()!
        }
        XCTAssertEqual(RoomCanvas.fits(reference: reference, take: moved(0, middle: true)), true, "the middle is never looked at")
        XCTAssertEqual(RoomCanvas.fits(reference: reference, take: moved(2)), true, "0.3% of the width")
        XCTAssertEqual(RoomCanvas.fits(reference: reference, take: moved(32)), false, "5% of the width")
        // Plain gray rings: nothing to line up with, so it can't say.
        let gray = context(w, h)
        gray.setFillColor(gray: 0.5, alpha: 1)
        gray.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let flat = gray.makeImage()!
        XCTAssertNil(RoomCanvas.fits(reference: flat, take: flat))
        XCTAssertNil(RoomCanvas.fits(reference: flat, take: reference))
    }

    func testLayers() {
        let size = CGSize(width: 1280, height: 720)
        let place = RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: size)
        let aligned = noise(1280, 720, seed: 11), frame = noise(Int(place.width), Int(place.height), seed: 12)
        let light = RoomCanvas.lightCube(model: aligned, real: frame)
        let desk = Double(place.maxY - 20)
        let made = RoomCanvas.layers(aligned: aligned, frame: frame, place: place, desk: desk, light: light), room = made.room, under = made.desk
        XCTAssertNil(made.matte, "no join asked for, none made")
        XCTAssertEqual(room.width, 1280)
        let r = bytes(room), f = bytes(frame)
        var off = 0
        for y in 0..<frame.height { for x in 0..<frame.width where pixel(r, 1280, x + Int(place.minX), y + Int(place.minY)) != pixel(f, frame.width, x, y) { off += 1 } }
        XCTAssertEqual(off, 0, "frame pixels changed")
        let d = bytes(try! XCTUnwrap(under))
        for x in [0, 400, 640, 1279] {
            XCTAssertEqual(pixel(d, 1280, x, Int(desk) - 3).w, 0, "above the line at \(x)")
            XCTAssertEqual(pixel(d, 1280, x, Int(desk) + 3).w, 255, "below the line at \(x)")
            XCTAssertEqual(pixel(d, 1280, x, 719).w, 255)
        }
        XCTAssertNil(RoomCanvas.layers(aligned: aligned, frame: frame, place: place, desk: nil, light: light).desk)
    }

    // MARK: The light and the join

    /// A plain picture, red green blue.
    private func flat(_ w: Int, _ h: Int, _ rgb: SIMD3<Int>) -> CGImage {
        var b = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) { for j in 0..<3 { b[i * 4 + j] = UInt8(rgb[j]) } }
        return image(b, w, h)
    }

    private let plainSize = CGSize(width: 1280, height: 720)
    private var plainPlace: CGRect { RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: plainSize) }

/// A picture `w` x `h` where `color(x, y)` gives each pixel's red, green and blue.
    private func painted(_ w: Int, _ h: Int, _ color: (Int, Int) -> SIMD3<Int>) -> CGImage {
        var b = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { let c = color(x, y); for j in 0..<3 { b[(y * w + x) * 4 + j] = UInt8(min(max(c[j], 0), 255)) } } }
        return image(b, w, h)
    }

    private func close(_ p: SIMD4<Int>, _ rgb: SIMD3<Int>, within: Int, _ why: String, file: StaticString = #filePath, line: UInt = #line) {
        for j in 0..<3 { XCTAssertLessThanOrEqual(abs(p[j] - rgb[j]), within, "\(why): \(p)", file: file, line: line) }
    }

    /// The model made the whole picture a fifth darker: the frame's own light comes back, inside the frame and all around it.
    func testRelightBringsBackTheFramesLight() {
        let place = plainPlace, w = 1280, real = SIMD3(150, 120, 90)
        let frame = flat(Int(place.width), Int(place.height), real)
        let out = bytes(RoomCanvas.relight(aligned: flat(w, 720, SIMD3(120, 96, 72)), real: frame, place: place))
        close(pixel(out, w, 640, 340), real, within: 3, "inside the frame")
        close(pixel(out, w, Int(place.minX) - 20, 340), real, within: 3, "just left of it")
        close(pixel(out, w, 640, Int(place.maxY) + 30), real, within: 3, "under it")
        close(pixel(out, w, 5, 5), real, within: 3, "the far corner")
    }

    /// Light the model changed in one part of the frame is put back there, and carried out beside that part; the rest is left alone.
    func testRelightFollowsLocalLight() {
        let place = plainPlace, w = 1280, x0 = Int(place.minX), real = SIMD3(150, 120, 90), dark = SIMD3(125, 100, 75)
        let frame = flat(Int(place.width), Int(place.height), real)
        // The model darkened everything left of a line a third of the way into the frame.
        let model = painted(w, 720) { x, _ in x < x0 + 192 ? dark : real }
        let out = bytes(RoomCanvas.relight(aligned: model, real: frame, place: place))
        close(pixel(out, w, x0 + 60, 340), real, within: 5, "the darkened part of the frame")
        close(pixel(out, w, x0 + 420, 340), real, within: 3, "the rest of the frame")
        close(pixel(out, w, x0 - 30, 340), real, within: 10, "beside the darkened part")
        close(pixel(out, w, Int(place.maxX) + 30, 340), real, within: 3, "beside the rest")
    }

    /// A small thing the model drew differently is not light: it stays as drawn, and what is around it is not lit by it.
    func testRelightIgnoresWhatWasDrawnDifferently() {
        let place = plainPlace, w = 1280, x0 = Int(place.minX), y0 = Int(place.minY), real = SIMD3(150, 120, 90)
        let frame = flat(Int(place.width), Int(place.height), real)
        let model = painted(w, 720) { x, y in (x0 + 200..<x0 + 216).contains(x) && (y0 + 200..<y0 + 216).contains(y) ? SIMD3(10, 10, 10) : real }
        let out = bytes(RoomCanvas.relight(aligned: model, real: frame, place: place))
        XCTAssertLessThan(pixel(out, w, x0 + 208, y0 + 208).x, 60, "the thing itself stays dark")
        close(pixel(out, w, x0 + 260, y0 + 208), real, within: 3, "beside it")
        close(pixel(out, w, x0 + 208, y0 + 150), real, within: 3, "above it")
    }

    /// A big part of the frame the model drew again (a doorway it closed, a wall where the hall was) is not light either: the room beside it is not darkened or brightened by it.
    func testRelightIgnoresABigPartDrawnAgain() {
        let place = plainPlace, w = 1280, x0 = Int(place.minX), y0 = Int(place.minY), real = SIMD3(150, 120, 90)
        // The real frame has a dark hall in its top left corner, a quarter of its width and height. The model drew plain wall there.
        let frame = painted(Int(place.width), Int(place.height)) { x, y in x < Int(place.width) / 4 && y < Int(place.height) / 4 ? SIMD3(50, 45, 40) : real }
        let out = bytes(RoomCanvas.relight(aligned: flat(w, 720, real), real: frame, place: place))
        close(pixel(out, w, x0 - 20, y0 + 30), real, within: 3, "left of the hall")
        close(pixel(out, w, x0 + 40, y0 - 20), real, within: 3, "above the hall")
        close(pixel(out, w, x0 - 20, y0 - 20), real, within: 3, "off its corner")
    }

    /// An answer that carries the frame's wall on has no line where the frame ended. One whose wall is another color from the frame's edge out has a strong one, a thing that stops at the frame's top has some,
    /// and a desk under the frame adds nothing.
    func testStepIsTheLineTheAnswerDrewAroundTheFrame() {
        let place = plainPlace, b = Int(place.maxY), x0 = Int(place.minX), y0 = Int(place.minY), real = SIMD3(150, 120, 90)
        XCTAssertEqual(RoomCanvas.step(answer: flat(1280, 720, real), place: place), 0, accuracy: 0.5)
        let desk = painted(1280, 720) { _, y in y >= b ? SIMD3(60, 40, 30) : real }
        XCTAssertEqual(RoomCanvas.step(answer: desk, place: place), 0, accuracy: 0.5, "the bottom edge is the desk's")
        let other = painted(1280, 720) { x, y in place.contains(CGPoint(x: x, y: y)) ? real : SIMD3(110, 100, 95) }
        XCTAssertGreaterThan(RoomCanvas.step(answer: other, place: place), 20, "another wall starts at the frame's edge")
        // A lamp's glow that stops at the frame's top, over the middle third of its width.
        let third = Int(place.width) / 3
        let glow = painted(1280, 720) { x, y in y >= y0 && y < b && x >= x0 + third && x < x0 + 2 * third ? SIMD3(240, 230, 200) : real }
        let cut = RoomCanvas.step(answer: glow, place: place)
        XCTAssertGreaterThan(cut, 5)
        XCTAssertLessThan(cut, RoomCanvas.step(answer: other, place: place))
        // The same glow carried on above the frame: no line along the top.
        let carried = painted(1280, 720) { x, y in y < b && x >= x0 + third && x < x0 + 2 * third ? SIMD3(240, 230, 200) : real }
        XCTAssertLessThan(RoomCanvas.step(answer: carried, place: place), cut / 2)
    }

    /// A wall with a bar (a mic) from top to bottom, a desk under the frame's bottom edge beside the bar.
    private func crossing(_ w: Int, _ h: Int, edge: Int, bar: Range<Int>, wall: SIMD3<Int>, mic: SIMD3<Int>, desk: SIMD3<Int>) -> CGImage {
        painted(w, h) { x, y in bar.contains(x) ? mic : y >= edge ? desk : wall }
    }

    /// The model drew the mic darker than it is, and carried its own on under the frame. Right under the edge the mic now has the real frame's tone, easing back to the model's by `carryReach`;
    /// the desk beside it and everything above the edge are as they were.
    func testCarryBelowGivesWhatCrossesTheEdgeTheFramesTone() {
        let place = plainPlace, b = Int(place.maxY), x0 = Int(place.minX), bar = (x0 + 200)..<(x0 + 280)
        let wall = SIMD3(150, 140, 130), desk = SIMD3(110, 80, 60)
        let lit = crossing(1280, 720, edge: b, bar: bar, wall: wall, mic: SIMD3(40, 40, 40), desk: desk)
        let frame = painted(Int(place.width), Int(place.height)) { x, _ in (200..<280).contains(x) ? SIMD3(60, 60, 60) : wall }
        let before = bytes(lit), after = bytes(RoomCanvas.carryBelow(lit: lit, frame: frame, place: place))
        XCTAssertEqual(pixel(after, 1280, x0 + 240, b).x, 60, accuracy: 3, "right under the edge the mic is the real one's tone")
        let reach = Int(RoomCanvas.carryReach * 720)
        XCTAssertEqual(pixel(after, 1280, x0 + 240, b + reach + 2).x, 40, accuracy: 1, "past the reach it is the model's")
        let half = pixel(after, 1280, x0 + 240, b + reach / 2).x
        XCTAssertTrue((43...57).contains(half), "halfway: \(half)")
        XCTAssertEqual(Array(after[0..<(b * 1280 * 4)]), Array(before[0..<(b * 1280 * 4)]), "above the edge")
        for x in [x0 + 100, x0 + 180, x0 + 300, x0 + 400] {
            XCTAssertEqual(pixel(after, 1280, x, b + 6).x, 110, accuracy: 1, "the desk beside the mic, at \(x)")
        }
    }

    /// Where the desk starts at the frame's bottom edge nothing carries on, however unlike the frame's last rows are: the picture is as it was.
    func testCarryBelowLeavesTheDeskAlone() {
        let place = plainPlace, b = Int(place.maxY)
        let lit = painted(1280, 720) { _, y in y >= b ? SIMD3(110, 80, 60) : SIMD3(30, 30, 36) }
        let frame = flat(Int(place.width), Int(place.height), SIMD3(22, 22, 26))
        XCTAssertEqual(bytes(RoomCanvas.carryBelow(lit: lit, frame: frame, place: place)), bytes(lit))
    }

    /// The model kept the frame's tone: nothing changes.
    func testCarryBelowLeavesAKeptToneAlone() {
        let place = plainPlace, b = Int(place.maxY), x0 = Int(place.minX), wall = SIMD3(150, 140, 130)
        let lit = crossing(1280, 720, edge: b, bar: (x0 + 200)..<(x0 + 280), wall: wall, mic: SIMD3(40, 40, 40), desk: SIMD3(110, 80, 60))
        let frame = painted(Int(place.width), Int(place.height)) { x, _ in (200..<280).contains(x) ? SIMD3(40, 40, 40) : wall }
        XCTAssertEqual(bytes(RoomCanvas.carryBelow(lit: lit, frame: frame, place: place)), bytes(lit))
    }

    /// A gray picture's value at (x, y) from the top left.
    private func gray(_ image: CGImage, _ x: Int, _ y: Int) -> Int { Int(RoomCanvas.rgba(image)[(y * image.width + x) * 4]) }

    /// The model kept the frame: the camera shows right up to the frame's edges, fading over a fade's width at the sides and top, hard along the bottom, and nothing is given up.
    func testMatteOfAKeptFrameIsTheFrame() {
        let place = plainPlace, x0 = Int(place.minX), y0 = Int(place.minY), x1 = Int(place.maxX), b = Int(place.maxY), real = SIMD3(150, 120, 90)
        let made = RoomCanvas.matte(lit: flat(1280, 720, real), real: flat(Int(place.width), Int(place.height), real), place: place)
        XCTAssertEqual(made.given, 0)
        XCTAssertEqual(CGSize(width: made.image.width, height: made.image.height), plainSize)
        let fade = Int(RoomCanvas.matteFade * 720 / 2160)
        XCTAssertEqual(gray(made.image, 640, 340), 255)
        for (x, y) in [(x0 - 1, 340), (x1, 340), (640, y0 - 1), (640, b), (5, 5)] { XCTAssertEqual(gray(made.image, x, y), 0, "outside at \(x), \(y)") }
        XCTAssertLessThan(gray(made.image, x0, 340), 30, "the left edge starts clear")
        XCTAssertEqual(gray(made.image, x0 + fade, 340), 255, "and is solid a fade in")
        XCTAssertLessThan(gray(made.image, x1 - 1, 340), 30)
        XCTAssertEqual(gray(made.image, x1 - 1 - fade, 340), 255)
        XCTAssertLessThan(gray(made.image, 640, y0), 30)
        XCTAssertEqual(gray(made.image, 640, y0 + fade), 255)
        XCTAssertEqual(gray(made.image, 640, b - 1), 255, "the bottom edge is hard")
    }

    /// The model painted over a strip inside the left edge: the join moves in to where the two agree again, and no further than `matteReach` however much was painted over.
    func testMatteMovesTheJoinInsideAPaintedEdge() {
        let place = plainPlace, x0 = Int(place.minX), x1 = Int(place.maxX), real = SIMD3(150, 120, 90), fade = Int(RoomCanvas.matteFade * 720 / 2160)
        let frame = flat(Int(place.width), Int(place.height), real)
        func made(_ strip: Int) -> (image: CGImage, given: Double) {
            RoomCanvas.matte(lit: painted(1280, 720) { x, _ in (x0..<x0 + strip).contains(x) ? SIMD3(20, 20, 20) : real }, real: frame, place: place)
        }
        let narrow = made(20)
        XCTAssertEqual(gray(narrow.image, x0 + 10, 340), 0, "the painted strip is the room's")
        XCTAssertEqual(gray(narrow.image, x0 + 20 + 2 * fade + 4, 340), 255, "the camera shows again just past it")
        XCTAssertLessThan(gray(narrow.image, x1 - 1, 340), 30, "the right edge is where it was")
        XCTAssertEqual(gray(narrow.image, x1 - 1 - fade, 340), 255)
        XCTAssertGreaterThan(narrow.given, 0)
        let wide = made(200), most = Int(RoomCanvas.matteReach * place.width)
        XCTAssertEqual(gray(wide.image, x0 + most / 2, 340), 0)
        XCTAssertEqual(gray(wide.image, x0 + most + fade + 6, 340), 255, "never further in than the reach")
        XCTAssertGreaterThan(wide.given, narrow.given, "more painted over, more given up")
        XCTAssertLessThanOrEqual(wide.given, 1)
    }

    /// The model stood a laptop in front of the frame's bottom left corner, a fifth of the frame in: by the bottom corners the join goes that far, and the laptop is whole.
    /// The same thing halfway up the frame is only given up as far as any edge is.
    func testMatteGivesUpACornerToWhatStandsInFrontOfIt() {
        let place = plainPlace, x0 = Int(place.minX), y0 = Int(place.minY), b = Int(place.maxY), real = SIMD3(150, 120, 90), fade = Int(RoomCanvas.matteFade * 720 / 2160)
        let frame = flat(Int(place.width), Int(place.height), real), wide = Int(0.2 * place.width)
        func made(rows: Range<Int>) -> CGImage {
            RoomCanvas.matte(lit: painted(1280, 720) { x, y in (x0..<x0 + wide).contains(x) && rows.contains(y) ? SIMD3(20, 20, 20) : real }, real: frame, place: place).image
        }
        let corner = made(rows: b - 100..<b)
        XCTAssertEqual(gray(corner, x0 + wide / 2, b - 50), 0, "the laptop's middle is the room's")
        XCTAssertEqual(gray(corner, x0 + wide - 8, b - 50), 0, "and so is its far side")
        XCTAssertEqual(gray(corner, x0 + wide + 2 * fade + 6, b - 50), 255, "the camera shows again past it")
        XCTAssertEqual(gray(corner, x0 + wide / 2, b - 100 - 3 * fade - 8), 255, "and above it")
        XCTAssertEqual(gray(corner, x0 + wide / 2, y0 + 100), 255)
        let middle = made(rows: y0 + 150..<y0 + 250), most = Int(RoomCanvas.matteReach * place.width)
        XCTAssertEqual(gray(middle, x0 + most / 2, y0 + 200), 0)
        XCTAssertEqual(gray(middle, x0 + most + fade + 6, y0 + 200), 255, "halfway up, never further in than the edges' reach")
    }

    /// What stands in front of a bottom corner is given up from its top down to the desk, also where it looks like what the camera has behind it: a white mug in front of a white bowl.
    func testMatteKeepsAStandingThingWholeDownToTheDesk() {
        let place = plainPlace, x0 = Int(place.minX), b = Int(place.maxY), real = SIMD3(150, 120, 90), fade = Int(RoomCanvas.matteFade * 720 / 2160)
        let frame = flat(Int(place.width), Int(place.height), real), wide = Int(0.15 * place.width)
        // The model's mug: unlike the frame over its top 30 rows, and just like it under that.
        let lit = painted(1280, 720) { x, y in (x0..<x0 + wide).contains(x) && (b - 90..<b - 60).contains(y) ? SIMD3(20, 20, 20) : real }
        let made = RoomCanvas.matte(lit: lit, real: frame, place: place).image
        for y in [b - 75, b - 40, b - 2] { XCTAssertEqual(gray(made, x0 + wide / 2, y), 0, "the room's at row \(y)") }
        XCTAssertEqual(gray(made, x0 + wide + 2 * fade + 6, b - 40), 255)
    }

    /// When the desk is pulled up, what the join gives up moves up with the picture, and the camera still shows down to the frame's bottom edge.
    func testLiftedMatteMovesWithThePicture() {
        let w = 200, h = 300, to = 200, from = 240, ease = 80
        // White over rows 20 to 200 (the frame), with a black patch (given up) at columns 0 to 50 from row 150 down.
        var px = [UInt8](repeating: 0, count: w * h)
        for y in 20..<to { for x in 0..<w { px[y * w + x] = x < 50 && y >= 150 ? 0 : 255 } }
        let matte = px.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!.makeImage()!
        }
        let out = RoomCanvas.lifted(matte: matte, from: from, to: to, ease: ease)
        XCTAssertEqual(CGSize(width: out.width, height: out.height), CGSize(width: w, height: h))
        // The patch's top was at row 150, 30 rows into the ease's 80: squeezed by 120 over 80, it is now at row 140.
        XCTAssertEqual(gray(out, 25, 136), 255)
        XCTAssertEqual(gray(out, 25, 144), 0)
        XCTAssertEqual(gray(out, 25, 199), 0)
        // Beside the patch the frame shows down to its last row, and nothing under it.
        XCTAssertEqual(gray(out, 120, 199), 255, "the frame's bottom rows still show")
        XCTAssertEqual(gray(out, 120, 200), 0)
        XCTAssertEqual(gray(out, 120, 100), 255)
        XCTAssertEqual(gray(out, 120, 10), 0)
        // Nothing to pull: the same matte.
        XCTAssertTrue(RoomCanvas.lifted(matte: matte, from: to, to: to, ease: ease) === matte)
    }

    /// With a join, the room's own picture shows in the strip the camera gives up, and the camera's everywhere else in the frame.
    func testLayersShowTheRoomWhereTheJoinGivesUp() {
        let place = plainPlace, w = 1280, x0 = Int(place.minX), real = SIMD3(150, 120, 90), strip = SIMD3(20, 20, 20)
        let frame = flat(Int(place.width), Int(place.height), real)
        let aligned = painted(w, 720) { x, _ in (x0..<x0 + 20).contains(x) ? strip : real }
        let made = RoomCanvas.layers(aligned: aligned, frame: frame, place: place, desk: nil, light: RoomCanvas.cube { $0 }) { lit in
            RoomCanvas.matte(lit: lit, real: frame, place: place).image
        }
        let room = bytes(made.room)
        close(pixel(room, w, x0 + 10, 340), strip, within: 3, "the painted strip stays the room's")
        close(pixel(room, w, 640, 340), real, within: 1, "the camera in the middle")
        XCTAssertNotNil(made.matte)
    }

    func testWithoutFrame() {
        let size = CGSize(width: 1280, height: 720)
        let place = RoomCanvas.place(camera: CGSize(width: 640, height: 480), size: .medium, in: size)
        let c = context(1280, 720)
        c.draw(noise(1280, 720, seed: 13, tint: SIMD3(0.5, 0.8, 1)), in: CGRect(origin: .zero, size: size))
        c.draw(noise(Int(place.width), Int(place.height), seed: 14, tint: SIMD3(1, 0.3, 0.2)), in: CGRect(x: place.minX, y: 720 - place.maxY, width: place.width, height: place.height))
        let room = c.makeImage()!
        let out = RoomCanvas.withoutFrame(room: room, place: place, width: 640)
        XCTAssertEqual(out.width, 640)
        XCTAssertEqual(out.height, 360)
        let small = RoomCanvas.rgba(room, width: 640, height: 360), o = bytes(out)
        let hole = CGRect(x: 176, y: 61, width: 288, height: 216)
        XCTAssertGreaterThan(meanDifference(o, small, width: 640, in: hole), 20)
        // Smooth: neighbours barely differ, unlike the room's own noise.
        var step = 0.0, n = 0.0
        for y in Int(hole.minY)..<Int(hole.maxY) { for x in Int(hole.minX)..<Int(hole.maxX) - 1 {
            let a = pixel(o, 640, x, y), b = pixel(o, 640, x + 1, y)
            step += Double(abs(a.x - b.x) + abs(a.y - b.y) + abs(a.z - b.z)) / 3
            n += 1
        } }
        XCTAssertLessThan(step / n, 1)
        // Outside the frame it is the room.
        XCTAssertLessThan(meanDifference(o, small, width: 640, in: CGRect(x: 0, y: 0, width: 640, height: 50)), 2)
    }

    // MARK: The library on disk

    private func withLibrary(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rooms-\(UUID().uuidString)")
        let before = Rooms.folder
        Rooms.folder = dir
        defer { Rooms.folder = before; try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func picture(_ gray: CGFloat, width: Int = 8, height: Int = 6) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: gray, green: gray, blue: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func room(_ name: String, made: TimeInterval = 1_800_000_000) -> Room {
        var r = sample()
        r.id = UUID()
        r.name = name
        r.made = Date(timeIntervalSince1970: made)
        return r
    }

    func testSaveAndFind() throws {
        try withLibrary { dir in
            let r = room("Office")
            let saved = try Rooms.save(r, image: picture(0.5), desk: picture(0.2), reference: picture(0.8))
            XCTAssertEqual(saved.folder.lastPathComponent, r.id.uuidString)
            XCTAssertEqual(saved.folder.deletingLastPathComponent().standardizedFileURL, dir.standardizedFileURL)
            XCTAssertNotNil(saved.desk)
            XCTAssertEqual(Rooms.image(saved.image)?.width, 8)
            XCTAssertEqual(Rooms.image(saved.reference)?.height, 6)
            XCTAssertEqual(Rooms.find(r.id)?.room, r)
            XCTAssertEqual(Rooms.all().map(\.id), [r.id])
            let text = try String(contentsOf: saved.folder.appendingPathComponent("room.json"), encoding: .utf8)
            XCTAssertTrue(text.contains("\n"))
            XCTAssertTrue(text.contains("2027-"), "dates are ISO 8601")
            let none = try Rooms.save(room("Den"), image: picture(0.5), desk: nil, reference: picture(0.8))
            XCTAssertNil(none.desk)
            XCTAssertEqual(Rooms.all().count, 2)
        }
    }

    func testNamesStayUnique() throws {
        XCTAssertEqual(Rooms.uniqueName("Office", among: []), "Office")
        XCTAssertEqual(Rooms.uniqueName("Office", among: ["Office"]), "Office 2")
        XCTAssertEqual(Rooms.uniqueName("Office", among: ["Office", "office 2"]), "Office 3")
        try withLibrary { _ in
            let a = try Rooms.save(room("Office"), image: picture(0.5), desk: nil, reference: picture(0.5))
            let b = try Rooms.save(room("Office"), image: picture(0.5), desk: nil, reference: picture(0.5))
            XCTAssertEqual(a.room.name, "Office")
            XCTAssertEqual(b.room.name, "Office 2")
            XCTAssertEqual(try Rooms.rename(b.id, to: "  Office  ").name, "Office 2")
            XCTAssertThrowsError(try Rooms.rename(b.id, to: "   "))
        }
    }

    func testRenameKeepsId() throws {
        try withLibrary { _ in
            let saved = try Rooms.save(room("Office"), image: picture(0.5), desk: nil, reference: picture(0.5))
            let renamed = try Rooms.rename(saved.id, to: " Studio ")
            XCTAssertEqual(renamed.name, "Studio")
            XCTAssertEqual(renamed.id, saved.id)
            let found = try XCTUnwrap(Rooms.find(saved.id))
            XCTAssertEqual(found.room.name, "Studio")
            XCTAssertEqual(found.folder.path, saved.folder.path)
        }
    }

    func testTrashMovesFolderAway() throws {
        let fm = FileManager.default
        let fake = fm.temporaryDirectory.appendingPathComponent("fake-trash-\(UUID().uuidString)")
        try fm.createDirectory(at: fake, withIntermediateDirectories: true)
        let before = Rooms.trashItem
        Rooms.trashItem = { try fm.moveItem(at: $0, to: fake.appendingPathComponent($0.lastPathComponent)) }
        defer { Rooms.trashItem = before; try? fm.removeItem(at: fake) }
        try withLibrary { _ in
            let saved = try Rooms.save(room("Office"), image: picture(0.5), desk: nil, reference: picture(0.5))
            try Rooms.trash(saved.id)
            XCTAssertFalse(fm.fileExists(atPath: saved.folder.path))
            XCTAssertTrue(fm.fileExists(atPath: fake.appendingPathComponent(saved.id.uuidString).appendingPathComponent("room.json").path))
            XCTAssertNil(Rooms.find(saved.id))
            XCTAssertTrue(Rooms.all().isEmpty)
            XCTAssertThrowsError(try Rooms.trash(saved.id))
        }
    }

    func testBrokenFolderSkipped() throws {
        try withLibrary { dir in
            let good = try Rooms.save(room("Office"), image: picture(0.5), desk: nil, reference: picture(0.5))
            let fm = FileManager.default
            let noJSON = dir.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: noJSON, withIntermediateDirectories: true)
            try Data().write(to: noJSON.appendingPathComponent("room.png"))
            let noPNG = try Rooms.save(room("Den"), image: picture(0.5), desk: nil, reference: picture(0.5))
            try fm.removeItem(at: noPNG.image)
            let badJSON = try Rooms.save(room("Loft"), image: picture(0.5), desk: nil, reference: picture(0.5))
            try Data("{".utf8).write(to: badJSON.folder.appendingPathComponent("room.json"))
            XCTAssertEqual(Rooms.all().map(\.id), [good.id])
        }
    }

    func testNeverOverwrites() throws {
        try withLibrary { _ in
            let r = room("Office")
            let first = try Rooms.save(r, image: picture(0.1), desk: nil, reference: picture(0.1))
            XCTAssertThrowsError(try Rooms.save(r, image: picture(0.9), desk: nil, reference: picture(0.9)))
            let kept = try XCTUnwrap(Rooms.image(first.image))
            let pixel = try XCTUnwrap(kept.dataProvider?.data as Data?)
            XCTAssertLessThan(pixel[0], 100, "the first picture is still there")
            XCTAssertEqual(Rooms.all().count, 1)
        }
    }

    // MARK: Drawn in every frame

    private static let roomColor = (0.2, 0.4, 0.8), cameraColor = (0.9, 0.6, 0.3), deskColor = (0.5, 0.3, 0.1)
    /// The camera box in a 3840x2160 frame: 1920x1296 from (960, 367), top left. A 1920x1296 camera fills it exactly.
    private static let place = CGRect(x: 0.25, y: 367.0 / 2160, width: 0.5, height: 1296.0 / 2160)
    private static let frame = CGSize(width: 3840, height: 2160)

    private func flat(_ c: (Double, Double, Double), _ w: Int, _ h: Int) -> CGImage {
        RoomCanvas.picture(CGSize(width: w, height: h)) { g in
            g.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
            g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    /// A desk layer: clear above the row `line` (from the top), the desk color below it.
    private func deskLayer(below line: Int) -> CGImage {
        RoomCanvas.picture(Self.frame) { g in
            g.setFillColor(CGColor(srgbRed: Self.deskColor.0, green: Self.deskColor.1, blue: Self.deskColor.2, alpha: 1))
            g.fill(CGRect(x: 0, y: 0, width: 3840, height: 2160 - line))
        }
    }

    private func look(desk: Bool = false) -> RoomLook {
        RoomLook(id: UUID(), room: flat(Self.roomColor, 3840, 2160), desk: desk ? deskLayer(below: 1600) : nil, place: Self.place, match: nil)
    }

    private var camera: CIImage { CIImage(cgImage: flat(Self.cameraColor, 1920, 1296)) }

    /// sRGB bytes of `image` at (x, y) from the top left of the frame.
    private func pixel(_ image: CIImage, _ x: Int, _ y: Int, height: Int = 2160) -> [Int] {
        let context = CIContext(options: [.cacheIntermediates: false])
        var p = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: height - 1 - y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return p.map(Int.init)
    }

    /// sRGB bytes of a rect of `image`, from the top left of a frame `height` tall.
    private func block(_ image: CIImage, _ r: CGRect, height: Int) -> [UInt8] {
        let context = CIContext(options: [.cacheIntermediates: false])
        var p = [UInt8](repeating: 0, count: Int(r.width * r.height) * 4)
        context.render(image, toBitmap: &p, rowBytes: Int(r.width) * 4, bounds: CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return p
    }

    private func near(_ a: [Int], _ b: [Int], _ why: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(zip(a, b).map { abs($0 - $1) }.max() ?? 255, 1, "\(why): \(a) vs \(b)", file: file, line: line)
    }

    private func bytes(_ c: (Double, Double, Double)) -> [Int] { [Int((c.0 * 255).rounded()), Int((c.1 * 255).rounded()), Int((c.2 * 255).rounded()), 255] }

    func testCameraPixelsUntouchedInsideFeather() {
        let out = SceneCompositor.drawRoom(look(), size: Self.frame, camera: camera, cube: nil)
        near(pixel(out, 960 + 100, 367 + 100), bytes(Self.cameraColor), "100 px inside the top left")
        near(pixel(out, 960 + 1920 - 101, 367 + 100), bytes(Self.cameraColor), "100 px inside the top right")
        near(pixel(out, 1920, 1000), bytes(Self.cameraColor), "the middle")
    }

    func testRoomOutside() {
        let out = SceneCompositor.drawRoom(look(desk: true), size: Self.frame, camera: camera, cube: nil)
        near(pixel(out, 100, 100), bytes(Self.roomColor), "outside the box")
        near(pixel(out, 960 - 30, 1000), bytes(Self.roomColor), "left of the box")
        near(pixel(out, 1920, 1500), bytes(Self.cameraColor), "above the desk line, inside the box")
    }

    /// A desk layer never sits over the camera's picture: every pixel of the box, a feather in from its sides and top, is the camera's, down to its last row.
    func testDeskNeverCoversCamera() {
        let red = RoomCanvas.picture(Self.frame) { g in
            g.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            g.fill(CGRect(origin: .zero, size: Self.frame))
        }
        let l = RoomLook(id: UUID(), room: flat(Self.roomColor, 3840, 2160), desk: red, place: Self.place, match: nil)
        let blue = CIImage(cgImage: flat((0, 0, 1), 1920, 1296))
        let out = SceneCompositor.drawRoom(l, size: Self.frame, camera: blue, cube: nil)
        let f = Int(SceneCompositor.feather(Self.frame).rounded(.up)) + 1
        for y in stride(from: 367 + f, through: 367 + 1296 - 1, by: 37) + [367 + 1296 - 1] {
            for x in stride(from: 960 + f, through: 960 + 1920 - f, by: 97) {
                near(pixel(out, x, y), [0, 0, 255, 255], "camera at \(x),\(y)")
            }
        }
        // Below the box the desk layer equals the room in a real room; here it is the red stand-in, drawn nowhere over the camera.
        near(pixel(out, 1920, 367 + 1296 - 1), [0, 0, 255, 255], "the last row")
    }

    func testFeatherBlendsEdge() {
        let out = SceneCompositor.drawRoom(look(), size: Self.frame, camera: camera, cube: nil)
        // 24 px of feather at 2160 tall: halfway in, it is part room, part camera.
        for (x, y) in [(960 + 12, 1000), (960 + 1920 - 13, 1000), (1920, 367 + 12)] {
            let p = pixel(out, x, y), room = bytes(Self.roomColor), cam = bytes(Self.cameraColor)
            for c in 0..<3 {
                XCTAssertGreaterThan(p[c], min(room[c], cam[c]) + 10, "\(x),\(y) channel \(c): \(p)")
                XCTAssertLessThan(p[c], max(room[c], cam[c]) - 10, "\(x),\(y) channel \(c): \(p)")
            }
        }
    }

    /// The bottom edge is a hard line, with or without a desk layer: the camera's own color down to its last row, away from the side fades, and the room's right under it.
    func testBottomEdgeIsHard() {
        for desk in [false, true] {
            let o = SceneCompositor.drawRoom(look(desk: desk), size: Self.frame, camera: camera, cube: nil)
            for x in [960 + 100, 1920, 960 + 1920 - 101] {
                near(pixel(o, x, 367 + 1296 - 1), bytes(Self.cameraColor), "desk \(desk): the camera's last row at \(x)")
                near(pixel(o, x, 367 + 1296), bytes(Self.roomColor), "desk \(desk): the row under it at \(x)")
            }
        }
    }

    func testGradedRoomMatchesGradedCamera() throws {
        var g = Grade()
        g.exposure = 0.5
        let cube = try XCTUnwrap(GradeTools.cube(g))
        let l = look(desk: true)
        // The camera comes graded, as the compositor grades it before its blurs; the room and desk take the same cube here.
        let cam = GradeTools.apply(cube: cube, to: camera)
        let out = SceneCompositor.drawRoom(l, size: Self.frame, camera: cam, cube: cube)
        let room = GradeTools.apply(cube: cube, to: CIImage(cgImage: flat(Self.roomColor, 3840, 2160)))
        near(pixel(out, 100, 100), pixel(room, 100, 100), "the room, graded")
        XCTAssertNotEqual(pixel(out, 100, 100), bytes(Self.roomColor), "the grade changed it")
        near(pixel(out, 1920, 1000), pixel(cam, 960, 633, height: 1296), "the camera, graded")
        near(pixel(out, 1920, 1630), pixel(cam, 960, 1630 - 367, height: 1296), "the camera right down to its bottom, graded; no desk over it")
    }

    /// Black and white stripes 8 px wide, at the camera box's size.
    private var stripes: CIImage {
        CIImage(cgImage: RoomCanvas.picture(CGSize(width: 1920, height: 1296)) { g in
            g.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            g.fill(CGRect(x: 0, y: 0, width: 1920, height: 1296))
            g.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            for x in stride(from: 0, to: 1920, by: 16) { g.fill(CGRect(x: x, y: 0, width: 8, height: 1296)) }
        })
    }

    /// Graded the way playing grades it.
    private func roomOf(_ l: RoomLook, _ cube: Data?) -> SceneCompositor.GradedRoom { SceneCompositor.gradedRoom(l, cube: cube) }

    /// Red rises and falls 2 levels a pixel across, green the same down: smooth, so a sample a pixel off changes little.
    private var waves: CIImage {
        let w = 1920, h = 1296
        var p = [UInt8](repeating: 255, count: w * h * 4)
        func tri(_ v: Int) -> UInt8 { let m = v % 256; return UInt8(m < 128 ? m * 2 : (255 - m) * 2) }
        for y in 0..<h { for x in 0..<w { let i = (y * w + x) * 4; p[i] = tri(x); p[i + 1] = tri(y); p[i + 2] = 128 } }
        let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(p) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return CIImage(cgImage: image)
    }

    /// A blur covers the camera the same with or without a room: the camera is graded first and then blurred in both.
    /// Gaussian on hard stripes, where grading before or after the blur differs by far more than 2 levels. Pixellate on smooth waves, since it takes one sample a cell.
    func testBlurLooksTheSameWithRoom() throws {
        var g = Grade()
        g.exposure = 0.5
        let cube = try XCTUnwrap(GradeTools.cube(g))
        for (pixels, picture) in [(false, stripes), (true, waves)] {
            var blur = Blur(.box, box: .init(x: 0.3, y: 0.3, width: 0.3, height: 0.3), from: 0, to: 10)
            blur.pixels = pixels
            // Without a room the frame is the camera's own size, so the blur covers the same pixels of it.
            let plain = SceneCompositor.frame(SceneLayout(), size: CGSize(width: 1920, height: 1296), camera: picture, screen: nil, cube: cube, blurs: [blur], at: 1, room: nil)
            let inRoom = SceneCompositor.frame(SceneLayout(), size: Self.frame, camera: picture, screen: nil, cube: cube, blurs: [blur], at: 1, room: roomOf(look(), cube))
            // Each rendered whole, as playing does: Core Image's pixellate samples depend on the area asked for.
            let a = block(plain, CGRect(x: 0, y: 0, width: 1920, height: 1296), height: 1296), b = block(inRoom, CGRect(origin: .zero, size: Self.frame), height: 2160)
            var worst = 0, seen = Set<UInt8>()
            for y in 420..<740 {
                for x in 620..<1100 {
                    for c in 0..<3 {
                        let u = a[(y * 1920 + x) * 4 + c], v = b[((367 + y) * 3840 + 960 + x) * 4 + c]
                        worst = max(worst, abs(Int(u) - Int(v)))
                        seen.insert(u)
                    }
                }
            }
            XCTAssertLessThanOrEqual(worst, 2, pixels ? "pixellate" : "blur")
            if pixels {
                XCTAssertGreaterThan(seen.count, 2, "the region has detail to compare")
            } else {
                // Grading after the blur would look different, so this tells the two orders apart.
                let after = GradeTools.apply(cube: cube, to: Blur.draw([blur], at: 1, on: picture, size: picture.extent.size))
                let other = block(after, CGRect(x: 0, y: 0, width: 1920, height: 1296), height: 1296)[(600 * 1920 + 860) * 4]
                XCTAssertGreaterThan(abs(Int(other) - Int(a[(600 * 1920 + 860) * 4])), 10, "grade then blur differs from blur then grade")
            }
        }
    }

    /// The camera box is 1920x1296 at (960, 367), at the camera's own size, so a point of the inner picture is that much further in the frame.
    private func inFrame(_ p: CGPoint) -> (Int, Int) { (960 + Int(p.x), 367 + Int(p.y)) }

    func testOverlayScreenOverRoom() throws {
        let scene = SceneLayout(mode: .overlay, box: .init(x: 0.73, y: 0.3, width: 0.3))
        let screenColor = (0.1, 0.8, 0.2)
        let screen = CIImage(cgImage: flat(screenColor, 1600, 900))
        let out = SceneCompositor.frame(scene, size: Self.frame, camera: camera, screen: screen, cube: nil, blurs: [], at: 0, room: roomOf(look(), nil))
        // At the scene's box fractions of the inner picture, the camera's own size.
        let box = try XCTUnwrap(scene.place(in: CGSize(width: 1920, height: 1296), camera: CGSize(width: 1920, height: 1296), screen: screen.extent.size).screen)
        let (cx, cy) = inFrame(CGPoint(x: box.midX, y: box.midY))
        near(pixel(out, cx, cy), bytes(screenColor), "the middle of the screen box")
        let (lx, ly) = inFrame(CGPoint(x: box.minX + 20, y: box.minY + 20))
        near(pixel(out, lx, ly), bytes(screenColor), "inside its top left corner")
        let (ox, oy) = inFrame(CGPoint(x: box.minX - 20, y: box.midY))
        near(pixel(out, ox, oy), bytes(Self.cameraColor), "just left of it is the camera")
        XCTAssertGreaterThan(960 + box.minX, 960, "inside the camera box")
        XCTAssertLessThan(960 + box.maxX, 960 + 1920, "inside the camera box")
        near(pixel(out, 100, 100), bytes(Self.roomColor), "the room around")
    }

    func testBlurOverScreenStaysWithRoom() throws {
        let scene = SceneLayout(mode: .overlay, box: .init(x: 0.73, y: 0.3, width: 0.3))
        let screen = CIImage(cgImage: RoomCanvas.picture(CGSize(width: 1600, height: 900)) { g in
            g.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            g.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
            g.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            for x in stride(from: 0, to: 1600, by: 256) { g.fill(CGRect(x: x, y: 0, width: 128, height: 900)) }
        })
        let inner = CGSize(width: 1920, height: 1296)
        let box = try XCTUnwrap(scene.place(in: inner, camera: inner, screen: screen.extent.size).screen)
        // Over the whole screen box, and a little more, as fractions of the picture without a room.
        var blur = Blur(.box, box: .init(x: (box.minX - 40) / inner.width, y: (box.minY - 40) / inner.height, width: (box.width + 80) / inner.width, height: (box.height + 80) / inner.height), from: 0, to: 10)
        blur.strength = 1
        let plain = SceneCompositor.frame(scene, size: inner, camera: camera, screen: screen, cube: nil, blurs: [blur], at: 1, room: nil)
        let out = SceneCompositor.frame(scene, size: Self.frame, camera: camera, screen: screen, cube: nil, blurs: [blur], at: 1, room: roomOf(look(), nil))
        let a = block(plain, CGRect(origin: .zero, size: inner), height: 1296), b = block(out, CGRect(origin: .zero, size: Self.frame), height: 2160)
        for fx in [0.25, 0.5, 0.75] {
            for fy in [0.3, 0.5, 0.7] {
                let x = Int(box.minX + box.width * fx), y = Int(box.minY + box.height * fy), (X, Y) = inFrame(CGPoint(x: x, y: y))
                let p = (0..<3).map { Int(a[(y * 1920 + x) * 4 + $0]) }, q = (0..<3).map { Int(b[(Y * 3840 + X) * 4 + $0]) }
                XCTAssertTrue(q.allSatisfy { $0 > 40 && $0 < 220 }, "the blur's fill, not the stripes, at \(x),\(y): \(q)")
                XCTAssertLessThanOrEqual(zip(p, q).map { abs($0 - $1) }.max()!, 2, "as without a room at \(x),\(y): \(p) vs \(q)")
            }
        }
    }

    func testNoCameraShowsRoom() throws {
        var g = Grade()
        g.exposure = 0.5
        let cube = try XCTUnwrap(GradeTools.cube(g))
        let l = look(desk: true)
        let out = SceneCompositor.frame(SceneLayout(), size: Self.frame, camera: nil, screen: nil, cube: cube, blurs: [], at: 0, room: roomOf(l, cube))
        let room = GradeTools.apply(cube: cube, to: CIImage(cgImage: flat(Self.roomColor, 3840, 2160)))
        let desk = GradeTools.apply(cube: cube, to: CIImage(cgImage: deskLayer(below: 1600)))
        near(pixel(out, 1920, 1000), pixel(room, 1920, 1000), "the room where the camera would be")
        near(pixel(out, 100, 100), pixel(room, 100, 100), "the room around")
        near(pixel(out, 1920, 1800), pixel(desk, 1920, 1800), "the desk")
    }

    func testBackgroundIgnoresRoom() {
        let scene = SceneLayout(mode: .background)
        let screen = CIImage(cgImage: flat((0.1, 0.8, 0.2), 1600, 900))
        let out = SceneCompositor.frame(scene, size: Self.frame, camera: camera, screen: screen, cube: nil, blurs: [], at: 0, room: roomOf(look(desk: true), nil))
        let plain = SceneCompositor.draw(scene, size: Self.frame, camera: camera, screen: screen)
        let context = CIContext(options: [.cacheIntermediates: false])
        func all(_ image: CIImage) -> [UInt8] {
            var p = [UInt8](repeating: 0, count: 3840 * 2160 * 4)
            context.render(image, toBitmap: &p, rowBytes: 3840 * 4, bounds: CGRect(origin: .zero, size: Self.frame), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return p
        }
        XCTAssertTrue(all(out) == all(plain), "Background with a room draws as without one")
        XCTAssertNotEqual(pixel(out, 100, 100), bytes(Self.roomColor), "no room in it")
    }


    func testFrameSizeWithRoom() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("REC_1.mov")
        try await movie(url, 640, 480)
        var media = try await EditMedia.open(movie: url, wav: nil)
        var t = Timeline()
        let old = media.frameSize(t)
        XCTAssertEqual(old, CGSize(width: 640, height: 480))
        let l = look()
        media.room = l
        XCTAssertEqual(media.frameSize(t), old, "no room on the take")
        t.room = .init(id: UUID(), name: "Other", at: 0)
        XCTAssertEqual(media.frameSize(t), old, "the take names another room")
        t.room = .init(id: l.id, name: "Office", at: 0)
        XCTAssertEqual(media.frameSize(t), CGSize(width: 3840, height: 2160))

        // Played: a composition is made even with nothing else to draw, and its frames show the room around the camera.
        let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: false)
        let video = try XCTUnwrap(built.video)
        XCTAssertEqual(video.renderSize, CGSize(width: 3840, height: 2160))
        XCTAssertTrue(video.instructions.allSatisfy { ($0 as? SceneInstruction)?.passthroughTrackID == kCMPersistentTrackID_Invalid }, "nothing passes through")
        let maker = AVAssetImageGenerator(asset: built.asset)
        maker.videoComposition = video
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = .zero
        let frame = try await maker.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
        XCTAssertEqual(frame.width, 3840)
        let rgba = RoomCanvas.rgba(frame)
        func at(_ x: Int, _ y: Int) -> [Int] { (0..<4).map { Int(rgba[(y * 3840 + x) * 4 + $0]) } }
        let room = bytes(Self.roomColor)
        XCTAssertLessThanOrEqual(zip(at(100, 100), room).map { abs($0 - $1) }.max()!, 6, "the room outside: \(at(100, 100))")
        XCTAssertGreaterThan(at(1920, 1000)[1], 200, "the camera in its box is green: \(at(1920, 1000))")

        // Graded: the room takes the take's grade, frame after frame (the second from the compositor's kept copy).
        var g = Grade()
        g.exposure = 0.5
        t.grade = g
        let graded = try media.build(t, pieces: media.pieces(t), picture: true, voice: false)
        let gen = AVAssetImageGenerator(asset: graded.asset)
        gen.videoComposition = graded.video
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let want = pixel(GradeTools.apply(cube: try XCTUnwrap(GradeTools.cube(g)), to: CIImage(cgImage: flat(Self.roomColor, 3840, 2160))), 100, 100)
        for time in [0.5, 1.5] {
            let image = RoomCanvas.rgba(try await gen.image(at: CMTime(seconds: time, preferredTimescale: 600)).image)
            let got = (0..<4).map { Int(image[(100 * 3840 + 100) * 4 + $0]) }
            XCTAssertLessThanOrEqual(zip(got, want).map { abs($0 - $1) }.max()!, 6, "graded room at \(time): \(got) vs \(want)")
            XCTAssertGreaterThan(got[2], room[2] + 10, "brighter than the plain room at \(time): \(got)")
        }
    }

    /// Plain green, two seconds, or `bgr`.
    private func movie(_ url: URL, _ width: Int, _ height: Int, bgr: (UInt8, UInt8, UInt8) = (0, 230, 0)) async throws {
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adapt = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        w.add(v)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        for i in 0..<60 {
            while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var out: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adapt.pixelBufferPool!, &out)
            CVPixelBufferLockBaseAddress(out!, [])
            let base = CVPixelBufferGetBaseAddress(out!)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(out!)
            for y in 0..<height { for x in 0..<width { let p = y * row + x * 4; base[p] = bgr.0; base[p + 1] = bgr.1; base[p + 2] = bgr.2; base[p + 3] = 255 } }
            CVPixelBufferUnlockBaseAddress(out!, [])
            XCTAssertTrue(adapt.append(out!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        v.markAsFinished()
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed, "\(String(describing: w.error))")
    }

    /// A temporary rooms folder and Trash, put back afterwards.
    private func withRooms(_ body: () async throws -> Void) async throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("rooms-\(UUID().uuidString)")
        let before = (Rooms.folder, Rooms.trashItem)
        Rooms.folder = dir
        Rooms.trashItem = { try fm.moveItem(at: $0, to: dir.appendingPathComponent("trash-" + $0.lastPathComponent)) }
        defer {
            Rooms.folder = before.0
            Rooms.trashItem = before.1
            try? fm.removeItem(at: dir)
        }
        try await body()
    }

    /// room.png holds the frame of the session it was made in. Where the take's camera doesn't cover the box, the room shows, never that frame.
    func testRoomLookShowsNoFrameFromItsOwnSession() async throws {
        try await withRooms {
            // Made with a 4:3 camera: its box holds that session's frame, here plain red.
            let place = RoomCanvas.place(camera: CGSize(width: 1440, height: 1080), size: .medium)
            let old = (0.95, 0.05, 0.05)
            let image = RoomCanvas.picture(Self.frame) { g in
                g.setFillColor(CGColor(srgbRed: Self.roomColor.0, green: Self.roomColor.1, blue: Self.roomColor.2, alpha: 1))
                g.fill(CGRect(origin: .zero, size: Self.frame))
                g.setFillColor(CGColor(srgbRed: old.0, green: old.1, blue: old.2, alpha: 1))
                g.fill(RoomCanvas.flipped(place, height: 2160))
            }
            let room = Room(name: "Square", frame: .init(x: place.minX / 3840, y: place.minY / 2160, width: place.width / 3840, height: place.height / 2160),
                            camera: .init(width: 1440, height: 1080), size: .medium, words: "", model: "nano-banana-2-1")
            let saved = try Rooms.save(room, image: image, desk: nil, reference: flat(old, 144, 108))
            // A 16:9 take in that box: it fills the width, with a strip above and below.
            // Lit as the reference, so the light match moves nothing here.
            let look = try XCTUnwrap(RoomLook.make(saved, take: flat(old, 192, 108)))
            XCTAssertNotNil(look.empty, "a room for a frame with no camera picture")

            let wide = CIImage(cgImage: flat(Self.cameraColor, 1920, 1080))
            let out = SceneCompositor.drawRoom(look, size: Self.frame, camera: wide, cube: nil)
            let target = SceneCompositor.roomTarget(camera: CGSize(width: 1920, height: 1080), place: look.place, size: Self.frame)
            let above = (Int(place.minY.rounded(.up)), Int(2160 - target.maxY)), below = (Int(2160 - target.minY), Int(place.maxY.rounded(.down)))
            XCTAssertGreaterThan(above.1 - above.0, 50, "a strip above")
            XCTAssertGreaterThan(below.1 - below.0, 50, "a strip below")
            let rows = [above.0, (above.0 + above.1) / 2, above.1 - 1, below.0, (below.0 + below.1) / 2, below.1 - 1]
            let strip = block(out, CGRect(x: 0, y: 0, width: 3840, height: 2160), height: 2160)
            var worst = 0
            for y in rows { for x in stride(from: Int(place.minX), to: Int(place.maxX), by: 7) { worst = max(worst, Int(strip[(y * 3840 + x) * 4])) } }
            XCTAssertLessThan(worst, 90, "no red from the old frame in the strips (the room's red is 51)")
            near(pixel(out, 100, 100), bytes(Self.roomColor), "outside the box, the room as it is")

            // Under the camera, the old frame stays, so the camera's faded edges blend into it.
            XCTAssertGreaterThan(pixel(SceneCompositor.room(look.image, desk: nil, place: look.place, size: Self.frame, camera: nil), Int(place.midX), Int(place.midY))[0], 200)

            // No camera picture at all: the whole box is filled.
            let alone = SceneCompositor.frame(SceneLayout(), size: Self.frame, camera: nil, screen: nil, cube: nil, blurs: [], at: 0, room: SceneCompositor.gradedRoom(look, cube: nil))
            XCTAssertLessThan(pixel(alone, Int(place.midX), Int(place.midY))[0], 90, "the middle of the box")
            for y in [Int(place.minY) + 3, Int(place.maxY) - 3] { XCTAssertLessThan(pixel(alone, Int(place.midX), y)[0], 90, "the box's edge at \(y)") }

            // No take frame to know the shape by: the whole box is filled.
            let unknown = try XCTUnwrap(RoomLook.make(saved, take: nil))
            XCTAssertNil(unknown.empty)
            XCTAssertLessThan(pixel(SceneCompositor.room(unknown.image, desk: nil, place: unknown.place, size: Self.frame, camera: nil), Int(place.midX), Int(place.midY))[0], 90)
        }
    }

    /// A take of the shape the room was made with covers the whole box: the room is left exactly as made, so the camera's faded edges blend into the frame it was made around.
    func testRoomOfTheSameShapeKeepsItsFrame() async throws {
        try await withRooms {
            let place = RoomCanvas.place(camera: CGSize(width: 1920, height: 1080), size: .medium)
            // A frame with detail, so a fill would show.
            let image = RoomCanvas.picture(Self.frame) { g in
                g.setFillColor(CGColor(srgbRed: Self.roomColor.0, green: Self.roomColor.1, blue: Self.roomColor.2, alpha: 1))
                g.fill(CGRect(origin: .zero, size: Self.frame))
                let box = RoomCanvas.flipped(place, height: 2160)
                for i in 0..<12 {
                    g.setFillColor(CGColor(srgbRed: Double(i) / 12, green: 0.9 - Double(i) / 20, blue: 0.3, alpha: 1))
                    g.fill(CGRect(x: box.minX + CGFloat(i) * box.width / 12, y: box.minY, width: box.width / 12, height: box.height))
                }
            }
            let rect = CGRect(x: place.minX / 3840, y: place.minY / 2160, width: place.width / 3840, height: place.height / 2160)
            let room = Room(name: "Same", frame: .init(x: place.minX / 3840, y: place.minY / 2160, width: place.width / 3840, height: place.height / 2160),
                            camera: .init(width: 1920, height: 1080), size: .medium, words: "", model: "nano-banana-2-1")
            let reference = flat((0.5, 0.5, 0.5), 192, 108), take = flat((0.55, 0.5, 0.45), 192, 108)
            let saved = try Rooms.save(room, image: image, desk: nil, reference: reference)
            let made = try XCTUnwrap(Rooms.image(saved.image))
            XCTAssertTrue(RoomCanvas.emptied(room: made, place: place, keep: RoomCanvas.flipped(SceneCompositor.roomTarget(camera: CGSize(width: 1920, height: 1080), place: rect, size: Self.frame), height: 2160)) === made, "nothing filled")

            let look = try XCTUnwrap(RoomLook.make(saved, take: take))
            let match = RoomCanvas.matchCube(reference: reference, take: take)
            let expected = RoomLook(id: saved.id, room: made, desk: nil, place: rect, match: match)
            let a = block(look.image, CGRect(origin: .zero, size: Self.frame), height: 2160), b = block(expected.image, CGRect(origin: .zero, size: Self.frame), height: 2160)
            var worst = 0
            for y in stride(from: Int(place.minY), to: Int(place.maxY), by: 5) { for x in stride(from: Int(place.minX), to: Int(place.maxX), by: 5) {
                let i = (y * 3840 + x) * 4
                for k in 0..<3 { worst = max(worst, abs(Int(a[i + k]) - Int(b[i + k]))) }
            } }
            XCTAssertLessThanOrEqual(worst, 1, "inside the box, the frame the room was made around")
        }
    }

    /// Where camera 2 plays, the picture is as without a room: the whole frame, its own grade, no room and no desk. Camera 1 is in the room.
    func testCameraTwoPlaysWithoutTheRoom() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let one = dir.appendingPathComponent("REC_1.mov"), two = dir.appendingPathComponent("REC_2.mov")
        try await movie(one, 640, 480)
        try await movie(two, 640, 480, bgr: (40, 40, 120))
        var media = try await EditMedia.open(movie: one, wav: nil)
        media.fills["REC_2.mov"] = try await EditMedia.open(movie: two, wav: nil)
        let l = look(desk: true)
        media.room = l
        var t = Timeline()
        t.room = .init(id: l.id, name: "Office", at: 0)
        t.angles = ["REC_1.mov": [.init(file: "REC_2.mov", offset: 0)]]
        t.angleRanges = ["REC_1.mov": [.init(start: 1, end: 2)]]
        var g1 = Grade(), g2 = Grade()
        g1.exposure = -0.6
        g2.exposure = 0.5
        t.grade = g1
        t.grade2 = g2
        XCTAssertEqual(media.frameSize(t), CGSize(width: 3840, height: 2160), "the frame stays 3840x2160 while a room is on")

        let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: false)
        let gen = AVAssetImageGenerator(asset: built.asset)
        gen.videoComposition = built.video
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        func frame(_ s: Double) async throws -> [UInt8] { RoomCanvas.rgba(try await gen.image(at: CMTime(seconds: s, preferredTimescale: 600)).image) }
        func at(_ px: [UInt8], _ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(px[(y * 3840 + x) * 4 + $0]) } }

        let first = try await frame(0.5)
        let room = pixel(GradeTools.apply(cube: try XCTUnwrap(GradeTools.cube(g1)), to: CIImage(cgImage: flat(Self.roomColor, 3840, 2160))), 100, 100)
        XCTAssertLessThanOrEqual(zip(at(first, 100, 100), room).map { abs($0 - $1) }.max()!, 6, "camera 1: the room, with camera 1's grade")

        let second = try await frame(1.5)
        let want = pixel(GradeTools.apply(cube: try XCTUnwrap(GradeTools.cube(g2)), to: CIImage(cgImage: flat((120.0 / 255, 40.0 / 255, 40.0 / 255), 64, 64))), 32, 32, height: 64)
        let middle = at(second, 1920, 1080)
        // H.264 moves a plain color a few levels.
        XCTAssertLessThanOrEqual(zip(middle, want).map { abs($0 - $1) }.max()!, 12, "camera 2, with grade2: \(middle) vs \(want)")
        XCTAssertGreaterThan(middle[0], 130, "brighter than as filmed (120), not darker as camera 1's grade would make it")
        // Camera 2 fills the frame as it would without a room: the same color everywhere, no blue room, no brown desk.
        for (x, y) in [(100, 100), (3740, 100), (100, 2060), (3740, 2060), (1920, 1900), (1920, 150), (700, 1080)] {
            let p = at(second, x, y)
            XCTAssertLessThanOrEqual(zip(p, middle).map { abs($0 - $1) }.max()!, 6, "camera 2, not the room or desk, at \(x),\(y): \(p)")
        }
    }

    /// Holding backslash builds the take without color, the room included: the room as it is.
    func testPeekLeavesRoomUngraded() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("REC_1.mov")
        try await movie(url, 640, 480)
        var media = try await EditMedia.open(movie: url, wav: nil)
        let l = look(desk: true)
        media.room = l
        var t = Timeline()
        t.room = .init(id: l.id, name: "Office", at: 0)
        var g = Grade()
        g.exposure = 0.5
        t.grade = g
        // As the editor builds it while peeking.
        let peek = t.withoutColor
        XCTAssertNil(peek.grade)
        XCTAssertEqual(peek.room, t.room, "the room stays on")
        let built = try media.build(peek, pieces: media.pieces(peek), picture: true, voice: false)
        let gen = AVAssetImageGenerator(asset: built.asset)
        gen.videoComposition = built.video
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let px = RoomCanvas.rgba(try await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image)
        func at(_ x: Int, _ y: Int) -> [Int] { (0..<4).map { Int(px[(y * 3840 + x) * 4 + $0]) } }
        XCTAssertLessThanOrEqual(zip(at(100, 100), bytes(Self.roomColor)).map { abs($0 - $1) }.max()!, 6, "the room as it is: \(at(100, 100))")
        XCTAssertLessThanOrEqual(zip(at(100, 2000), bytes(Self.roomColor)).map { abs($0 - $1) }.max()!, 6, "the room as it is, no desk over a camera: \(at(100, 2000))")
    }

    /// The raw package carries the recordings, so its edit files have the camera's frame, not the room's 3840 by 2160.
    func testRawPackageWithRoomHasTheCameraSize() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("REC_1.mov")
        try await movie(url, 640, 480)
        var media = try await EditMedia.open(movie: url, wav: nil)
        let l = look(desk: false)
        media.room = l
        var t = Timeline()
        t.room = .init(id: l.id, name: "Office", at: 0)
        XCTAssertEqual(media.frameSize(t), CGSize(width: 3840, height: 2160), "the edited picture is the room's")
        let raw = media.raw(t, name: "REC_1", title: "REC_1", words: nil)
        XCTAssertEqual(raw.size, CGSize(width: 640, height: 480))
        XCTAssertEqual(raw.videos.first.map { CGSize(width: $0.width, height: $0.height) }, raw.size, "the size of the camera's file")
        XCTAssertTrue(raw.fcpxml().contains(#"width="640" height="480""#))
        XCTAssertTrue(raw.premiere(in: dir).contains("<width>640</width><height>480</height>"))
        let folder = try raw.write(in: dir.appendingPathComponent("out"))
        let cuts = try JSONDecoder().decode(RawPackage.CutList.self, from: Data(contentsOf: folder.appendingPathComponent("cuts.json")))
        XCTAssertEqual(cuts.width, 640)
        XCTAssertEqual(cuts.height, 480)
    }
}
