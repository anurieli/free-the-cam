import AVFoundation
import XCTest
@testable import Capture
@testable import Document
@testable import Recorder

/// Frames that change size in the middle of a take. Made-up frames, written to files. No camera, no sound.
final class FrameFitTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private let base = CMTime(seconds: 1000, preferredTimescale: 600)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func at(_ s: Double) -> CMTime { base + CMTime(seconds: s, preferredTimescale: 600) }

    /// Blue picture with a white circle in the middle, a third of the height in radius.
    private func frame(_ s: Double, w: Int, h: Int) -> CMSampleBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.setFillColor(CGColor(red: 0, green: 0, blue: 0.6, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        let r = Double(h) / 3
        c.fillEllipse(in: CGRect(x: Double(w) / 2 - r, y: Double(h) / 2 - r, width: 2 * r, height: 2 * r))
        CVPixelBufferUnlockBaseAddress(pb!, [])
        var fmt: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb!, formatDescriptionOut: &fmt)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: at(s), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb!, formatDescription: fmt!, sampleTiming: &timing, sampleBufferOut: &sb)
        return sb!
    }

    private func finish(_ main: TakeWriter) async -> TakeWriter.Summary {
        await withCheckedContinuation { c in main.finish { c.resume(returning: $0) } }
    }

    /// 1920x1440 for a second, 1280x720 for a second, then 1920x1440 again. 30 frames a second.
    private func record(_ main: TakeWriter) {
        for i in 0..<90 {
            let s = Double(i) / 30
            main.appendVideo(frame(s, w: s >= 1 && s < 2 ? 1280 : 1920, h: s >= 1 && s < 2 ? 720 : 1440))
            usleep(6000)
        }
        main.pause(at: at(3))
    }

    private func image(_ url: URL, at t: Double) async throws -> CGImage {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = .zero
        return try await maker.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }

    private func pixels(_ image: CGImage) -> (w: Int, h: Int, at: (Int, Int) -> Bool) {
        var p = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let c = CGContext(data: &p, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let (w, h) = (image.width, image.height)
        // True for white, from the top left.
        return (w, h, { x, y in let i = (y * w + x) * 4; return p[i] > 170 && p[i + 1] > 170 })
    }

    /// Length of the white run through the middle, across and down.
    private func circle(_ url: URL, at t: Double) async throws -> (w: Int, h: Int, across: Int, down: Int, topBar: Bool, midBlue: Bool) {
        let (w, h, white) = pixels(try await image(url, at: t))
        let across = (0..<w).filter { white($0, h / 2) }.count, down = (0..<h).filter { white(w / 2, $0) }.count
        // Black, not blue: the bars are not a part of the picture.
        let img = try await image(url, at: t)
        var p = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(img, in: CGRect(x: -Double(w / 4), y: -Double(h - 40), width: Double(w), height: Double(h)))
        let bar = p[0] < 40 && p[1] < 40 && p[2] < 40
        c.draw(img, in: CGRect(x: -Double(w / 4), y: -Double(h / 2 - 150), width: Double(w), height: Double(h)))
        return (w, h, across, down, bar, p[2] > 100 && p[0] < 60)
    }

    func testASmallerPictureKeepsItsShapeInTheFile() async throws {
        let files = try CaptureEngine.newFiles(root: dir, date: Date())
        let main = TakeWriter(files: files, codec: .hevc, fps: 30, channels: 1)
        record(main)
        let s = await finish(main)
        XCTAssertNil(s.problem)
        XCTAssertEqual(s.width, 1920)
        XCTAssertEqual(s.height, 1440)
        let track = try await AVURLAsset(url: files.movie).loadTracks(withMediaType: .video).first!
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size.width, 1920)
        XCTAssertEqual(size.height, 1440)
        // The usual size: a circle of 960 across (radius is a third of 1440).
        let usual = try await circle(files.movie, at: 0.5)
        XCTAssertEqual(usual.across, 960, accuracy: 30)
        XCTAssertEqual(usual.down, 960, accuracy: 30)
        // The smaller picture: scaled to 1920x1080, bars above and below, the circle still round: 720 across.
        let small = try await circle(files.movie, at: 1.5)
        XCTAssertEqual(small.w, 1920)
        XCTAssertEqual(small.h, 1440)
        XCTAssertEqual(small.across, 720, accuracy: 30)
        XCTAssertEqual(small.down, 720, accuracy: 30)
        XCTAssertTrue(small.topBar)
        XCTAssertTrue(small.midBlue)
        // And back.
        let back = try await circle(files.movie, at: 2.5)
        XCTAssertEqual(back.across, 960, accuracy: 30)
        XCTAssertEqual(back.down, 960, accuracy: 30)
    }

    /// Every frame is in the file at its own time, whatever its size.
    func testFrameTimesAreKept() async throws {
        let files = try CaptureEngine.newFiles(root: dir, date: Date())
        let main = TakeWriter(files: files, codec: .hevc, fps: 30, channels: 1)
        record(main)
        _ = await finish(main)
        let asset = AVURLAsset(url: files.movie)
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video).first!, outputSettings: nil)
        reader.add(out)
        reader.startReading()
        var times: [Double] = []
        while let sb = out.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(sb) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sb).seconds) } }
        XCTAssertEqual(times.count, 90)
        for (i, t) in times.sorted().enumerated() { XCTAssertEqual(t, Double(i) / 30, accuracy: 0.002, "\(i)") }
    }

    /// The second camera's file keeps the shape too.
    func testTheSecondCameraKeepsItsShapeToo() async throws {
        let two = SecondWriter(url: dir.appendingPathComponent("two.mov"), fps: 30) { $0 - self.base }
        for i in 0..<90 {
            let s = Double(i) / 30
            two.appendVideo(frame(s, w: s >= 1 && s < 2 ? 1280 : 1920, h: s >= 1 && s < 2 ? 720 : 1440))
            usleep(6000)
        }
        let b = await withCheckedContinuation { c in two.finish { c.resume(returning: $0) } }
        XCTAssertNil(b.problem)
        XCTAssertEqual(b.width, 1920)
        XCTAssertEqual(b.height, 1440)
        let usual = try await circle(two.url, at: 0.5), small = try await circle(two.url, at: 1.5)
        XCTAssertEqual(usual.across, 960, accuracy: 30)
        XCTAssertEqual(small.w, 1920)
        XCTAssertEqual(small.across, 720, accuracy: 30)
        XCTAssertEqual(small.down, 720, accuracy: 30)
        XCTAssertTrue(small.topBar)
    }
}
