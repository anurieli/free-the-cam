import AVFoundation
import CoreImage
import Document

/// A picture as a short video, so it can play between two parts of a take. Kept in the caches, and made again if it is gone. The picture itself is never changed.
package enum StillMovie {
    /// How far it can be dragged out.
    package static let seconds = 60
    /// Frames a second. They are all the same one.
    private static let rate: Int32 = 2

    package static func make(from picture: URL) async throws -> URL {
        let fm = FileManager.default, folder = Caches.folder.appendingPathComponent("stills", isDirectory: true)
        let facts = try fm.attributesOfItem(atPath: picture.path), changed = (facts[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let out = folder.appendingPathComponent("\(picture.deletingPathExtension().lastPathComponent)-\((facts[.size] as? NSNumber)?.int64Value ?? 0)-\(Int(changed)).mov")
        if fm.fileExists(atPath: out.path) { return out }
        guard let image = LayerMedia.picture(picture), image.extent.width >= 2, image.extent.height >= 2 else { throw CocoaError(.fileReadCorruptFile) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Under another name first, so one that was cut off is never taken for the file.
        let half = folder.appendingPathComponent(".\(UUID().uuidString).mov")
        defer { try? fm.removeItem(at: half) }
        try await write(image, to: half)
        if !fm.fileExists(atPath: out.path) { try fm.moveItem(at: half, to: out) }
        return out
    }

    private static func write(_ image: CIImage, to url: URL) async throws {
        // Video has even sides. What is see-through is black.
        let w = Int(image.extent.width) / 2 * 2, h = Int(image.extent.height) / 2 * 2, whole = CGRect(x: 0, y: 0, width: w, height: h)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        guard let buffer = made, let space = CGColorSpace(name: CGColorSpace.itur_709) else { throw CocoaError(.fileWriteUnknown) }
        CIContext().render(image.composited(over: CIImage(color: .black).cropped(to: whole)), to: buffer, bounds: whole, colorSpace: space)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoQualityKey: 0.9, AVVideoMaxKeyFrameIntervalKey: 4, AVVideoExpectedSourceFrameRateKey: rate],
        ])
        input.expectsMediaDataInRealTime = false
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<seconds * Int(rate) {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(2))
            }
            guard frames.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: rate)) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
