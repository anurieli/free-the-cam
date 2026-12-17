import AVFoundation
import CryptoKit
import ImageIO

/// A GIF that moves, made into a film once so it plays like any other, see-through parts too. The GIF itself is never changed.
package enum MovingPicture {
    /// More than this is no GIF for a video, and would fill the memory.
    static let most = 1200

    /// How long each of its pictures shows. nil: it's a still one.
    static func delays(_ source: CGImageSource) -> [Double]? {
        let n = CGImageSourceGetCount(source)
        guard n > 1 else { return nil }
        return (0..<min(n, most)).map { i in
            let p = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
            for (kind, whole, shown) in [(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime), (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime)] {
                guard let d = p?[kind] as? [CFString: Any], let s = (d[whole] as? Double).flatMap({ $0 > 0 ? $0 : nil }) ?? d[shown] as? Double else { continue }
                // As browsers do: a delay that can't be meant is a tenth of a second.
                return s < 0.011 ? 0.1 : s
            }
            return 0.1
        }
    }

    /// The film of it. nil: it doesn't move, or it isn't one.
    package static func film(of url: URL) async -> URL? {
        guard url.pathExtension.lowercased() == "gif", let source = CGImageSourceCreateWithURL(url as CFURL, nil), let delays = delays(source) else { return nil }
        let fm = FileManager.default, a = try? fm.attributesOfItem(atPath: url.path)
        let id = SHA256.hash(data: Data("1 \(url.path) \(a?[.size] ?? 0) \((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)".utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        guard let folder = fm.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("Free the Cam/GIFs", isDirectory: true) else { return nil }
        let file = folder.appendingPathComponent(id + ".mov")
        if fm.fileExists(atPath: file.path) { return file }
        let part = folder.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? fm.removeItem(at: part) }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try await write(source, delays, to: part)
            // Another one may have been as fast.
            if !fm.fileExists(atPath: file.path) { try fm.moveItem(at: part, to: file) }
            return file
        } catch { return nil }
    }

    private struct Broken: Error {}

    private static func write(_ source: CGImageSource, _ delays: [Double], to file: URL) async throws {
        guard let first = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Broken() }
        // An even size, which every film has to have. At least what the encoder takes.
        let k = min(1, 1920 / Double(max(first.width, first.height))), up = max(1, 128 / (Double(min(first.width, first.height)) * k))
        let w = max(2, Int((Double(first.width) * k * up / 2).rounded()) * 2), h = max(2, Int((Double(first.height) * k * up / 2).rounded()) * 2)
        let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        input.expectsMediaDataInRealTime = false
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Broken() }
        writer.startSession(atSourceTime: .zero)
        var at = 0.0
        for (i, d) in delays.enumerated() {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Broken() }
                try await Task.sleep(for: .milliseconds(5))
            }
            guard let image = CGImageSourceCreateImageAtIndex(source, i, nil), let pool = pixels.pixelBufferPool else { throw Broken() }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let buffer = made else { throw Broken() }
            CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
            CVPixelBufferLockBaseAddress(buffer, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.itur_709)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            c?.clear(CGRect(x: 0, y: 0, width: w, height: h))
            c?.interpolationQuality = .high
            c?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard c != nil, pixels.append(buffer, withPresentationTime: EditMedia.time(at)) else { throw writer.error ?? Broken() }
            at += d
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: EditMedia.time(at))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Broken() }
    }
}
