import Document
import Editing
import Foundation
import Interop

/// Everything Claude is told when it makes overlays. The page before a job shows it, and the job is sent the same one, so they can't differ.
struct OverlayBrief: Equatable, Identifiable {
    struct Item: Equatable, Identifiable {
        /// Why Claude doesn't get it.
        enum Skip: String { case empty = "Nothing written on it", cut = "In a part you cut" }

        let id: UUID
        let tag: Note.Tag?
        let tagName: String?
        /// What the tag asks for, in the person's words.
        let meaning: String
        let text: String
        let link: String?
        let placement: Note.Placement?
        /// In the recording, which is what layers are saved in, so later cuts don't move them.
        let start: Double, end: Double
        /// Where the note is on the picture, in words.
        let place: String
        let skip: Skip?

        var times: String { String(format: "%.1f to %.1f seconds", start, end) }
        /// Without the numbers.
        var shortPlace: String { place.components(separatedBy: " (").first ?? place }

        fileprivate var line: String {
            var out = "- \(times): \(text.isEmpty ? "(no words, go by the tag or link)" : text)"
            if let tagName { out += "\n  Tag: \(tagName)\(meaning.isEmpty ? "" : ". \(meaning)")" }
            if let link { out += "\n  Link: \(link)" }
            if let placement { out += "\n  Show it: \(placement.name). \(placement.meaning)" }
            return out + "\n  Where the note is: \(place)\n  Note id: \(id.uuidString)"
        }
    }

    let id = UUID()
    let take: URL
    /// Every note, in order, also the ones that are skipped.
    let items: [Item]
    /// For the whole video. Empty if the person wrote none.
    let whole: String

    init(_ t: Timeline, take: URL, kit: NoteKit = .standard, length: Double, files: Set<String> = []) {
        self.take = take
        // As exports say it: an untouched template is nobody's words.
        whole = kit.exportedGeneral(t)
        let kept = Set(t.placedNotes(in: length, files: files).map(\.note.id))
        items = (t.notes ?? []).sorted { $0.start < $1.start }.map { n in
            let text = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = max(0, n.start)
            return Item(id: n.id, tag: n.tag, tagName: n.tag.map { kit.name($0.rawValue) }, meaning: n.tag.map { kit.meaning($0.rawValue) } ?? "",
                        text: text, link: n.link, placement: n.placement, start: start, end: max(min(n.end ?? length, length), start), place: FinishedPackage.place(n),
                        skip: text.isEmpty && n.tag == nil && n.link == nil ? .empty : kept.contains(n.id) ? nil : .cut)
        }
    }

    var sent: [Item] { items.filter { $0.skip == nil } }
    var isEmpty: Bool { sent.isEmpty && whole.isEmpty }

    /// What the job is asked.
    var sentence: String {
        var out = "Add overlays to this take\(sent.isEmpty ? "" : ", as my notes ask")."
        out += "\n\nMake only what is asked for below, and nothing else. Lay each caption, zoom, picture, graphic, clip and sound on the take with set_layers, so I can move and change each one. Don't make a finished video. My cuts and timing stay as they are."
        out += " If there are files with my instructions and lessons, read them first: they say how things should look and sound, not what else to add. Where they say to make a video or to save somewhere else, lay it on the take instead."
        if !sent.isEmpty {
            out += "\n\nMy notes, with when each one shows in the recording:\n" + sent.map(\.line).joined(separator: "\n")
            out += "\n\nOn every layer, put the id of the note it is for, as note. OpenCam then takes that note off the picture. Leave the id out if you couldn't do all the note asks, so it stays, and tell me what is missing."
            if sent.count < items.count { out += "\nget_notes may list more. Leave those: they are empty, or in a part I cut." }
        }
        if !whole.isEmpty { out += "\n\nFor the whole video:\n\(whole)" }
        return out
    }
}
