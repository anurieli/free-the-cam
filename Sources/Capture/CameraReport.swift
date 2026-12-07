import AVFoundation
import Document

/// What the camera was asked for and what it sends, for finding out why a picture is missing.
struct CameraReport {
    /// Written by `CaptureEngine` once the session runs.
    var asked = "No camera"
    var frames = 0
    /// The last frame's size and pixel format.
    var got = ""
    /// 0 is black, 255 is white.
    var brightness: Int?

    var text: String {
        let sent = frames == 0 ? "No frames have arrived." : "\(frames) frames arrived, \(got)\(brightness.map { ", brightness \($0) of 255" } ?? "")."
        return asked + "\n" + sent
    }

    static func name(_ code: FourCharCode) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 255) }, encoding: .ascii) ?? "\(code)"
    }

    static func asked(_ device: AVCaptureDevice, output: String) -> String {
        func line(_ f: AVCaptureDevice.Format) -> String {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let rates = f.videoSupportedFrameRateRanges.map { r in
                r.maxFrameRate - r.minFrameRate < 0.01 ? String(format: "%.2f", r.maxFrameRate) : String(format: "%.2f to %.2f", r.minFrameRate, r.maxFrameRate)
            }
            return "\(d.width)x\(d.height) \(name(CMFormatDescriptionGetMediaSubType(f.formatDescription))) at \(rates.joined(separator: ", ")) fps"
        }
        func rate(_ t: CMTime) -> String { t.isNumeric && t.seconds > 0 ? String(format: "%.2f", 1 / t.seconds) : "not set" }
        return """
        Camera: \(device.localizedName), \(device.modelID)
        In use: \(line(device.activeFormat))
        Frame rate set: \(rate(device.activeVideoMaxFrameDuration)) to \(rate(device.activeVideoMinFrameDuration)) fps
        Frames asked for as: \(output)
        Offered:
        \(device.formats.map { "  " + line($0) }.joined(separator: "\n"))
        """
    }

    /// The average of some pixels of the brightness plane.
    static func brightness(_ pixels: CVPixelBuffer) -> Int? {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard CVPixelBufferGetPlaneCount(pixels) > 0, let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
        let (w, h, row) = (CVPixelBufferGetWidthOfPlane(pixels, 0), CVPixelBufferGetHeightOfPlane(pixels, 0), CVPixelBufferGetBytesPerRowOfPlane(pixels, 0))
        var sum = 0
        for y in 0..<16 { for x in 0..<16 { sum += Int(base.load(fromByteOffset: y * h / 16 * row + x * w / 16, as: UInt8.self)) } }
        return sum / 256
    }

    static let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Recorder/camera.log")
    private static let queue = DispatchQueue(label: "recorder.cameralog")

    static func note(_ text: String) {
        let line = "\(Date().formatted(.iso8601)) \(text)\n"
        queue.async {
            try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            let size = (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) ?? 0
            if size < 1_000_000, let file = try? FileHandle(forWritingTo: log) {
                _ = try? file.seekToEnd()
                try? file.write(contentsOf: Data(line.utf8))
                try? file.close()
            } else { try? Data(line.utf8).write(to: log) }
        }
    }
}
