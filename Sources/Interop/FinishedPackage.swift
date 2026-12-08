import Document
import Editing
import Foundation
import Render

/// A folder with the finished video, and what an agent needs to add to it: the notes and what is said, in the finished video's time.
package struct FinishedPackage {
    /// transcript.json. Only the words that still play.
    package struct WordList: Codable, Equatable {
        package struct Item: Codable, Equatable {
            var text: String
            var start: Double, end: Double
        }

        var schema = "freethecam.transcript/1"
        var take: String
        var words: [Item]
    }

    package var name: String, title: String
    /// The title the person gave the take, for the folder's name. nil: none.
    package var fileTitle: String?
    package var timeline: Timeline
    package var pieces: [Timeline.Piece]
    /// Everything said, in the order it plays. nil: no transcript.
    package var words: [Word]?
    package var notes: [(note: Note, start: Double, end: Double)]
    /// About editing the whole video. "" when there is none.
    package var general: String
    /// The tags' names and meanings now.
    package var kit: NoteKit

    package init(name: String, title: String, timeline: Timeline, pieces: [Timeline.Piece], words: [Word]?, notes: [(note: Note, start: Double, end: Double)], general: String = "", kit: NoteKit = .standard, fileTitle: String? = nil) {
        self.general = general
        self.kit = kit
        self.fileTitle = fileTitle
        self.name = name
        self.title = title
        self.timeline = timeline
        self.pieces = pieces
        self.words = words
        self.notes = notes
    }

    // MARK: What is in it

    /// The words that play, with their times in the finished video, in the order they play.
    package var spoken: [WordList.Item] {
        func r(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }
        let played = (words ?? []).filter { !timeline.isCut($0) }.map { w -> (at: Double, item: WordList.Item) in
            let start = timeline.output(of: w, pieces)
            return (start, .init(text: w.text, start: r(start), end: r(start + max(0, w.end - w.start))))
        }
        return played.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element.item)
    }

    /// A time on each line, at the end of a sentence, a pause, or a long run of words.
    package static func readable(_ words: [WordList.Item]) -> String {
        var lines: [String] = [], line = "", from = 0.0, count = 0, last: WordList.Item?
        func flush() {
            guard !line.isEmpty else { return }
            let s = Int(from)
            lines.append(String(format: "%02d:%02d  ", s / 60, s % 60) + line)
            line = ""
            count = 0
        }
        for w in words {
            if let l = last, w.start - l.end > 0.8 || count >= 30 || ".?!".contains(l.text.last ?? " ") { flush() }
            if line.isEmpty { from = w.start } else { line += " " }
            line += w.text
            count += 1
            last = w
        }
        flush()
        return lines.isEmpty ? "" : lines.joined(separator: "\n\n") + "\n"
    }

    /// Where on the picture, in words.
    static func place(_ n: Note) -> String {
        func part(_ c: Double, _ low: String, _ middle: String, _ high: String) -> String { c < 1.0 / 3 ? low : c > 2.0 / 3 ? high : middle }
        let across = part(n.x + n.width / 2, "left", "middle", "right"), down = part(n.y + n.height / 2, "top", "middle", "bottom")
        let where_ = across == "middle" && down == "middle" ? "middle" : [down == "middle" ? nil : down, across == "middle" ? nil : across].compactMap { $0 }.joined(separator: " ")
        func r(_ x: Double) -> String { String(format: "%.2f", x) }
        return "\(where_) (x \(r(n.x)), y \(r(n.y)), width \(r(n.width)), height \(r(n.height)), as shares of the frame from its top left)"
    }

    /// One row for each note, with the times of the finished video.
    static func notesText(title: String, _ notes: [(note: Note, start: Double, end: Double)], general: String = "", kit: NoteKit = .standard) -> String {
        func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ") }
        func clock(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t) / 60, t - Double(Int(t) / 60 * 60)) }
        // The shot list is the shared one, so whatever it says to everyone who edits is said here too.
        var out = RawPackage.shotList(title: title, notes, general: general, kit: kit)
        if notes.isEmpty { return out }
        out += "\n## Where each note goes\n\nTimes are in this finished video, in minutes:seconds.\n\n| From | To | Tag | Note | Where on the picture |\n|---|---|---|---|---|\n"
        for n in notes { out += "| \(clock(n.start)) | \(clock(n.end)) | \(n.note.tag.map { cell(kit.name($0.rawValue)) } ?? "") | \(cell(n.note.text)) | \(place(n.note)) |\n" }
        return out
    }

    /// notes.md. nil: there are none.
    package var notesFile: String? {
        notes.isEmpty && general.isEmpty ? nil : Self.notesText(title: title, notes, general: general, kit: kit)
    }

    // MARK: Writing

    /// The next name nobody has used.
    static func folder(_ name: String, title: String?, in place: URL) -> URL {
        var n = ExportName.next("\(name)_for-claude_v", in: place)
        while true {
            let url = place.appendingPathComponent("\(name)_for-claude_v\(n)\(ExportName.suffix(title, take: name))", isDirectory: true)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }

    /// A hidden folder for the video to be made in. It becomes the package, or is thrown away.
    package static func makeWork(in place: URL) throws -> URL {
        let work = place.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        return work
    }

    /// What was made for nothing: only ever a folder made by `makeWork`.
    package static func discard(_ work: URL) {
        guard work.lastPathComponent.hasPrefix(".") else { return }
        try? FileManager.default.removeItem(at: work)
    }

    /// Adds the notes and the words to `work`, which has the video in it, and gives it its name. A folder that is there is never touched.
    package func finish(_ work: URL, in place: URL) throws -> URL {
        let fm = FileManager.default
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            if let text = notesFile {
                try encoder.encode(RawPackage.noteList(take: name, notes, general: general, kit: kit)).write(to: work.appendingPathComponent("notes.json"))
                try Data(text.utf8).write(to: work.appendingPathComponent("notes.md"))
            }
            let said = spoken
            if !said.isEmpty {
                try encoder.encode(WordList(take: name, words: said)).write(to: work.appendingPathComponent("transcript.json"))
                try Data(Self.readable(said).utf8).write(to: work.appendingPathComponent("transcript.txt"))
            }
            let target = Self.folder(name, title: fileTitle, in: place)
            try fm.moveItem(at: work, to: target)  // refuses a name that is taken
            return target
        } catch {
            Self.discard(work)
            throw error
        }
    }
}

extension EditMedia {
    /// The finished video's notes and words, to go with it.
    package func finished(_ t: Timeline, name: String, title: String, fileTitle: String? = nil, words: [Word]?, kit: NoteKit = .standard) -> FinishedPackage {
        FinishedPackage(name: name, title: title, timeline: t, pieces: pieces(t), words: words, notes: t.placedNotes(in: length, files: Set(fills.keys)), general: kit.exportedGeneral(t), kit: kit, fileTitle: fileTitle)
    }
}
