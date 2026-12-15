import AVFoundation
import CoreImage
import ImageIO
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Render

/// Layers drawn over a made-up take, played and exported. Nothing is heard: sound is only read from files.
final class LayerRenderTests: XCTestCase {
    static let size = CGSize(width: 1280, height: 720)
    /// The take's picture: one flat color, so anything else is a layer. RGB.
    static let ground: [Double] = [60, 90, 140]

    static func buffer(_ size: CGSize, _ draw: @escaping (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        CVPixelBufferLockBaseAddress(out!, [])
        let base = CVPixelBufferGetBaseAddress(out!)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(out!)
        for y in 0..<Int(size.height) { for x in 0..<Int(size.width) {
            let c = draw(x, y), i = y * row + x * 4
            (base[i], base[i + 1], base[i + 2], base[i + 3]) = (c.2, c.1, c.0, c.3)
        } }
        CVPixelBufferUnlockBaseAddress(out!, [])
        return out!
    }

    static func movie(_ url: URL, size: CGSize, codec: AVVideoCodecType, seconds: Double, fps: Int = 30, _ frame: @escaping (Int) -> CVPixelBuffer) async throws {
        let w = try AVAssetWriter(url: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        let to = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        w.add(input)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        for i in 0..<Int(seconds * Double(fps)) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            to.append(frame(i), withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed, String(describing: w.error))
    }

    /// A tone in a file. It is never played.
    static func tone(_ url: URL, seconds: Double, level: Float) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
        let n = AVAudioFrameCount(seconds * 48000), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        b.frameLength = n
        for i in 0..<Int(n) { b.floatChannelData![0][i] = level * sin(Float(i) * 2 * .pi * 1000 / 48000) }
        try file.write(from: b)
    }

    private var dir: URL!
    private var movie: URL { dir.appendingPathComponent("REC_1.mov") }
    private var assets: URL { dir.appendingPathComponent("jobs/j1/assets") }

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("layers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let g = Self.ground.map { UInt8($0) }, flat = Self.buffer(Self.size) { _, _ in (g[0], g[1], g[2], 255) }
        try await Self.movie(movie, size: Self.size, codec: .hevc, seconds: 6) { _ in flat }
        try Self.tone(dir.appendingPathComponent("REC_1.WAV"), seconds: 6, level: 0.001)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func open(_ layers: [Layer], original: Bool = false, library: any LayerAssets = NoLayerAssets()) async throws -> (EditMedia, Timeline) {
        var t = Timeline()
        t.layers = layers
        var media = try await EditMedia.open(movie: movie, wav: dir.appendingPathComponent("REC_1.WAV"))
        await media.openLayers(t, original: original, assets: library)
        return (media, t)
    }

    private func layer(_ kind: Layer.Kind, _ start: Double, _ end: Double, _ file: String? = nil, box: Layer.Box? = nil) -> Layer {
        var l = Layer(kind, start: start, end: end, by: "j1")
        if let file { l.asset = .init(job: "j1", file: file) }
        if let box { l.box = box }
        return l
    }

    /// One frame as the editor plays it.
    private func played(_ media: EditMedia, _ t: Timeline, at seconds: Double) async throws -> CGImage {
        let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: true)
        let maker = AVAssetImageGenerator(asset: built.asset)
        maker.videoComposition = built.video
        (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
        return try await maker.image(at: EditMedia.time(seconds)).image
    }

    private func export(_ media: EditMedia, _ t: Timeline) async throws -> URL {
        let session = try ExportKind.hevc.session(media, t)
        await session.export()
        XCTAssertEqual(session.status, .completed, String(describing: session.error))
        return session.outputURL!
    }

    private func frame(_ url: URL, at seconds: Double) async throws -> CGImage {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
        return try await maker.image(at: EditMedia.time(seconds)).image
    }

    /// RGB, 0 to 255, at a share of the frame from its top left.
    private func color(_ image: CGImage, _ x: Double, _ y: Double) -> [Double] {
        var p = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .none
        let w = Double(image.width), h = Double(image.height)
        c.draw(image, in: CGRect(x: -(w * x).rounded(.down), y: -(h * (1 - y)).rounded(.down), width: w, height: h))
        return p.prefix(3).map(Double.init)
    }

    private func same(_ a: [Double], _ b: [Double], _ slack: Double = 7, _ what: String = "", line: UInt = #line) {
        for (x, y) in zip(a, b) where abs(x - y) > slack { return XCTFail("\(what) \(a) is not \(b)", line: line) }
    }

    private func save(_ image: CGImage, _ name: String) {
        guard let to = ProcessInfo.processInfo.environment["LAYER_SHOTS"] else { return }
        let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: to).appendingPathComponent(name + ".png") as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, image, nil)
        CGImageDestinationFinalize(d)
    }

    // MARK: See-through clips

    /// A bright ramp from clear to solid, over a colored picture, in both formats a clip can come in. Every step must be exactly between the two colors:
    /// a dark edge means its color was dimmed twice, a bright one that it never was.
    func testSeeThroughClipsHaveCleanEdges() async throws {
        let clip = CGSize(width: 640, height: 360)
        // Color as it is beside how see-through it is: what both formats are given.
        let ramp = Self.buffer(clip) { x, _ in (250, 200, 40, UInt8(x * 255 / 639)) }
        CVBufferSetAttachment(ramp, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_StraightAlpha, .shouldPropagate)
        for (codec, name) in [(AVVideoCodecType.proRes4444, "prores"), (.hevcWithAlpha, "hevc")] {
            try await Self.movie(assets.appendingPathComponent(name + ".mov"), size: clip, codec: codec, seconds: 2) { _ in ramp }
            let (media, t) = try await open([layer(.graphic, 1, 3, name + ".mov", box: .init(x: 0.25, y: 0.25, width: 0.5, height: 0.5))])
            XCTAssertEqual(media.layerProblems(t), [])
            let shown = try await played(media, t, at: 2), file = try await export(media, t), made = try await frame(file, at: 2)
            save(shown, "ramp-\(name)-preview")
            save(made, "ramp-\(name)-export")
            let before = try await played(media, t, at: 0.5), after = try await frame(file, at: 3.5)
            same(color(before, 0.5, 0.5), Self.ground, 4, "before it")
            same(color(after, 0.5, 0.5), Self.ground, 4, "after it")
            for (image, what) in [(shown, "preview"), (made, "export")] {
                same(color(image, 0.1, 0.5), Self.ground, 4, "\(name) \(what) beside it")
                for k in [0.1, 0.25, 0.5, 0.75, 0.9] {
                    let want = zip([250.0, 200, 40], Self.ground).map { $0 * k + $1 * (1 - k) }
                    same(color(image, 0.25 + 0.5 * k, 0.5), want, 9, "\(name) \(what) at \(k)")
                }
            }
        }
    }

    /// The real thing: a clip HyperFrames rendered. Only with its path in LAYER_PROOF.
    func testAHyperFramesClip() async throws {
        guard let clip = ProcessInfo.processInfo.environment["LAYER_PROOF"] else { throw XCTSkip("No clip given") }
        try FileManager.default.copyItem(at: URL(fileURLWithPath: clip), to: assets.appendingPathComponent("graphic.mov"))
        let checks = Self.buffer(Self.size) { x, y in (x / 80 + y / 80) % 2 == 0 ? (225, 215, 195, 255) : (40, 60, 90, 255) }
        try FileManager.default.removeItem(at: movie)
        try await Self.movie(movie, size: Self.size, codec: .hevc, seconds: 6) { _ in checks }
        let (media, t) = try await open([layer(.graphic, 1, 3, "graphic.mov", box: .init(x: 0.1, y: 0.05, width: 0.8, height: 0.9))])
        save(try await played(media, t, at: 2), "hyperframes-preview")
        save(try await frame(export(media, t), at: 2), "hyperframes-export")
    }
}
