@testable import Agents
import AVFoundation
@testable import Document
import ImageIO
@testable import Jobs
@testable import Recorder
@testable import Render
import UniformTypeIdentifiers
import XCTest

final class GifTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("gifs-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Red, then green, then blue, half a second in all. The left half is see-through.
    private func gif(_ name: String, pictures: Int = 3) throws -> URL {
        let url = dir.appendingPathComponent(name), to = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, pictures, nil))
        for i in 0..<pictures {
            let c = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor([CGColor(red: 1, green: 0, blue: 0, alpha: 1), CGColor(red: 0, green: 1, blue: 0, alpha: 1), CGColor(red: 0, green: 0, blue: 1, alpha: 1)][i % 3])
            c.fill(CGRect(x: 150, y: 0, width: 150, height: 200))
            CGImageDestinationAddImage(to, c.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2, kCGImagePropertyGIFUnclampedDelayTime: 0.2]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(to))
        return url
    }

    private func color(_ image: CGImage, _ x: Double, _ y: Double) -> String {
        let c = NSBitmapImageRep(cgImage: image).colorAt(x: Int(x * Double(image.width)), y: Int(y * Double(image.height)))!.usingColorSpace(.sRGB)!
        let v = [("red", c.redComponent), ("green", c.greenComponent), ("blue", c.blueComponent)].sorted { $0.1 > $1.1 }
        return v[0].1 > 0.5 && v[1].1 < 0.5 ? v[0].0 : "other"
    }

    func testAGifMovesAndKeepsItsSeeThroughParts() async throws {
        let file = try await unwrap(MovingPicture.film(of: gif("a.gif")))
        defer { try? FileManager.default.removeItem(at: file) }
        let film = AVURLAsset(url: file), long = try await film.load(.duration).seconds
        XCTAssertEqual(long, 0.6, accuracy: 0.01)
        let maker = AVAssetImageGenerator(asset: film)
        (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
        for (t, c) in [(0.1, "red"), (0.3, "green"), (0.5, "blue")] {
            let i = try await maker.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            XCTAssertEqual(color(i, 0.75, 0.5), c, "\(t)")
            XCTAssertEqual(NSBitmapImageRep(cgImage: i).colorAt(x: 40, y: 100)?.alphaComponent ?? 1, 0, accuracy: 0.05, "see-through")
        }
        let still = await MovingPicture.film(of: try gif("still.gif", pictures: 1))
        XCTAssertNil(still)
    }

    /// In the finished frame, longer than the GIF is: it starts again, and never stops on a picture.
    func testItPlaysAgainOnTheVideo() async throws {
        let movie = try await DrawnTakes.make(dir, 1, title: "A take", wide: true, seconds: 6)
        let project = movie.deletingLastPathComponent().deletingLastPathComponent(), assets = project.appendingPathComponent("jobs/JOB_1/assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: gif("a.gif"), to: assets.appendingPathComponent("a.gif"))
        var l = Layer(.picture, start: 1, end: 3, by: "JOB_1")
        l.asset = .init(job: "JOB_1", file: "a.gif")
        l.box = .init(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        l.enter = .cut
        var (media, t) = try await EditorModel.laidOut(movie)
        t.layers = [l]
        await media.openLayers(t)
        XCTAssertEqual(media.layerMedia(l)?.loops, true)
        let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: false), maker = AVAssetImageGenerator(asset: built.asset)
        maker.videoComposition = built.video
        (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
        var seen: [String] = []
        for s in [1.1, 1.3, 1.5, 1.7, 1.9, 2.1, 2.5, 2.9] { seen.append(color(try await maker.image(at: EditMedia.time(s)).image, 0.6, 0.5)) }
        XCTAssertEqual(seen, ["red", "green", "blue", "red", "green", "blue", "green", "red"])
    }

    func testTheSearchPagesAreRead() {
        let giphy = #"{\"title\":\"Shia Do It GIF\",\"images\":{\"original_mp4\":{\"height\":\"200\",\"width\":\"268\",\"mp4_size\":\"1\",\"mp4\":\"https://media0.giphy.com/media/v1.abc/GcSqyYa2aF8dy/giphy.mp4\"},\"hd\":{\"height\":720,\"width\":965,\"mp4_size\":\"9\",\"mp4\":\"https://media0.giphy.com/media/v1.abc/GcSqyYa2aF8dy/giphy-hd.mp4\"}}}"#
        XCTAssertEqual(GifFinder.list(giphy), [.init(title: "Shia Do It GIF", url: "https://media0.giphy.com/media/v1.abc/GcSqyYa2aF8dy/giphy-hd.mp4", width: 965, height: 720)])
        let tenor = #""mp4":{"url":"https://media.tenor.com/lLD6AAAPo/shia.mp4","duration":4.1,"preview":"","dims":[320,320],"size":1}},"content_description":"Shia Labeouf Do It GIF""#
        XCTAssertEqual(GifFinder.list(tenor), [.init(title: "Shia Labeouf Do It GIF", url: "https://media.tenor.com/lLD6AAAPo/shia.mp4", width: 320, height: 320, seconds: 4.1)])
        XCTAssertEqual(GifFinder.onPage(#"<meta property="og:image" content="https://a.com/x.gif"><meta property="og:video" content="https://a.com/x.mp4"><meta property="og:image" content="https://a.com/x.webp">"#), ["https://a.com/x.mp4", "https://a.com/x.gif"])
        XCTAssertTrue(GifFinder.list(tenor.replacingOccurrences(of: "media.tenor.com", with: "evil.com")).isEmpty)
        for bad in ["http://a.com/x.gif", "https://localhost/x", "https://127.0.0.1/x.gif", "file:///etc/passwd", "https://me@a.com/x.gif"] { XCTAssertThrowsError(try GifFinder.place(bad), bad) }
    }

    /// The real one, from the internet. Only when asked: GIFS_TO=/folder swift test --filter GifTests
    func testTheRealOne() async throws {
        guard let to = ProcessInfo.processInfo.environment["GIFS_TO"] else { throw XCTSkip("Set GIFS_TO to a folder") }
        let web = GifFinder.web(), all = try await web.find("shia labeouf just do it")
        XCTAssertGreaterThan(all.count, 5)
        for (n, a) in (all.filter { $0.url.contains("-hd") }.prefix(3).map(\.url) + all.prefix(2).map(\.url) + ["https://gifdb.com/gif/shia-labeouf-just-do-it-meme-vzkskbr1qk4x90pr.html"]).enumerated() {
            let f = try await web.fetch(GifFinder.place(a))
            print("GOT", n, f.type, f.width, f.height, f.seconds, f.data.count)
            try f.data.write(to: URL(fileURLWithPath: to).appendingPathComponent("\(n).\(f.type)"))
            try f.look.write(to: URL(fileURLWithPath: to).appendingPathComponent("\(n)-look.jpg"))
        }
        do { _ = try await web.fetch(GifFinder.place("https://example.com/")); XCTFail("not a GIF") } catch { print("GOT refused:", (error as? JobTrouble)?.text ?? "\(error)") }
    }

    private func unwrap<T>(_ v: T?) throws -> T { try XCTUnwrap(v) }
}
