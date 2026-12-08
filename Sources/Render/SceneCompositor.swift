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
    /// How the camera is turned, from when. In time order.
    let turns: [(at: Double, transform: CGAffineTransform)]
    let scenes: [SceneFile.Change]
    let blurs: [Blur]
    let pieces: [Timeline.Piece]
    /// The camera's color cube from when, in the edited video's time. nil: as it is. Made once, here.
    let cubes: [(at: Double, cube: Data?)]

    /// `scenes` in time order, in the edited video's time.
    init(_ range: CMTimeRange, camera: CMPersistentTrackID, screen: CMPersistentTrackID?, turns: [(at: Double, transform: CGAffineTransform)], scenes: [SceneFile.Change],
         blurs: [Blur] = [], pieces: [Timeline.Piece] = [], colors: [(at: Double, grade: Grade?)] = []) {
        cubes = colors.map { ($0.at, $0.grade.flatMap { GradeTools.cube($0) }) }
        self.blurs = blurs
        self.pieces = pieces
        timeRange = range
        self.camera = camera
        self.screen = screen
        self.turns = turns
        self.scenes = scenes
        requiredSourceTrackIDs = [camera, screen].compactMap { $0 }.map { NSNumber(value: $0) }
    }

    func turn(at t: Double) -> CGAffineTransform { turns.last { $0.at <= t + 0.0005 }?.transform ?? turns.first?.transform ?? .identity }

    func cube(at t: Double) -> Data? { cubes.last { $0.at <= t + 0.0005 }?.cube }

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
            let now = request.compositionTime.seconds, scene = plan.scene(at: now)
            var camera = image(plan.camera).map { Self.upright($0, plan.turn(at: now)) }
            if let cube = plan.cube(at: now), let c = camera { camera = GradeTools.apply(cube: cube, to: c) }
            var picture = Self.draw(scene, size: size, camera: camera, screen: image(plan.screen))
            if !plan.blurs.isEmpty {
                picture = Blur.draw(plan.blurs, at: Timeline.recorded(request.compositionTime.seconds, plan.pieces), on: picture, size: size)
            }
            context.render(picture, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.space(of: request.sourceFrame(byTrackID: plan.camera)))
            request.finish(withComposedVideoFrame: out)
        }
    }

    /// The color the camera's frames are in, so writing them back moves nothing. Frames without a tag are read as sRGB.
    private static func space(of frame: CVPixelBuffer?) -> CGColorSpace {
        if let frame, let tags = CVBufferCopyAttachments(frame, .shouldPropagate), let space = CVImageBufferCreateColorSpaceFromAttachments(tags)?.takeRetainedValue() { return space }
        return CGColorSpace(name: CGColorSpace.sRGB)!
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
        func cropped(_ image: CIImage) -> CIImage {
            guard scene.crop != nil else { return image }
            // Whole pixels, so no black leaks in at the edges.
            let part = scene.visible(image.extent.size), x = part.minX.rounded(.up), y = part.minY.rounded(.up)
            let keep = CGRect(x: x, y: y, width: max(1, part.maxX.rounded(.down) - x), height: max(1, part.maxY.rounded(.down) - y))
            let r = CGRect(x: keep.minX, y: image.extent.height - keep.maxY, width: keep.width, height: keep.height)
            return image.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
        }
        func fit(_ image: CIImage, _ r: CGRect, round: CGFloat, sharp: Bool = false) -> CIImage {
            let target = CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height)
            let kx = r.width / image.extent.width, ky = r.height / image.extent.height
            var one: CIImage
            if sharp, ky < 0.999 {
                // Keeps small text readable.
                one = image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: ky, kCIInputAspectRatioKey: kx / ky])
                    .cropped(to: CGRect(origin: .zero, size: r.size)).transformed(by: CGAffineTransform(translationX: target.minX, y: target.minY))
            } else {
                one = image.transformed(by: CGAffineTransform(scaleX: kx, y: ky).concatenating(CGAffineTransform(translationX: target.minX, y: target.minY)))
            }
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
            let cam = fit(camera, place.camera, round: over ? 0 : place.radius), scr = fit(cropped(screen), r, round: over ? place.radius : 0, sharp: true)
            out = (over ? scr : cam).composited(over: (over ? cam : scr).composited(over: out))
        } else {
            out = fit(camera, place.camera, round: 0).composited(over: out)
        }
        return out.cropped(to: whole)
    }
}
