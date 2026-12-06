import AVFoundation
import CoreImage
import Document

/// What to draw when, for one edited video.
package final class SceneInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    package let timeRange: CMTimeRange
    package let enablePostProcessing = false
    package let containsTweening = true
    package let requiredSourceTrackIDs: [NSValue]?
    package let passthroughTrackID = kCMPersistentTrackID_Invalid
    let camera: CMPersistentTrackID, screen: CMPersistentTrackID?
    let transform: CGAffineTransform
    let scenes: [SceneFile.Change]
    let blurs: [Blur]
    let pieces: [Timeline.Piece]

    /// `scenes` in time order, in the edited video's time.
    init(_ range: CMTimeRange, camera: CMPersistentTrackID, screen: CMPersistentTrackID?, transform: CGAffineTransform, scenes: [SceneFile.Change],
         blurs: [Blur] = [], pieces: [Timeline.Piece] = []) {
        self.blurs = blurs
        self.pieces = pieces
        timeRange = range
        self.camera = camera
        self.screen = screen
        self.transform = transform
        self.scenes = scenes
        requiredSourceTrackIDs = [camera, screen].compactMap { $0 }.map { NSNumber(value: $0) }
    }

    func scene(at t: Double) -> SceneLayout {
        var low = 0, high = scenes.count  // the first one after t
        while low < high {
            let mid = (low + high) / 2
            if scenes[mid].at <= t + 0.0005 { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? scenes[low - 1].scene : SceneLayout()
    }
}

/// Draws the camera and the screen into one frame.
package final class SceneCompositor: NSObject, AVVideoCompositing {
    private static let pixels: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    package let sourcePixelBufferAttributes: [String: Any]? = pixels
    package let requiredPixelBufferAttributesForRenderContext: [String: Any] = pixels
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "recorder.scene")

    package func renderContextChanged(_ new: AVVideoCompositionRenderContext) {}

    package func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [self] in
            guard let plan = request.videoCompositionInstruction as? SceneInstruction, let out = request.renderContext.newPixelBuffer() else {
                return request.finish(with: CocoaError(.featureUnsupported))
            }
            let size = request.renderContext.size
            let image = { (id: CMPersistentTrackID?) in id.flatMap { request.sourceFrame(byTrackID: $0) }.map { CIImage(cvPixelBuffer: $0) } }
            let scene = plan.scene(at: request.compositionTime.seconds)
            var picture = Self.draw(scene, size: size, camera: image(plan.camera).map { Self.upright($0, plan.transform) }, screen: image(plan.screen))
            if !plan.blurs.isEmpty {
                picture = Blur.draw(plan.blurs, at: Timeline.source(request.compositionTime.seconds, plan.pieces), on: picture, size: size)
            }
            context.render(picture, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
            request.finish(withComposedVideoFrame: out)
        }
    }

    /// The track's rotation, which counts from the top left. Core Image counts from the bottom left.
    private static func upright(_ image: CIImage, _ t: CGAffineTransform) -> CIImage {
        guard !t.isIdentity else { return image }
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        let turned = image.transformed(by: flip.concatenating(t).concatenating(flip))
        return turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
    }

    static func draw(_ scene: SceneLayout, size: CGSize, camera: CIImage?, screen: CIImage?) -> CIImage {
        let whole = CGRect(origin: .zero, size: size)
        var out = CIImage(color: .black).cropped(to: whole)
        guard let camera else { return out }
        let place = scene.place(in: size, camera: camera.extent.size, screen: screen?.extent.size)
        func fit(_ image: CIImage, _ r: CGRect, round: CGFloat) -> CIImage {
            let k = r.width / image.extent.width
            let target = CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height)
            var one = image.transformed(by: CGAffineTransform(scaleX: k, y: r.height / image.extent.height)
                .concatenating(CGAffineTransform(translationX: target.minX, y: target.minY)))
            if round > 0 {
                let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                    "inputExtent": CIVector(cgRect: target), "inputRadius": round, "inputColor": CIColor.white,
                ])!.outputImage!
                one = one.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
            }
            return one
        }
        if let screen, let r = place.screen {
            let over = scene.mode == .overlay
            let cam = fit(camera, place.camera, round: over ? 0 : place.radius), scr = fit(screen, r, round: over ? place.radius : 0)
            out = (over ? scr : cam).composited(over: (over ? cam : scr).composited(over: out))
        } else {
            out = fit(camera, place.camera, round: 0).composited(over: out)
        }
        return out.cropped(to: whole)
    }
}
