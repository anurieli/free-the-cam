import Foundation

/// Something written on the picture, for whoever edits the video later. It is never in an export's picture. New in 1.26.
package struct Note: Codable, Equatable, Identifiable {
    /// What a note asks for. The first five are in files since 1.26, the rest since 1.30.
    package enum Tag: String, CaseIterable {
        case photo, screenshot, logo, graphic, headline, text, broll, sound, zoom

        /// Version 1.28 fails to open a file with a tag it doesn't know, and loses the edit. So the newer ones are saved under another key, which it skips.
        package var isOld: Bool { [.photo, .logo, .headline, .text, .broll].contains(self) }
    }

    package var id = UUID()
    package var text: String
    package var tag: Tag?
    /// In the recording's time, like blurs. nil: until the take ends.
    package var start: Double, end: Double?
    /// Shares of the frame, from its top left.
    package var x: Double, y: Double, width: Double, height: Double

    private enum Keys: String, CodingKey { case id, text, tag, newTag, start, end, x, y, width, height }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        // A tag this version doesn't know is no tag, and the note stays.
        tag = (try? c.decodeIfPresent(String.self, forKey: .newTag)).flatMap { $0 }.flatMap(Tag.init) ?? (try? c.decodeIfPresent(String.self, forKey: .tag)).flatMap { $0 }.flatMap(Tag.init)
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decodeIfPresent(Double.self, forKey: .end)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
    }

    package func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        if let tag { try c.encode(tag.rawValue, forKey: tag.isOld ? .tag : .newTag) }
        try c.encode(start, forKey: .start)
        try c.encodeIfPresent(end, forKey: .end)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
    }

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

    /// Taller if the words need it, and still inside the frame. `height` is a share of the frame.
    package mutating func fit(height needed: Double?) {
        guard let needed else { return }
        height = min(max(height, needed), 1)
        y = min(y, 1 - height)
    }
}
