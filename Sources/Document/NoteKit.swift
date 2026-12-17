import Foundation

/// What a note asks for. Its id is permanent: notes store the id, so renaming a tag changes only what is shown.
package struct NoteTag: Codable, Equatable, Hashable, Identifiable, Sendable {
    package var id: String
    package var name: String
    /// A plain sentence, for a tooltip and for whoever edits next.
    package var meaning: String
    /// "RRGGBB", dark enough for white words on it.
    package var color: String
    /// An SF Symbol name.
    package var symbol: String

    package init(id: String, name: String, meaning: String, color: String, symbol: String = "tag") {
        self.id = id
        self.name = name
        self.meaning = meaning
        self.color = color
        self.symbol = symbol
    }
}

/// The person's tags for notes, and the skeleton for a take's general notes. Saved in the app's settings, as one value.
/// New in 1.33.
package struct NoteKit: Codable, Equatable, Sendable {
    /// In order, as shown.
    package var tags: [NoteTag]
    /// Deleted, and kept out of sight, so a note that still has one keeps its last known name.
    package var retired: [NoteTag] = []
    /// nil: the starter, untouched. It counts as nothing, and is never exported.
    package var template: String?
    /// In seconds. An export shows a shorter note this long, never past the video's end. The note itself is never changed. 0: off.
    package var minimumNoteLength: Double = NoteKit.defaultMinimum

    /// "2 s", "1.5 s".
    package var minimumText: String {
        let m = minimumNoteLength
        return (m == m.rounded() ? String(Int(m)) : String(format: "%.1f", m)) + " s"
    }

    package static let defaultMinimum = 2.0
    package static let longestMinimum = 10.0

    package static let defaults = "noteKit"

    package static let starter = "Style:\n\nCaptions:\n\nMusic:\n\nB-roll:\n\nAlways:\n\nNever:\n\n"

    /// The ids that notes stored before tags could be edited.
    package static let standardTags: [NoteTag] = [
        .init(id: "photo", name: "Photo", meaning: "Put a photo here.", color: "008089", symbol: "photo"),
        .init(id: "screenshot", name: "Screenshot", meaning: "Show a web page, article or app.", color: "2666D9", symbol: "macwindow"),
        .init(id: "logo", name: "Logo", meaning: "Show a logo here.", color: "CC6600", symbol: "seal"),
        .init(id: "graphic", name: "Graphic", meaning: "Show a drawing, chart or animation here.", color: "8C4DCC", symbol: "chart.bar"),
        .init(id: "headline", name: "Headline", meaning: "Big words on the screen.", color: "D93373", symbol: "textformat.size"),
        .init(id: "text", name: "Text", meaning: "Smaller words on the screen, such as a name or a caption.", color: "666673", symbol: "text.alignleft"),
        .init(id: "broll", name: "B-roll", meaning: "Show other video here while you keep talking.", color: "4D4DCC", symbol: "film"),
        .init(id: "sound", name: "Sound", meaning: "Add music or a sound effect here.", color: "268C40", symbol: "music.note"),
        .init(id: "zoom", name: "Zoom", meaning: "Move in on something.", color: "996633", symbol: "plus.magnifyingglass"),
        .init(id: "transition", name: "Transition", meaning: "Reveal the whole film here. OpenCam draws it itself, for as long as the note is.", color: "7A1F5C", symbol: "rectangle.split.1x2"),
    ]

    /// Standard tags that came after people had saved their own list.
    private static let later: Set<String> = ["transition"]

    /// A list saved before a standard tag was there gets it, at the end. One the person deleted is in `retired`, and stays away.
    mutating func addNew() {
        for tag in Self.standardTags where Self.later.contains(tag.id) && self.tag(tag.id) == nil { tags.append(tag) }
    }

    /// For tags the person adds, one after another.
    package static let palette = ["B3261E", "0B7A75", "5B4BC4", "A15C00", "2E7D32", "AD1457", "37474F", "1565C0"]

    package static let standard = NoteKit(tags: standardTags)

    package init(tags: [NoteTag] = NoteKit.standardTags, retired: [NoteTag] = [], template: String? = nil, minimumNoteLength: Double = NoteKit.defaultMinimum) {
        self.tags = tags
        self.retired = retired
        self.template = template
        self.minimumNoteLength = minimumNoteLength
    }

    private enum Keys: String, CodingKey { case tags, retired, template, minimumNoteLength }

    /// Settings saved before this was added have no `minimumNoteLength`, and decode with the default.
    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        tags = try c.decode([NoteTag].self, forKey: .tags)
        retired = try c.decodeIfPresent([NoteTag].self, forKey: .retired) ?? []
        template = try c.decodeIfPresent(String.self, forKey: .template)
        let m = (try? c.decodeIfPresent(Double.self, forKey: .minimumNoteLength)).flatMap { $0 } ?? Self.defaultMinimum
        minimumNoteLength = m.isFinite ? min(max(m, 0), Self.longestMinimum) : Self.defaultMinimum
    }

    /// Left out while it is the default, so settings stay as they were.
    package func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(tags, forKey: .tags)
        try c.encode(retired, forKey: .retired)
        try c.encodeIfPresent(template, forKey: .template)
        if minimumNoteLength != Self.defaultMinimum { try c.encode(minimumNoteLength, forKey: .minimumNoteLength) }
    }

    // MARK: Reading tags

    /// Also one that was deleted.
    package func tag(_ id: String) -> NoteTag? { tags.first { $0.id == id } ?? retired.first { $0.id == id } }

    /// What to show for an id. An id nothing knows shows as it is.
    package func name(_ id: String) -> String {
        let name = tag(id)?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? id : name
    }

    package func meaning(_ id: String) -> String { tag(id)?.meaning ?? "" }

    /// The tags the notes use, in the list's order, then deleted ones. Only those that are known.
    package func used(by ids: [String]) -> [NoteTag] {
        let set = Set(ids)
        return (tags + retired).filter { set.contains($0.id) }
    }

    // MARK: Changing tags

    /// A tag nobody has used, with a color and icon to start with.
    @discardableResult package mutating func addTag(name: String = "New tag", meaning: String = "") -> NoteTag {
        let base = String(name.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }).split(separator: "-").joined(separator: "-")
        var id = base.isEmpty ? "tag" : base, n = 2
        let taken = Set((tags + retired).map(\.id) + Self.standardTags.map(\.id))
        while taken.contains(id) {
            id = "\(base.isEmpty ? "tag" : base)-\(n)"
            n += 1
        }
        let tag = NoteTag(id: id, name: name, meaning: meaning, color: Self.palette[(tags.count + retired.count) % Self.palette.count])
        tags.append(tag)
        return tag
    }

    /// Hidden, and kept, so notes that have it keep its name.
    package mutating func deleteTag(_ id: String) {
        guard let i = tags.firstIndex(where: { $0.id == id }) else { return }
        retired.removeAll { $0.id == id }
        retired.append(tags.remove(at: i))
    }

    package mutating func moveTag(from: Int, to: Int) {
        guard tags.indices.contains(from), to >= 0, to < tags.count else { return }
        tags.insert(tags.remove(at: from), at: to)
    }

    /// The standard tags again, with their own words. The others are hidden, not lost.
    package mutating func resetTags() {
        let keep = Set(Self.standardTags.map(\.id))
        retired = (retired + tags).filter { !keep.contains($0.id) }
        var seen: Set<String> = []
        retired = retired.filter { seen.insert($0.id).inserted }
        tags = Self.standardTags
    }

    // MARK: General notes

    /// What the template says, also when it is the starter.
    package var templateText: String { template ?? Self.starter }

    /// The starter, as it was. Nothing in it is the person's.
    package var templateIsStarter: Bool { template == nil || template == Self.starter }

    /// What a take's general notes say: its own, or the template's. An own empty text is none.
    package func generalText(_ own: String?) -> String { own ?? templateText }

    /// What an export says: the same, but without an untouched starter, and nothing for blank words.
    package func exportedGeneral(_ own: String?) -> String {
        if own == nil, templateIsStarter { return "" }
        return generalText(own).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package func exportedGeneral(_ t: Timeline) -> String { exportedGeneral(t.generalNotes) }

    // MARK: Saved

    package static func load(_ store: UserDefaults) -> NoteKit {
        guard let data = store.data(forKey: defaults), var kit = try? JSONDecoder().decode(NoteKit.self, from: data) else { return .standard }
        kit.addNew()
        return kit
    }

    package func save(to store: UserDefaults) {
        if self == .standard { return store.removeObject(forKey: Self.defaults) }
        if let data = try? JSONEncoder().encode(self) { store.set(data, forKey: Self.defaults) }
    }
}
