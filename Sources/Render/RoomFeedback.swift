import Document
import Foundation

/// What he says is off with a room, kept on this Mac with the room's own files, so whoever fixes how rooms are made later can see what he saw.
/// One new folder for each, never written over. Nothing is sent anywhere. See Room feedback in docs/FORMAT.md.
package enum RoomFeedback {
    /// Beside the saved rooms. Tests point this at a temporary folder.
    package static var folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Free the Cam/Room feedback")

    package static let empty = "Write what is off first."
    package static let gone = "That expansion isn't saved any more."

    /// `feedback.json`.
    package struct Note: Codable, Equatable {
        package static let schema = "freethecam.roomfeedback/1"

        /// The room it is about, as it was saved.
        package struct About: Codable, Equatable {
            package var id: UUID
            package var name: String
            package var size: RoomSize
            package var words: String
            package var model: String
            /// The camera size the room was made from.
            package var camera: Room.Pixels
        }

        package var schema: String
        /// His words.
        package var note: String
        package var date: Date
        /// The take's movie file name, if known.
        package var take: String?
        /// The playhead, in recording seconds, if known.
        package var time: Double?
        package var room: About
        /// What KIE would be told for this room when he wrote this: his own prompt if he set one, else the app's.
        package var prompt: String
        /// The app's version, if it has one.
        package var app: String?
    }

    package struct Saved: Equatable {
        package var note: Note
        package let folder: URL
    }

    /// Writes one new folder, `<yyyy-MM-dd HH.mm.ss> <room name>` on this Mac's clock, with a number if it is taken: `feedback.json`, and copies of the room's files as they are on disk
    /// (`room.png`, `frame.jpg` from its `reference.jpg`, `desk.png`, `matte.png` and `room.json`, each only if the room has it). Nothing is encoded again.
    /// An empty note is refused. A write that fails throws and leaves no half folder. The saved room is only read.
    package static func save(_ note: String, about saved: Rooms.Saved, prompt: String, take: String?, time: Double?, app: String?, date: Date = Date()) throws -> Saved {
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty { throw RecorderError(empty) }
        let fm = FileManager.default
        guard fm.fileExists(atPath: saved.image.path) else { throw RecorderError(gone) }
        let room = saved.room
        let file = Note(schema: Note.schema, note: words, date: date, take: take, time: time,
                        room: .init(id: room.id, name: room.name, size: room.size, words: room.words, model: room.model, camera: room.camera), prompt: prompt, app: app)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dir = try newFolder(stamp.string(from: date) + " " + plain(room.name))
        do {
            let copies: [(from: URL, name: String)] = [
                (saved.image, "room"), (saved.reference, "frame"), (saved.folder.appendingPathComponent("desk.png"), "desk"),
                (saved.folder.appendingPathComponent("matte.png"), "matte"), (saved.folder.appendingPathComponent("room.json"), "room"),
            ]
            for copy in copies where fm.fileExists(atPath: copy.from.path) {
                try fm.copyItem(at: copy.from, to: dir.appendingPathComponent(copy.name).appendingPathExtension(copy.from.pathExtension))
            }
            try encoder.encode(file).write(to: dir.appendingPathComponent("feedback.json"), options: .atomic)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        return Saved(note: file, folder: dir)
    }

    /// Everything he reported, newest first, each with its folder. A folder without a readable `feedback.json` is skipped.
    package static func all() -> [Saved] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let found = folders.compactMap { dir -> Saved? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("feedback.json")), let note = try? decoder.decode(Note.self, from: data) else { return nil }
            return Saved(note: note, folder: dir)
        }
        // The same moment: the folder with the higher number was written later.
        return found.sorted { a, b in
            a.note.date != b.note.date ? a.note.date > b.note.date : a.folder.lastPathComponent.localizedStandardCompare(b.folder.lastPathComponent) == .orderedDescending
        }
    }

    // MARK: Names

    /// A folder of that name made now, or the name with " 2", " 3" when it is taken. Never one that was there.
    private static func newFolder(_ name: String) throws -> URL {
        let fm = FileManager.default
        var n = 1
        while true {
            let dir = folder.appendingPathComponent(n == 1 ? name : "\(name) \(n)")
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: false)
                return dir
            } catch where fm.fileExists(atPath: dir.path) && n < 10_000 {
                n += 1
            }
        }
    }

    /// A room's name as part of a folder's name: no slash or colon, nothing a line can't show, no more than 80 letters. It is never read back as a path.
    private static func plain(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let clean = String(name.unicodeScalars.map { bad.contains($0) ? "-" : Character($0) }).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "Expansion" : String(clean.prefix(80))
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    // MARK: The file

    /// Dates are ISO 8601 with parts of a second, so two notes in one second keep their order.
    private static func iso(fraction: Bool) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = fraction ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, to in
            var value = to.singleValueContainer()
            try value.encode(iso(fraction: true).string(from: date))
        }
        return encoder
    }

    /// Reads `feedback.json`. A date with or without parts of a second.
    package static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { from in
            let value = try from.singleValueContainer(), text = try value.decode(String.self)
            guard let date = iso(fraction: true).date(from: text) ?? iso(fraction: false).date(from: text) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Not an ISO 8601 date: \(text)")
            }
            return date
        }
        return decoder
    }
}
