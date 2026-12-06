import Foundation

/// One spoken word. Seconds in the recording.
package struct Word: Codable, Equatable {
    package var text: String
    package var start: Double, end: Double
    /// The cut it was recorded into. nil: the main recording.
    package var cut: UUID?
    package var middle: Double { (start + end) / 2 }

    package init(text: String, start: Double, end: Double, cut: UUID? = nil) {
        self.text = text
        self.start = start
        self.end = end
        self.cut = cut
    }
}
