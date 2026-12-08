import Document
import Foundation

package extension Timeline {
    /// The longest a note's words can be.
    static let longestNote = 300

    /// Each note with its times in the edited video, by start. A note that is cut away whole is left out.
    /// `minimum`: an export shows a shorter note this many seconds, never past the end of the video. The note itself is not changed.
    func placedNotes(in length: Double, files: Set<String> = [], minimum: Double = 0) -> [(note: Note, start: Double, end: Double)] {
        let pieces = pieces(in: length, files: files)
        let total = pieces.reduce(0) { $0 + $1.length }
        return (notes ?? []).compactMap { n -> (note: Note, start: Double, end: Double)? in
            let from = max(0, n.start), to = min(length, max(from, n.end ?? length))
            guard to > from else { return nil }
            let a = Self.output(from, pieces), b = Self.output(to, pieces, atEnd: true)
            guard b - a > 0.001 else { return nil }
            return (n, a, minimum > 0 ? max(b, min(a + minimum, max(total, b))) : b)
        }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    mutating func addNote(_ note: Note) {
        notes = (notes ?? []) + [note]
    }

    mutating func removeNote(_ id: UUID) {
        notes?.removeAll { $0.id == id }
        if notes?.isEmpty == true { notes = nil }
    }
}
