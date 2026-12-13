import CoreGraphics
import Document
import Foundation
import ImageIO

/// The rooms saved on disk: one folder each, named by the room's id, so a rename never moves anything. See Rooms in docs/FORMAT.md.
package enum Rooms {
    /// Tests point this at a temporary folder.
    package static var folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Free the Cam/Rooms")

    /// How a folder goes to the Trash. Tests replace it so nothing lands in the real Trash.
    package static var trashItem: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    package struct Saved: Identifiable, Equatable {
        package var room: Room
        package let folder: URL
        package var id: UUID { room.id }
        package var image: URL { folder.appendingPathComponent("room.png") }
        /// nil when the room has no desk layer.
        package var desk: URL? {
            let url = folder.appendingPathComponent("desk.png")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        package var reference: URL { folder.appendingPathComponent("reference.jpg") }
        /// Where the camera's picture shows over the room (`RoomCanvas.matte`). nil for a room made before there was one: the camera fades at its own edges.
        package var matte: URL? {
            let url = folder.appendingPathComponent("matte.png")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    /// Newest first. A folder without a readable `room.json` and `room.png` is skipped.
    package static func all() -> [Saved] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return folders.compactMap(read).sorted { $0.room.made > $1.room.made }
    }

    package static func find(_ id: UUID) -> Saved? {
        read(folder.appendingPathComponent(id.uuidString))
    }

    /// Writes a new room folder named by `room.id`. Never writes into a folder that exists.
    package static func save(_ room: Room, image: CGImage, desk: CGImage?, matte: CGImage? = nil, reference: CGImage) throws -> Saved {
        let fm = FileManager.default
        let dir = folder.appendingPathComponent(room.id.uuidString)
        if fm.fileExists(atPath: dir.path) { throw RecorderError("That expansion is already saved.") }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        var saved = Saved(room: room, folder: dir)
        do {
            saved.room.name = uniqueName(room.name, among: all().map(\.room.name))
            try write(image, as: "public.png", to: saved.image)
            if let desk { try write(desk, as: "public.png", to: dir.appendingPathComponent("desk.png")) }
            if let matte { try write(matte, as: "public.png", to: dir.appendingPathComponent("matte.png")) }
            try write(reference, as: "public.jpeg", to: saved.reference, quality: 0.9)
            try encode(saved.room).write(to: dir.appendingPathComponent("room.json"), options: .atomic)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        return saved
    }

    /// Changes only `name` in `room.json`. The name is trimmed and made unique among the other rooms.
    package static func rename(_ id: UUID, to name: String) throws -> Room {
        let wish = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if wish.isEmpty { throw RecorderError("An expansion needs a name.") }
        guard var saved = find(id) else { throw RecorderError("That expansion isn't saved any more.") }
        saved.room.name = uniqueName(wish, among: all().filter { $0.id != id }.map(\.room.name))
        try encode(saved.room).write(to: saved.folder.appendingPathComponent("room.json"), options: .atomic)
        return saved.room
    }

    /// To the macOS Trash, so it can be put back.
    package static func trash(_ id: UUID) throws {
        guard let saved = find(id) else { throw RecorderError("That expansion isn't saved any more.") }
        try trashItem(saved.folder)
    }

    /// "Office" stays "Office" if free, else "Office 2", "Office 3". Case does not tell names apart.
    package static func uniqueName(_ wish: String, among: [String]) -> String {
        let base = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = Set(among.map { $0.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    package static func image(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func read(_ dir: URL) -> Saved? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("room.json")),
              let room = try? decoder.decode(Room.self, from: data),
              FileManager.default.fileExists(atPath: dir.appendingPathComponent("room.png").path) else { return nil }
        return Saved(room: room, folder: dir)
    }

    private static func encode(_ room: Room) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(room)
    }

    private static func write(_ image: CGImage, as type: String, to url: URL, quality: Double? = nil) throws {
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else { throw RecorderError("Couldn't write \(url.lastPathComponent).") }
        let options: [CFString: Any]? = quality.map { [kCGImageDestinationLossyCompressionQuality: $0] }
        CGImageDestinationAddImage(out, image, options as CFDictionary?)
        guard CGImageDestinationFinalize(out) else { throw RecorderError("Couldn't write \(url.lastPathComponent).") }
    }
}
