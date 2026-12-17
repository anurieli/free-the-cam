import AppKit
import AVFoundation
import ImageIO
import Jobs

extension GifFinder {
    /// The real ones, from GIPHY, Tenor and pages that show one. No account, cookie or history is used or kept.
    static func web() -> GifFinder {
        GifFinder(find: { words in
            var lists: [[Gif]] = [], wrong: Error?
            await withTaskGroup(of: (Int, Result<[Gif], Error>).self) { all in
                let pages = searches(words)
                lists = .init(repeating: [], count: pages.count)
                for (i, page) in pages.enumerated() {
                    all.addTask { do { return (i, .success(list(String(decoding: try await GifWeb.get(page, most: 8_000_000).data, as: UTF8.self)))) } catch { return (i, .failure(error)) } }
                }
                for await (i, got) in all { switch got { case let .success(l): lists[i] = l; case let .failure(e): wrong = e } }
            }
            // One from each in turn, so the first of both are near the top.
            let out = (0..<(lists.map(\.count).max() ?? 0)).flatMap { n in lists.compactMap { n < $0.count ? $0[n] : nil } }
            if out.isEmpty, let wrong { throw wrong }
            return out
        }, fetch: { url in
            var got = try await GifWeb.get(url, most: GifWeb.most)
            if GifWeb.type(got.data) == nil {
                guard got.type.contains("html") else { throw JobTrouble("That isn't a GIF or a film OpenCam can play.") }
                let page = String(decoding: got.data, as: UTF8.self)
                var last: Error = JobTrouble("There is no GIF on that page.")
                for next in onPage(page).prefix(3) {
                    do {
                        got = try await GifWeb.get(place(next), most: GifWeb.most)
                        return try await GifWeb.file(got.data)
                    } catch { last = error }
                }
                throw last
            }
            return try await GifWeb.file(got.data)
        })
    }
}

/// One download at a time, small, and only from the internet.
final class GifWeb: NSObject, URLSessionTaskDelegate, Sendable {
    static let most = 60_000_000

    /// Not somewhere on this Mac or its network, also not by a detour.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, (try? GifFinder.place(url.absoluteString)) != nil else { return nil }
        return request
    }

    static func get(_ url: URL, most: Int) async throws -> (data: Data, type: String) {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpShouldSetCookies = false
        setup.timeoutIntervalForRequest = 20
        setup.timeoutIntervalForResource = 90
        let session = URLSession(configuration: setup, delegate: GifWeb(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var ask = URLRequest(url: url)
        // As Safari asks. Some send a page without its films to anything else.
        ask.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        // Anything else gets a page around the film from GIPHY, and not the film.
        ask.setValue("*/*", forHTTPHeaderField: "Accept")
        let site = url.host ?? "The site"
        do {
            let (file, answer) = try await session.download(for: ask)
            defer { try? FileManager.default.removeItem(at: file) }
            guard let http = answer as? HTTPURLResponse, http.statusCode == 200 else { throw JobTrouble("\(site) didn't give it (\((answer as? HTTPURLResponse)?.statusCode ?? 0)).") }
            guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= most else { throw JobTrouble("That one is too large.") }
            return (try Data(contentsOf: file), http.mimeType ?? "")
        } catch let t as JobTrouble { throw t } catch { throw JobTrouble("\(site) couldn't be reached. \(error.localizedDescription)") }
    }

    /// By what is in it, whatever the site calls it.
    static func type(_ d: Data) -> String? {
        if d.starts(with: Data("GIF8".utf8)) { return "gif" }
        guard d.count > 12, d.subdata(in: 4..<8) == Data("ftyp".utf8) else { return nil }
        return d.subdata(in: 8..<10) == Data("qt".utf8) ? "mov" : "mp4"
    }

    /// Opened and looked at, so nothing broken is ever handed on.
    static func file(_ data: Data) async throws -> GifFinder.File {
        guard let type = type(data) else { throw JobTrouble("That isn't a GIF or a film OpenCam can play.") }
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("ftc-gif-" + UUID().uuidString + "." + type)
        try data.write(to: place)
        defer { try? FileManager.default.removeItem(at: place) }
        var pictures: [CGImage] = [], seconds = 0.0
        if type == "gif" {
            guard let source = CGImageSourceCreateWithURL(place as CFURL, nil) else { throw JobTrouble("That GIF is broken.") }
            let n = CGImageSourceGetCount(source)
            guard n > 1 else { throw JobTrouble("That one is a still picture. It doesn't move.") }
            pictures = moments.compactMap { CGImageSourceCreateImageAtIndex(source, Int($0 * Double(n - 1)), nil) }
            for i in 0..<n {
                let p = (CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                seconds += (p?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            }
        } else {
            let film = AVURLAsset(url: place)
            guard (try? await film.loadTracks(withMediaType: .video).first) != nil, let long = try? await film.load(.duration).seconds, long > 0.1, long < 120 else { throw JobTrouble("That film can't be opened, or it's too long for a GIF.") }
            seconds = long
            let maker = AVAssetImageGenerator(asset: film)
            maker.appliesPreferredTrackTransform = true
            // Exactly then. Otherwise it gives the same picture for all of them.
            (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
            for m in moments { if let i = try? await maker.image(at: CMTime(seconds: m * long * 0.98, preferredTimescale: 600)).image { pictures.append(i) } }
        }
        guard let first = pictures.first, let look = look(pictures) else { throw JobTrouble("That one can't be opened.") }
        return .init(data: data, type: type, width: first.width, height: first.height, seconds: seconds, look: look)
    }

    private static let moments = [0, 0.2, 0.4, 0.6, 0.8, 1]

    /// Three beside each other, in two rows.
    private static func look(_ pictures: [CGImage]) -> Data? {
        let w = 420, h = max(1, 420 * pictures[0].height / max(1, pictures[0].width))
        guard let c = CGContext(data: nil, width: w * 3, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 0.5, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w * 3, height: h * 2))
        for (i, p) in pictures.prefix(6).enumerated() { c.draw(p, in: CGRect(x: i % 3 * w, y: i < 3 ? h : 0, width: w, height: h)) }
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) }
    }
}
