import AVFoundation
import CoreImage
import Document

/// One frame of the edited video without its blurs, to try blurs on quickly.
package final class StillFrame: @unchecked Sendable {
    private let picture: CIImage
    private let context = CIContext(options: [.cacheIntermediates: false])

    package init(_ image: CGImage) { picture = CIImage(cgImage: image) }

    package func drawn(_ blurs: [Blur], at t: Double) -> CGImage? {
        context.createCGImage(Blur.draw(blurs, at: t, on: picture, size: picture.extent.size), from: picture.extent)
    }
}

package extension EditMedia {
    /// `output` is in the edited video's time.
    func still(_ t: Timeline, pieces: [Timeline.Piece], at output: Double, size: CGFloat = 1600) async throws -> StillFrame {
        var bare = t
        bare.blurs = nil
        let built = try build(bare, pieces: pieces, picture: true, voice: false)
        let maker = AVAssetImageGenerator(asset: built.asset)
        maker.videoComposition = built.video
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: size, height: size)
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = .zero
        // Nothing is drawn at the very end.
        let last = max(0, built.asset.duration.seconds - 1 / Double(max(fps, 24)))
        return StillFrame(try await maker.image(at: Self.time(min(output, last))).image)
    }
}
