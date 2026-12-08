import AVFoundation
import Document

extension EditMedia {
    /// An upright frame of one camera at a time of the recording, as it was filmed: no color, no blur, no layout. At most 640 pixels wide.
    package func cameraFrame(_ t: Timeline, at time: Double, camera: Int) async -> CGImage? {
        let file = movie.lastPathComponent
        func covers(_ p: Timeline.Picture) -> Bool { time >= (p.start ?? 0) && time < (p.end ?? .infinity) }
        var found: (media: EditMedia, shift: Double)?
        if camera == 2 {
            guard let p = (t.angles?[file] ?? []).last(where: covers), let m = fills[p.file], m.hasPicture else { return nil }
            found = (m, p.offset)
        } else if let p = (t.pictures?[file] ?? []).last(where: covers), let m = fills[p.file], m.hasPicture {
            found = (m, p.offset)
        } else if hasPicture {
            found = (self, 0)
        }
        guard let (media, shift) = found else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: media.movie))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640 * 4)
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
