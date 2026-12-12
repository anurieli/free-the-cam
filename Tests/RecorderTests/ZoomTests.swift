import AVFoundation
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render

/// Zoom looks at part of the camera's picture. The recording is never cropped: only the finished picture is.
final class ZoomTests: XCTestCase {
    private let cam = CGSize(width: 1280, height: 720)

    func testPlacement() {
        let none = SceneLayout().place(in: cam, camera: cam, screen: nil).camera
        XCTAssertEqual(none, CGRect(origin: .zero, size: cam))
        let twice = SceneLayout(zoom: 2).place(in: cam, camera: cam, screen: nil).camera
        XCTAssertEqual(twice, CGRect(x: -640, y: -360, width: 2560, height: 1440), "The middle stays in the middle")
        // Looking at the right and the bottom: that edge of the picture is at the edge of the frame.
        let right = SceneLayout(zoom: 2, panX: 1, panY: 1).place(in: cam, camera: cam, screen: nil).camera
        XCTAssertEqual(right.maxX, cam.width)
        XCTAssertEqual(right.maxY, cam.height)
        let left = SceneLayout(zoom: 2, panX: -1, panY: -1).place(in: cam, camera: cam, screen: nil).camera
        XCTAssertEqual(left.minX, 0)
        XCTAssertEqual(left.minY, 0)
    }

    func testTheLimits() {
        let most = SceneLayout(zoom: 100, panX: 9, panY: -9).place(in: cam, camera: cam, screen: nil).camera
        XCTAssertEqual(most.width, cam.width * SceneLayout.mostZoom)
        XCTAssertEqual(most.maxX, cam.width, "Pan stops at the edge of the picture")
        XCTAssertEqual(most.minY, 0)
        // Under 1 is not a zoom, and never shows black.
        XCTAssertEqual(SceneLayout(zoom: 0.5).place(in: cam, camera: cam, screen: nil).camera, CGRect(origin: .zero, size: cam))
        XCTAssertFalse(SceneLayout(zoom: 1).isZoomed)
        XCTAssertTrue(SceneLayout(zoom: 1.5).isZoomed)
    }

    func testZoomFillsAnyFrame() {
        for frame in [CGSize(width: 1080, height: 1920), CGSize(width: 1280, height: 720)] {
            for z in [1.0, 1.5, 4] {
                for pan in [-1.0, 0, 1] {
                    let r = SceneLayout(zoom: z, panX: pan, panY: pan).place(in: frame, camera: cam, screen: nil).camera
                    XCTAssertLessThanOrEqual(r.minX, 0.001, "\(frame) \(z) \(pan)")
                    XCTAssertLessThanOrEqual(r.minY, 0.001)
                    XCTAssertGreaterThanOrEqual(r.maxX, frame.width - 0.001)
                    XCTAssertGreaterThanOrEqual(r.maxY, frame.height - 0.001)
                }
            }
        }
    }

    func testSavedAndOldFilesStillOpen() throws {
        XCTAssertTrue(SceneFile(changes: [.init(at: 0, scene: SceneLayout())]).isPlain)
        XCTAssertFalse(SceneFile(changes: [.init(at: 0, scene: SceneLayout(zoom: 2))]).isPlain, "A zoomed take saves its layout")
        let file = SceneFile(changes: [.init(at: 0, scene: SceneLayout(zoom: 2, panX: 0.5, panY: -0.25))])
        let back = try JSONDecoder().decode(SceneFile.self, from: JSONEncoder().encode(file))
        XCTAssertEqual(back, file)
        // A layout from before zoom existed.
        let old = #"{"mode":"camera","box":{"x":0.5,"y":0.5,"width":0.4}}"#.data(using: .utf8)!
        let layout = try JSONDecoder().decode(SceneLayout.self, from: old)
        XCTAssertFalse(layout.isZoomed)
        XCTAssertNil(layout.zoom)
    }

    /// Left red, middle green, right blue.
    private func stripes() -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(cam.width), Int(cam.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        let third = cam.width / 3
        var image = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: third, height: cam.height))
        image = CIImage(color: .green).cropped(to: CGRect(x: third, y: 0, width: third, height: cam.height)).composited(over: image)
        image = CIImage(color: .blue).cropped(to: CGRect(x: 2 * third, y: 0, width: third, height: cam.height)).composited(over: image)
        CIContext().render(image, to: out!)
        return out!
    }

    func testDrawingLooksAtThePart() throws {
        let camera = CIImage(cvPixelBuffer: stripes())
        func color(_ scene: SceneLayout, _ x: Double) throws -> String {
            let out = SceneCompositor.draw(scene, size: cam, camera: camera, screen: nil)
            var p = [UInt8](repeating: 0, count: 4)
            let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
            ctx.render(out, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: cam.width * x, y: cam.height / 2, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return p[0] > 200 && p[1] < 60 ? "red" : p[1] > 200 && p[0] < 60 && p[2] < 60 ? "green" : p[2] > 200 && p[0] < 60 ? "blue" : "\(p)"
        }
        for x in [0.02, 0.5, 0.98] { _ = try color(SceneLayout(), x) }
        XCTAssertEqual(try color(SceneLayout(), 0.02), "red")
        XCTAssertEqual(try color(SceneLayout(), 0.98), "blue")
        // 3x on the middle is only the middle third.
        for x in [0.02, 0.5, 0.98] { XCTAssertEqual(try color(SceneLayout(zoom: 3), x), "green", "\(x)") }
        for x in [0.02, 0.5, 0.98] { XCTAssertEqual(try color(SceneLayout(zoom: 3, panX: 1), x), "blue", "\(x)") }
        for x in [0.02, 0.5, 0.98] { XCTAssertEqual(try color(SceneLayout(zoom: 3, panX: -1), x), "red", "\(x)") }
    }

    /// The whole way: a zoomed take is exported zoomed, and the recording's own file is as it was.
    func testExportIsZoomedAndTheRecordingIsNot() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let movie = dir.appendingPathComponent("REC_1.mov")
        let writer = ScreenWriter(url: movie)
        for i in 0..<90 {
            writer.append(stripes(), at: CMTime(seconds: Double(i) / 30, preferredTimescale: 600))
            try await Task.sleep(for: .milliseconds(5))
        }
        let problem: String? = await withCheckedContinuation { c in writer.finish(at: 3) { c.resume(returning: $0) } }
        XCTAssertNil(problem)
        let before = try Data(contentsOf: movie)
        try SceneFile(changes: [.init(at: 0, scene: SceneLayout(zoom: 3)), .init(at: 2, scene: SceneLayout(zoom: 3, panX: 1))]).save(for: movie)

        let media = try await EditMedia.open(movie: movie, wav: nil)
        let session = try ExportKind.mp4.session(media, Timeline())
        await session.export()
        XCTAssertEqual(session.status, .completed, String(describing: session.error))
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: session.outputURL!))
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        func color(_ at: Double, _ x: Double) async throws -> String {
            let image = try await gen.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
            XCTAssertEqual(CGSize(width: image.width, height: image.height), cam, "The finished picture keeps the camera's size")
            var p = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: -Double(image.width) * x, y: -Double(image.height) / 2, width: Double(image.width), height: Double(image.height)))
            return p[0] > 120 && p[1] < 90 ? "red" : p[1] > 120 && p[0] < 90 && p[2] < 90 ? "green" : p[2] > 120 && p[0] < 90 ? "blue" : "\(p)"
        }
        for x in [0.03, 0.5, 0.97] { let c = try await color(1, x); XCTAssertEqual(c, "green", "zoomed on the middle, \(x)") }
        for x in [0.03, 0.5, 0.97] { let c = try await color(2.5, x); XCTAssertEqual(c, "blue", "then looking right, \(x)") }
        // The recording itself is whole: its video is still the full 1280 x 720.
        let track = try await AVURLAsset(url: movie).loadTracks(withMediaType: .video).first
        let size = try await track?.load(.naturalSize)
        XCTAssertEqual(size, cam)
        XCTAssertEqual(try Data(contentsOf: movie), before, "Exporting never changes the recording")
    }
}

final class ZoomSnapTests: XCTestCase {
    func testSliderSticksToTheSteps() {
        XCTAssertEqual(CameraPanel.snapped(1.04), 1)
        XCTAssertEqual(CameraPanel.snapped(1.98), 2)
        XCTAssertEqual(CameraPanel.snapped(2.5), 2.5)
        XCTAssertEqual(CameraPanel.centered(0.03), 0)
        XCTAssertEqual(CameraPanel.centered(-0.5), -0.5)
    }
}
