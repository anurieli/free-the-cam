import AppKit
import AVFoundation
@testable import Document
@testable import Editing
@testable import Render
import XCTest

/// How a 4K take plays and draws with ten layers on it. Prints numbers when LAYER_SPEED is set. Nothing is heard.
final class LayerSpeedTests: XCTestCase {
    private var dir: URL!

    override func tearDown() { if let dir { try? FileManager.default.removeItem(at: dir) } }

    private func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    @MainActor
    func testTenLayersOn4K() async throws {
        guard ProcessInfo.processInfo.environment["LAYER_SPEED"] != nil else { throw XCTSkip("no LAYER_SPEED") }
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("layers-" + UUID().uuidString)
        let assets = dir.appendingPathComponent("jobs/j1/assets"), movie = dir.appendingPathComponent("REC_1.mov"), seconds = 10.0
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

        // Frames that differ, or the decoder has nothing to do.
        func frames(_ size: CGSize, see: Bool) -> [CVPixelBuffer] {
            (0..<6).map { n in
                LayerRenderTests.buffer(size) { x, y in
                    let on = ((x + n * 24) / 60 + y / 60) % 2 == 0
                    return (UInt8(x % 256), UInt8(y % 256), on ? 200 : 60, see ? (on ? 255 : 0) : 255)
                }
            }
        }
        let big = frames(.init(width: 3840, height: 2160), see: false), hd = frames(.init(width: 1920, height: 1080), see: false), clear = frames(.init(width: 1920, height: 1080), see: true)
        try await LayerRenderTests.movie(movie, size: .init(width: 3840, height: 2160), codec: .hevc, seconds: seconds) { big[$0 % 6] }
        for name in ["road", "city"] { try await LayerRenderTests.movie(assets.appendingPathComponent(name + ".mov"), size: .init(width: 1920, height: 1080), codec: .hevc, seconds: seconds) { hd[$0 % 6] } }
        for (name, codec) in [("list", AVVideoCodecType.proRes4444), ("meter", .hevcWithAlpha)] {
            try await LayerRenderTests.movie(assets.appendingPathComponent(name + ".mov"), size: .init(width: 1920, height: 1080), codec: codec, seconds: seconds) { clear[$0 % 6] }
        }
        let still = try XCTUnwrap(NSBitmapImageRep(ciImage: CIImage(cvPixelBuffer: hd[0])).representation(using: .png, properties: [:]))
        for name in ["chart", "logo"] { try still.write(to: assets.appendingPathComponent(name + ".png")) }
        try LayerRenderTests.tone(assets.appendingPathComponent("pop.wav"), seconds: 2, level: 0.01)

        /// Ten, all showing at once (the worst there can be), or one after the other with a little overlap.
        func ten(atOnce: Bool) -> [Layer] {
            let all: [(Layer.Kind, String?, Layer.Box)] = [
                (.zoom, nil, .init(x: 0, y: 0, width: 1, height: 1)),
                (.broll, "road.mov", .init(x: 0, y: 0, width: 1, height: 1)), (.broll, "city.mov", .init(x: 0.05, y: 0.05, width: 0.4, height: 0.4)),
                (.picture, "chart.png", .init(x: 0.5, y: 0.05, width: 0.4, height: 0.4)), (.picture, "logo.png", .init(x: 0.8, y: 0.8, width: 0.15, height: 0.15)),
                (.graphic, "list.mov", .init(x: 0, y: 0, width: 1, height: 1)), (.graphic, "meter.mov", .init(x: 0.1, y: 0.4, width: 0.6, height: 0.6)),
                (.caption, nil, .init(x: 0.1, y: 0.7, width: 0.8, height: 0.12)), (.caption, nil, .init(x: 0.1, y: 0.85, width: 0.8, height: 0.12)),
                (.sound, "pop.wav", .init(x: 0, y: 0, width: 1, height: 1)),
            ]
            return all.enumerated().map { i, what in
                var l = Layer(what.0, start: atOnce ? 0 : Double(i) * 0.9, end: atOnce ? seconds : Double(i) * 0.9 + 1.4, by: "j1")
                l.asset = what.1.map { .init(job: "j1", file: $0) }
                l.box = what.2
                if what.0 == .zoom { l.amount = 1.3 }
                if what.0 == .caption { l.words = "the light matters more"; l.style = i % 2 == 0 ? "Big" : "Glow serif" }
                return l
            }
        }

        // The first run warms up the Mac's own caches, and is not counted.
        for (name, layers) in [("warm up", ten(atOnce: true)), ("no layers", []), ("ten, one after the other", ten(atOnce: false)), ("ten at once", ten(atOnce: true))] {
            var t = Timeline()
            t.layers = layers
            var media = try await EditMedia.open(movie: movie, wav: nil)
            await media.openLayers(t, original: false, assets: NoLayerAssets())
            XCTAssertEqual(media.layerProblems(t), [])
            let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: true)

            let item = AVPlayerItem(asset: built.asset)
            item.videoComposition = built.video
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            item.add(output)
            let player = AVPlayer(playerItem: item)
            (player.isMuted, player.volume) = (true, 0)
            for _ in 0..<200 where item.status != .readyToPlay { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(item.status, .readyToPlay)
            // How long a jump takes to show.
            var jumps: [Double] = []
            for at in [6.0, 2.5, 8, 4.2] {
                let from = Date()
                await player.seek(to: EditMedia.time(at), toleranceBefore: .zero, toleranceAfter: .zero)
                while output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) == nil, Date().timeIntervalSince(from) < 3 { try await Task.sleep(for: .milliseconds(2)) }
                jumps.append(Date().timeIntervalSince(from))
            }
            await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            let used = cpu(), from = Date()
            player.play()
            var shown = Set<Int>()
            while Date().timeIntervalSince(from) < 8 {
                let now = player.currentTime()
                var at = CMTime.invalid
                if output.hasNewPixelBuffer(forItemTime: now), output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: &at) != nil { shown.insert(Int((at.seconds * 30).rounded())) }
                try await Task.sleep(for: .milliseconds(4))
            }
            let wall = Date().timeIntervalSince(from), played = player.currentTime().seconds, busy = (cpu() - used) / wall * 100
            player.pause()
            player.replaceCurrentItem(with: nil)

            let line = String(format: "MEASURE %@: %d of %d frames shown, %.0f%% CPU, a jump takes %.0f to %.0f ms", name, shown.count, Int(played * 30), busy, jumps.min()! * 1000, jumps.max()! * 1000)
            // Nothing to draw: the player shows the file itself.
            guard let video = built.video else { print(line + ", plays the file itself"); continue }
            XCTAssertEqual(video.renderSize, CGSize(width: 3840, height: 2160))
            // As fast as it can draw, one frame after the other.
            let reader = try AVAssetReader(asset: built.asset)
            let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.asset.loadTracks(withMediaType: .video), videoSettings: nil)
            out.videoComposition = video
            reader.add(out)
            let start = Date()
            XCTAssertTrue(reader.startReading())
            var drawn = 0
            while out.copyNextSampleBuffer() != nil { drawn += 1 }
            let each = Date().timeIntervalSince(start) / Double(max(drawn, 1)) * 1000
            print(line + String(format: ", %.1f ms a frame flat out", each))
        }
    }
}
