import Foundation

/// Color. Only the camera's picture is changed, only while it plays and in exports, never the recording. Every slider is -1 to 1, and 0 changes nothing.
package struct Grade: Codable, Equatable {
    package enum Look: String, Codable, CaseIterable { case natural, warm, cool, punchy, film, mono }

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
