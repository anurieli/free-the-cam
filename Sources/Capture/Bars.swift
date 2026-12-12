import CoreVideo

/// Black bands a camera puts at both ends of its frame when it is asked for a frame the other way up from how it is held.
/// An Osmo held sideways and asked for 1080x1920 sends its wide picture in the middle of a tall frame, black above and below.
package enum Bars {
    /// Lines checked along the frame's long side, and samples on each.
    static let lines = 32

    /// The share of the long side the picture fills, when black bands fill both ends and the picture inside is the other way up. nil: no bands.
    package static func inside(width: Int, height: Int, luma: (_ x: Int, _ y: Int) -> UInt8) -> Double? {
        guard width > 0, height > 0, width != height else { return nil }
        let tall = height > width, long = tall ? height : width, short = tall ? width : height
        // The brightest sample and the average of one line across the short side.
        func line(_ i: Int) -> (top: Int, mean: Int) {
            let at = (2 * i + 1) * long / (2 * lines)
            var top = 0, sum = 0
            for j in 0..<lines {
                let across = (2 * j + 1) * short / (2 * lines)
                let v = Int(tall ? luma(across, at) : luma(at, across))
                top = max(top, v)
                sum += v
            }
            return (top, sum / lines)
        }
        let all = (0..<lines).map(line)
        let black = all.map { $0.top < 24 }
        let lead = black.prefix { $0 }.count, trail = black.reversed().prefix { $0 }.count
        guard lead < lines, lead >= lines / 8, trail >= lines / 8, abs(lead - trail) <= 3 else { return nil }
        // Something to see between the bands, so a dark room is not taken for bands.
        guard all[lead..<(lines - trail)].contains(where: { $0.mean >= 40 }) else { return nil }
        let share = Double(lines - lead - trail) / Double(lines)
        // Only when the picture inside is the other way up: then the frame turned around holds all of it.
        return share * Double(long) < Double(short) ? share : nil
    }

    /// Of a camera frame, from its brightness plane.
    package static func inside(_ pixels: CVPixelBuffer) -> Double? {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard CVPixelBufferGetPlaneCount(pixels) > 0, let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
        let (w, h, row) = (CVPixelBufferGetWidthOfPlane(pixels, 0), CVPixelBufferGetHeightOfPlane(pixels, 0), CVPixelBufferGetBytesPerRowOfPlane(pixels, 0))
        return inside(width: w, height: h) { x, y in base.load(fromByteOffset: y * row + x, as: UInt8.self) }
    }
}
