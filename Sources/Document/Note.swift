import Foundation

/// Something written on the picture, for whoever edits the video later. It is never in an export's picture. New in 1.25.
package struct Note: Codable, Equatable, Identifiable {
    package enum Tag: String, Codable, CaseIterable { case photo, logo, headline, text, broll }

    package var id = UUID()
    package var text: String
    package var tag: Tag?
    /// In the recording's time, like blurs. nil: until the take ends.
    package var start: Double, end: Double?
    /// Shares of the frame, from its top left.
    package var x: Double, y: Double, width: Double, height: Double

    package init(_ text: String = "", tag: Tag? = nil, start: Double, end: Double? = nil, x: Double, y: Double, width: Double = 0.3, height: Double = 0.12) {
        self.text = text
        self.tag = tag
        self.start = start
        self.end = end
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}
