import Foundation

/// Something written on the picture, for whoever edits the video later. It is never in an export's picture. New in 1.26.
package struct Note: Codable, Equatable, Identifiable {
    /// What a note asks for, by its permanent id. The first five ids are in files since 1.26, the standard others since 1.30, and any the person adds since 1.32.
    /// What each is called and means is in `NoteKit`.
    package struct Tag: Hashable, RawRepresentable, CaseIterable, Sendable {
        package let rawValue: String

        package init?(rawValue: String) {
            guard !rawValue.isEmpty else { return nil }
            self.rawValue = rawValue
        }

        package init(_ id: String) { rawValue = id }

        package static let photo = Tag("photo"), screenshot = Tag("screenshot"), logo = Tag("logo"), graphic = Tag("graphic"), headline = Tag("headline")
        package static let text = Tag("text"), broll = Tag("broll"), sound = Tag("sound"), zoom = Tag("zoom"), transition = Tag("transition")

        /// The standard ones.
        package static let allCases = NoteKit.standardTags.map { Tag($0.id) }

        /// Version 1.28 fails to open a file with a tag it doesn't know, and loses the edit. So the newer ones are saved under another key, which it skips.
        package var isOld: Bool { [Self.photo, .logo, .headline, .text, .broll].contains(self) }
    }

    /// Where on the screen the picture goes. nil: whoever edits decides. Saved under `placement`, and left out when nil.
    package enum Placement: String, CaseIterable, Sendable {
        case full, beside, on

        /// What the person sees, and what an export says.
        package var name: String {
            switch self {
            case .full: "Full screen"
            case .beside: "Beside me"
            case .on: "On me"
            }
        }

        /// A plain sentence, for a tooltip and for whoever edits next.
        package var meaning: String {
            switch self {
            case .full: "The picture fills the whole screen for a moment."
            case .beside: "The picture sits next to me while I keep talking."
            case .on: "The picture sits on top of me, small, like a sticker."
            }
        }

        package static let youDecide = "You decide"
        package static let youDecideMeaning = "Leave it to whoever edits."

        /// An export's words for a note: nil is You decide.
        package static func words(_ p: Placement?) -> String { p?.name ?? youDecide }
        package static func meaning(_ p: Placement?) -> String { p?.meaning ?? youDecideMeaning }
    }

    package var id = UUID()
    package var text: String
    package var tag: Tag?
    /// A web address: the article or photo to show. nil: none. Saved under `link`, and left out when nil.
    package var link: String?
    package var placement: Placement?
    /// Which transition, on a Transition note. nil: the first one. Saved under `style`, and left out when nil. New in 1.85.
    package var transition: FilmTransition?
    /// In the recording's time, like blurs. nil: until the take ends.
    package var start: Double, end: Double?
    /// Shares of the frame, from its top left.
    package var x: Double, y: Double, width: Double, height: Double
    /// The person set its size by dragging. Then the box stays that size and longer words scroll in it. Saved under `sized`, and left out when false. New in 1.94.
    package var sized = false

    private enum Keys: String, CodingKey { case id, text, tag, newTag, link, placement, style, start, end, x, y, width, height, sized }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        // An id nobody knows is kept: it may be one the person added, or deleted.
        tag = (try? c.decodeIfPresent(String.self, forKey: .newTag)).flatMap { $0 }.flatMap(Tag.init) ?? (try? c.decodeIfPresent(String.self, forKey: .tag)).flatMap { $0 }.flatMap(Tag.init)
        link = (try? c.decodeIfPresent(String.self, forKey: .link)).flatMap { $0 }.flatMap { $0.isEmpty ? nil : $0 }
        // A placement a newer version made, which this one doesn't know, is none.
        placement = (try? c.decodeIfPresent(String.self, forKey: .placement)).flatMap { $0 }.flatMap(Placement.init(rawValue:))
        transition = (try? c.decodeIfPresent(String.self, forKey: .style)).flatMap { $0 }.flatMap(FilmTransition.init(rawValue:))
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decodeIfPresent(Double.self, forKey: .end)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
        sized = (try? c.decodeIfPresent(Bool.self, forKey: .sized)).flatMap { $0 } ?? false
    }

    package func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        if let tag { try c.encode(tag.rawValue, forKey: tag.isOld ? .tag : .newTag) }
        try c.encodeIfPresent(link, forKey: .link)
        try c.encodeIfPresent(placement?.rawValue, forKey: .placement)
        try c.encodeIfPresent(transition?.rawValue, forKey: .style)
        try c.encode(start, forKey: .start)
        try c.encodeIfPresent(end, forKey: .end)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        if sized { try c.encode(true, forKey: .sized) }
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

    /// Taller if the words need it, and still inside the frame. `height` is a share of the frame. One the person sized stays as it is.
    package mutating func fit(height needed: Double?) {
        guard let needed, !sized else { return }
        height = min(max(height, needed), 1)
        y = min(y, 1 - height)
    }

    /// Where another one is, and how big.
    package mutating func take(box n: Note) {
        (x, y, width, height, sized) = (n.x, n.y, n.width, n.height, n.sized)
    }

    /// A note typed while a take was recorded, once the take is `length` long. It still starts inside the take if Stop came right after it.
    package func inside(_ length: Double) -> Note {
        var n = self
        n.start = min(max(start, 0), max(0, length - 0.5))
        n.end = end.map { max(n.start, min($0, length)) }
        return n
    }

    /// A web address, as it will be saved: http or https, with a host. A bare "example.com/page" gets https. nil: it isn't one.
    package static func web(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 2000, !t.contains(where: \.isWhitespace) else { return nil }
        if !t.lowercased().hasPrefix("http://"), !t.lowercased().hasPrefix("https://") {
            guard !t.contains("://"), t.contains(".") else { return nil }
            t = "https://" + t
        }
        guard let url = URL(string: t), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, host.contains(".") || host == "localhost" else { return nil }
        return t
    }
}

extension Edit {
    /// Puts the notes typed while a take was recorded in its edit. One that is there already is left alone, so it can safely be done again.
    package static func keep(_ notes: [Note], in movie: URL, of take: Take) throws {
        guard !notes.isEmpty else { return }
        var edit = try Edit.load(for: movie)
        var timeline = edit.timeline ?? Timeline(marks: take.marks, splits: take.splits, removed: take.removed)
        let there = Set((timeline.notes ?? []).map(\.id)), new = notes.filter { !there.contains($0.id) }
        guard !new.isEmpty else { return }
        timeline.notes = (timeline.notes ?? []) + new.map { $0.inside(take.duration) }
        edit.timeline = timeline
        try edit.save(for: movie)
    }
}
