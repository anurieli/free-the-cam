import AVFoundation

/// A black picture, for takes whose real picture is on the camera's own card.
final class StandIn {
    static let format = FormatInfo(id: "stand-in", width: 1280, height: 720, fps: 30)
    private let timer: DispatchSourceTimer

    /// `frame` is called on `queue`, 30 times a second.
    init(on queue: DispatchQueue, time: @escaping () -> CMTime, frame: @escaping (CMSampleBuffer) -> Void) {
        timer = DispatchSource.makeTimerSource(queue: queue)
        let picture = Self.black()
        timer.schedule(deadline: .now(), repeating: 1 / Self.format.fps)
        timer.setEventHandler {
            guard let picture, let sample = Self.sample(picture, time()) else { return }
            frame(sample)
        }
        timer.resume()
    }

    deinit { timer.cancel() }

    private static func black() -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, format.width, format.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        guard let out else { return nil }
        CVPixelBufferLockBaseAddress(out, [])
        for p in 0..<2 {
            memset(CVPixelBufferGetBaseAddressOfPlane(out, p), p == 0 ? 16 : 128,
                   CVPixelBufferGetBytesPerRowOfPlane(out, p) * CVPixelBufferGetHeightOfPlane(out, p))
        }
        CVPixelBufferUnlockBaseAddress(out, [])
        return out
    }

    private static func sample(_ picture: CVPixelBuffer, _ time: CMTime) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?, out: CMSampleBuffer?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: picture, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: picture, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &out)
        return out
    }
}
