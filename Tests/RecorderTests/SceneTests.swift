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

final class SceneTests: XCTestCase {
    private func buffer(_ w: Int, _ h: Int, _ color: CIColor) -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: w, height: h)), to: out!)
        return out!
    }

    private func write(_ url: URL, _ image: CVPixelBuffer, times: [Double], end: Double) async throws {
        let w = ScreenWriter(url: url)
        for t in times {
            w.append(image, at: CMTime(seconds: t, preferredTimescale: 600))
            try await Task.sleep(for: .milliseconds(5))
        }
        let problem: String? = await withCheckedContinuation { c in w.finish(at: end) { c.resume(returning: $0) } }
        XCTAssertNil(problem)
    }

    func testPlacement() {
        let cam = CGSize(width: 3840, height: 2160), scr = CGSize(width: 2880, height: 1800)
        XCTAssertEqual(FrameShape.native.size(camera: cam), cam)
        XCTAssertEqual(FrameShape.wide.size(camera: cam), cam)
        let tall = FrameShape.tall.size(camera: cam)
        XCTAssertEqual(tall.width / tall.height, 9.0 / 16, accuracy: 0.002)
        for shape in FrameShape.allCases {
            let frame = shape.size(camera: cam)
            for mode in SceneLayout.Mode.allCases {
                for box in [SceneLayout.box(for: mode, shape), .init(x: 9, y: -9, width: 5)] {
                    let place = SceneLayout(mode: mode, box: box).place(in: frame, camera: cam, screen: scr)
                    XCTAssertEqual(place.screen == nil, mode == .camera)
                    // What floats never leaves the picture.
                    if let front = place.front(mode) { XCTAssert(CGRect(origin: .zero, size: frame).insetBy(dx: -1, dy: -1).contains(front)) }
                }
            }
        }
    }

    func testChanges() {
        var file = SceneFile()
        file.add(SceneLayout(), at: 0)
        XCTAssertTrue(file.isPlain)
        file.add(SceneLayout(), at: 1)
        XCTAssertEqual(file.changes.count, 1)
        for i in 0..<1000 { file.add(SceneLayout(mode: .overlay, box: .init(x: Double(i) / 1000, y: 0, width: 0.4)), at: 2 + Double(i) / 1000) }
        XCTAssertLessThan(file.changes.count, 35)
        XCTAssertEqual(file.scene(at: 1.9).mode, .camera)
        XCTAssertEqual(file.scene(at: 9).box.x, 0.999)
    }

    /// Red camera, blue screen: every layout, across a cut, in the exported video.
    func testExport() async throws { try await export(in: "Course") }

    func testExportInProject() async throws { try await export(in: "Course.ftc/media") }

    private func export(in folder: String) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let movie = dir.appendingPathComponent("\(folder)/REC_1.mov")
        try FileManager.default.createDirectory(at: movie.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await write(movie, buffer(1280, 720, .red), times: (0..<180).map { Double($0) / 30 }, end: 6)
        if let package = Package.of(movie) { try Package.create(package) }
        // Picked a second in, and still for a long time.
        try await write(SceneFile.screenURL(for: movie), buffer(1600, 1000, .blue), times: [1, 1.1, 4], end: 6)
        let file = SceneFile(changes: [
            .init(at: 0, scene: SceneLayout()), .init(at: 2, scene: SceneLayout(mode: .overlay, box: .init(x: 0.5, y: 0.25, width: 0.4))),
            .init(at: 4, scene: SceneLayout(mode: .background, box: .init(x: 0.5, y: 0.85, width: 0.3))),
        ])
        try file.save(for: movie)
        let takes = await TakeLibrary.scan(dir).0
        XCTAssertEqual(takes.map(\.name), ["REC_1"])

        let media = try await EditMedia.open(movie: movie, wav: nil)
        for (shape, size) in [(FrameShape.native, CGSize(width: 1280, height: 720)), (.tall, CGSize(width: 1080, height: 1920))] {
            var t = Timeline()
            t.frame = shape
            t.cuts = [.init(start: 2.5, end: 3.5, why: "Scrap")]  // so the last change is at 3
            let session = try ExportKind.mp4.session(media, t)
            await session.export()
            XCTAssertEqual(session.status, .completed, String(describing: session.error))
            XCTAssertEqual(session.outputURL?.deletingLastPathComponent().lastPathComponent, Package.of(movie) == nil ? "Course" : "exports")
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: session.outputURL!))
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            func look(_ at: Double, _ x: Double, _ y: Double, _ want: String, line: UInt = #line) async throws {
                let image = try await gen.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
                XCTAssertEqual(CGSize(width: image.width, height: image.height), size)
                var p = [UInt8](repeating: 0, count: 4)
                let ctx = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let px = Double(image.width) * x, py = Double(image.height) * (1 - y)
                ctx.draw(image, in: CGRect(x: -px, y: -py, width: Double(image.width), height: Double(image.height)))
                let got = p[0] > 120 && p[2] < 90 ? "red" : p[2] > 120 && p[0] < 90 ? "blue" : "\(p)"
                XCTAssertEqual(got, want, "\(shape) at \(at), \(x) \(y)", line: line)
            }
            try await look(1, 0.5, 0.25, "red")
            try await look(2.2, 0.5, 0.25, "blue")
            try await look(2.2, 0.5, 0.8, "red")
            try await look(2.8, 0.5, 0.25, "blue")
            try await look(3.5, 0.5, 0.2, "blue")
            try await look(3.5, 0.5, 0.85, "red")
            if shape == .native { try await look(3.5, 0.2, 0.85, "blue") }
            // Rounded corner: the camera shows through at the very corner.
            if shape == .native {
                let box = SceneLayout(mode: .overlay, box: .init(x: 0.5, y: 0.25, width: 0.4)).place(in: size, camera: size, screen: CGSize(width: 1600, height: 1000)).screen!
                try await look(2.2, Double((box.minX + 2) / size.width), Double((box.maxY - 2) / size.height), "red")
            }
        }
    }

    /// A picture of the bar.
    @MainActor func testBarFits() throws {
        XCTAssertLessThanOrEqual(NSHostingController(rootView: SceneBar(model: .shared, scene: AppModel.shared.scene)).sizeThatFits(in: NSSize(width: 940, height: 38)).width, 940)
    }
}
