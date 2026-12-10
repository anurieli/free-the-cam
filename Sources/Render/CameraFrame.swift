import AVFoundation
import Document

extension EditMedia {
    /// An upright frame of one camera at a time of the whole take, with what was recorded on after it.
    package func cameraFrame(_ t: Timeline, at time: Double, camera: Int, maxWidth: CGFloat = 640) async -> CGImage? {
        guard let place = files(in: .init(start: time, end: time + 0.01)).first ?? files(in: .init(start: max(0, length - 0.05), end: length)).first else { return nil }
        guard let host = place.media else { return nil }
        return await cameraFrame(t, of: host, at: place.range.start, camera: camera, maxWidth: maxWidth)
    }

    /// The same, in the time of one of the take's recordings.
    package func cameraFrame(_ t: Timeline, file: String, at time: Double, camera: Int, maxWidth: CGFloat = 640) async -> CGImage? {
        guard let host = ([self] + more.compactMap(\.media) + fills.values).first(where: { $0.movie.lastPathComponent == file }) else { return nil }
        return await cameraFrame(t, of: host, at: time, camera: camera, maxWidth: maxWidth)
    }

    /// An upright frame of one camera at a time of the recording `host`, as it was filmed: no color, no blur, no layout. At most `maxWidth` pixels wide.
    private func cameraFrame(_ t: Timeline, of host: EditMedia, at time: Double, camera: Int, maxWidth: CGFloat) async -> CGImage? {
        let file = host.movie.lastPathComponent
        func covers(_ p: Timeline.Picture) -> Bool { time >= (p.start ?? 0) && time < (p.end ?? .infinity) }
        var found: (media: EditMedia, shift: Double)?
        if camera == 2 {
            guard let p = (t.angles?[file] ?? []).last(where: covers), let m = fills[p.file], m.hasPicture else { return nil }
            found = (m, p.offset)
        } else if let p = (t.pictures?[file] ?? []).last(where: covers), let m = fills[p.file], m.hasPicture {
            found = (m, p.offset)
        } else if host.hasPicture {
            found = (host, 0)
        }
        guard let (media, shift) = found else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: media.movie))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth * 4)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        guard let image = try? await generator.image(at: Self.time(max(0, time + shift))).image else { return nil }
        guard t.flipped == true, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.translateBy(x: CGFloat(image.width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }
}
