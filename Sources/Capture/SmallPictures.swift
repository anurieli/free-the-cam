import CoreImage
import CoreVideo

/// Small copies of the camera's picture, for the recording bar.
final class SmallPictures: @unchecked Sendable {
    static let every = 1.5
    private let queue = DispatchQueue(label: "recorder.small", qos: .utility)
    private let context = CIContext(options: [.cacheIntermediates: false])

    func make(_ pixels: CVPixelBuffer, _ done: @escaping (CGImage) -> Void) {
        queue.async { [context] in
            let image = CIImage(cvPixelBuffer: pixels)
            let scale = 72 / max(1, image.extent.height)
            let small = image.transformed(by: .init(scaleX: scale, y: scale))
            if let out = context.createCGImage(small, from: small.extent.integral) { done(out) }
        }
    }
}
