import AVFoundation
import XCTest
@testable import Capture
@testable import Document
@testable import Interop
@testable import Recorder
@testable import Render

/// The take that is still being written, read back while it is open. Nothing is played.
final class PausedPlaybackTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private let base = CMTime(seconds: 1000, preferredTimescale: 600)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func at(_ s: Double) -> CMTime { base + CMTime(seconds: s, preferredTimescale: 600) }

    /// Its brightness says which second of the host clock it was taken in.
    private func frame(_ s: Double, w: Int = 320, h: Int = 180) -> CMSampleBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        for p in 0..<2 {
            memset(CVPixelBufferGetBaseAddressOfPlane(pb!, p), p == 0 ? Int32(16 + 20 * Int(s)) : 128, CVPixelBufferGetBytesPerRowOfPlane(pb!, p) * CVPixelBufferGetHeightOfPlane(pb!, p))
        }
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

    func testSkip() {
        XCTAssertNil(PausedPlayback.skip(1, [2...3]))
        XCTAssertEqual(PausedPlayback.skip(2.5, [2...3, 3...4, 6...7]), 4)
    }

    func testReadsTheMovieWhileItIsOpen() async throws {
        let files = try CaptureEngine.newFiles(root: dir, date: Date())
        let writer = TakeWriter(files: files, codec: .hevc, fps: 30, channels: 1)
        for i in 0..<240 {
            writer.appendVideo(frame(Double(i) / 30))
            if i % 3 == 0 { writer.appendAudio([Float](repeating: 0.1, count: 4800), channels: 1, pts: at(Double(i) / 30)) }
            usleep(6000)
        }
        writer.pause(at: at(8))
        let asset = AVURLAsset(url: files.movie)
        let duration = try await asset.load(.duration).seconds
        XCTAssertGreaterThan(duration, 4, "fragments up to the pause can be read")
        let playback = await PausedPlayback()
        let loaded = await playback.load(files.movie)
        XCTAssertTrue(loaded)
        await playback.seek(to: 2)
        let t = await playback.time, playing = await playback.isPlaying
        XCTAssertEqual(t, 2, accuracy: 0.001)
        XCTAssertFalse(playing)
        _ = await finish(writer)
    }

    func testTooShortToReadIsNil() async throws {
        let files = try CaptureEngine.newFiles(root: dir, date: Date())
        let writer = TakeWriter(files: files, codec: .hevc, fps: 30, channels: 1)
        writer.appendVideo(frame(0))
        let playback = await PausedPlayback()
        let loaded = await playback.load(files.movie)
        XCTAssertFalse(loaded)
        _ = await finish(writer)
    }
}
