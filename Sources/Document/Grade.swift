import Foundation

/// Color. Only the camera's picture is changed, only while it plays and in exports, never the recording. Every slider is -1 to 1, and 0 changes nothing.
package struct Grade: Codable, Equatable {
    /// A look, made the way film and a print would make it: contrast, chroma, hues moved, denser saturated colors, a gentle split tone and a black lift, worked in scene light with skin kept natural. Its swatches only color its tile and the palette of an exported .cube.
    package enum Look: String, Codable, CaseIterable {
        case natural, golden, tealOrange, moody, film, pastel, earth, noir

        package var name: String {
            switch self {
            case .natural: return "Natural"
            case .golden: return "Golden hour"
            case .tealOrange: return "Teal and orange"
            case .moody: return "Moody blue"
            case .film: return "Film"
            case .pastel: return "Pastel"
            case .earth: return "Earth"
            case .noir: return "Noir"
            }
        }

        /// Five sRGB colors, 0 to 1, from dark to light.
        package var swatches: [[Double]] {
            switch self {
            case .natural: return [[0.10, 0.10, 0.11], [0.30, 0.29, 0.29], [0.55, 0.52, 0.50], [0.78, 0.74, 0.70], [0.95, 0.93, 0.90]]
            case .golden: return [[0.16, 0.10, 0.07], [0.40, 0.24, 0.13], [0.72, 0.46, 0.20], [0.93, 0.70, 0.37], [1.00, 0.92, 0.72]]
            case .tealOrange: return [[0.04, 0.14, 0.17], [0.10, 0.30, 0.34], [0.50, 0.45, 0.40], [0.86, 0.55, 0.30], [1.00, 0.80, 0.58]]
            case .moody: return [[0.05, 0.07, 0.13], [0.14, 0.20, 0.32], [0.34, 0.42, 0.54], [0.62, 0.68, 0.76], [0.88, 0.91, 0.95]]
            case .film: return [[0.12, 0.15, 0.16], [0.32, 0.34, 0.32], [0.58, 0.54, 0.46], [0.82, 0.74, 0.60], [0.96, 0.91, 0.80]]
            case .pastel: return [[0.52, 0.44, 0.56], [0.72, 0.62, 0.74], [0.88, 0.76, 0.80], [0.96, 0.86, 0.82], [1.00, 0.96, 0.92]]
            case .earth: return [[0.13, 0.10, 0.07], [0.30, 0.24, 0.15], [0.50, 0.42, 0.28], [0.70, 0.62, 0.45], [0.90, 0.84, 0.68]]
            case .noir: return [[0.02, 0.02, 0.02], [0.22, 0.22, 0.22], [0.50, 0.50, 0.50], [0.78, 0.78, 0.78], [0.97, 0.97, 0.97]]
            }
        }
    }

    package var look: Look?
    /// How much of the look, or of the LUT, 0 to 1.
    package var intensity = 1.0
    package var exposure = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0, warmth = 0.0, tint = 0.0, saturation = 0.0
    /// A LUT file's name, in the app's LUTs folder. It comes first, then the look and the sliders.
    package var lut: String?

    package init() {}

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ k: CodingKeys, _ other: Double = 0) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? other }
        look = try? c.decodeIfPresent(Look.self, forKey: .look)  // one from a newer version is none
        intensity = min(max(try number(.intensity, 1), 0), 1)
        exposure = try number(.exposure)
        contrast = try number(.contrast)
        highlights = try number(.highlights)
        shadows = try number(.shadows)
        warmth = try number(.warmth)
        tint = try number(.tint)
        saturation = try number(.saturation)
        lut = try c.decodeIfPresent(String.self, forKey: .lut)
    }

    /// Changes nothing.
    package var isNone: Bool {
        (intensity == 0 || (look == nil && lut == nil)) && [exposure, contrast, highlights, shadows, warmth, tint, saturation].allSatisfy { $0 == 0 }
    }

    /// One part's own color, in a recording's time.
    package struct Part: Codable, Equatable {
        package var range: Timeline.Range
        package var grade: Grade

        package init(range: Timeline.Range, grade: Grade) {
            self.range = range
            self.grade = grade
        }
    }
}

extension Timeline {
    /// The color at a moment of a recording, or nil when nothing is changed. A part's own color wins, whichever camera plays.
    package func color(_ file: String, at t: Double) -> Grade? {
        let g = gradeParts?[file]?.last { $0.range.contains(t) }?.grade ?? (camera(file, at: t) == 2 ? grade2 : grade)
        return g?.isNone == false ? g : nil
    }

    package var hasColor: Bool { grade?.isNone == false || grade2?.isNone == false || gradeParts?.values.contains { $0.contains { !$0.grade.isNone } } == true }
}
