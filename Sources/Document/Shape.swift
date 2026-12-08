import Foundation

/// A camera that changed shape while it was filmed, and a file that kept its first size. New in 1.31.
extension Timeline {
    /// From `from` on, in the camera file's own time, the frames in the file had this true shape. The file kept its size, so they are stretched.
    package struct ShapeFix: Codable, Equatable {
        /// In seconds of the recording's file. Not the edited video's time.
        package var from: Double
        /// nil: to the end of the file.
        package var to: Double?
        /// The true shape, width to height: 16 and 9, or 4 and 3. Anything that is not above zero is ignored.
        package var width: Double, height: Double

        package init(from: Double, to: Double? = nil, width: Double, height: Double) {
            self.from = from
            self.to = to
            self.width = width
            self.height = height
        }

        /// Half a frame, so a frame on the edge is on the right side of it.
        package static let slack = 0.002

        package var ratio: Double? { width > 0 && height > 0 && width.isFinite && height.isFinite ? width / height : nil }
        package func covers(_ t: Double) -> Bool { t >= from - Self.slack && t < (to ?? .infinity) - Self.slack }
    }

    /// The fix for a recording's file at a moment of that file, if there is a usable one.
    package func shapeFix(_ file: String, at t: Double) -> ShapeFix? { shapes?[file]?.last { $0.ratio != nil && $0.covers(t) } }

    /// From `t` of the file on, to its end. Replaces any other fix for that file.
    package mutating func fixShape(_ file: String, from t: Double, width: Double, height: Double) {
        var all = shapes ?? [:]
        all[file] = [ShapeFix(from: max(0, t), width: width, height: height)]
        shapes = all
    }

    package mutating func removeShapeFix(_ file: String) {
        var all = shapes ?? [:]
        all[file] = nil
        shapes = all.isEmpty ? nil : all
    }

    /// Frames further apart than this are a gap: the camera was switched.
    package static let frameGap = 0.4
    /// How far from a moment a gap still draws it in.
    package static let gapReach = 10.0

    /// Where the frames jump: the time of the last frame before, and of the first one after. A camera that switches can stutter, so jumps right after one are part of it.
    package static func gaps(in frames: [Double]) -> [(before: Double, after: Double)] {
        var out: [(before: Double, after: Double)] = [], last = -Double.infinity
        for (a, b) in zip(frames, frames.dropFirst()) where b - a > frameGap {
            if a - last > 1 { out.append((a, b)) }
            last = b
        }
        return out
    }

    /// `t`, or the first frame after the nearest gap within ten seconds of it.
    package static func snapped(_ t: Double, to gaps: [(before: Double, after: Double)]) -> Double {
        func away(_ g: (before: Double, after: Double)) -> Double { t < g.before ? g.before - t : t > g.after ? t - g.after : 0 }
        let near = gaps.filter { away($0) <= gapReach }
        guard let best = near.min(by: { (away($0), $0.after) < (away($1), $1.after) }) else { return t }
        return best.after
    }
}
