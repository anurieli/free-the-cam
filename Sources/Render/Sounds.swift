import Document
import Foundation

/// The person's own sound presets: a folder of small JSON files, one for each. The file name is the preset's name.
/// A name from saved data is never trusted to stay inside the folder.
package enum Sounds {
    /// Tests point this at a temporary folder.
    package static var folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Free the Cam/Sounds")

    /// Puts a file in the Trash. Tests swap it so nothing reaches the real Trash.
    package static var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    private static let largest = 64 << 10
    private static let ext = "json"
    /// Names a person's preset can't take: the built-in sounds, and "None".
    private static var reserved: [String] { Sound.builtIn.compactMap(\.name) + ["None"] }

    private static func url(_ name: String) -> URL? {
        LUTs.isSafe(name) ? folder.appendingPathComponent(name + "." + ext) : nil
    }

    private static func decode(_ data: Data) -> Sound? {
        data.count > 0 && data.count <= largest ? try? JSONDecoder().decode(Sound.self, from: data) : nil
    }

    /// The names of the presets that can be read, sorted.
    package static var names: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension.lowercased() == ext }
            .map { $0.deletingPathExtension().lastPathComponent }
            .filter { name in !reserved.contains { $0.caseInsensitiveCompare(name) == .orderedSame } && load(name) != nil }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// nil: missing, too big or not readable, which just means it isn't offered.
    package static func load(_ name: String) -> Sound? {
        guard let url = url(name), let data = try? Data(contentsOf: url), var sound = decode(data) else { return nil }
        sound.name = name
        return sound
    }

    /// Saves a preset under a name of its own. Never over a different file: the same sound reuses the name, otherwise a number is added.
    package static func save(_ sound: Sound, named: String) throws -> String {
        var plain = sound
        plain.name = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(plain), data.count <= largest else { throw RecorderError("That sound can't be saved.") }
        return try place(data, stem: named)
    }

    private static func place(_ data: Data, stem: String) throws -> String {
        let file = try LUTs.place(data, stem: stem, in: folder, ext: ext, fallback: "Sound", reserved: reserved)
        return String(file.dropLast(ext.count + 1))
    }

    package static func rename(_ name: String, to new: String) throws -> String {
        guard let from = url(name), let data = try? Data(contentsOf: from), decode(data) != nil else { throw RecorderError("That sound isn't there.") }
        let fm = FileManager.default
        let base = LUTs.clean(new, suffix: "." + ext, fallback: "Sound")
        // Only the case changes: it is the same file on a volume that ignores case, so move it (by a spare name) and never delete it.
        if base.lowercased() == name.lowercased(), !reserved.contains(where: { $0.caseInsensitiveCompare(base) == .orderedSame }) {
            guard base != name else { return name }
            let spare = folder.appendingPathComponent(UUID().uuidString + "." + ext)
            try fm.moveItem(at: from, to: spare)
            do { try fm.moveItem(at: spare, to: folder.appendingPathComponent(base + "." + ext)) } catch {
                try? fm.moveItem(at: spare, to: from)
                throw error
            }
            return base
        }
        let made = try place(data, stem: new)
        if made.lowercased() != name.lowercased() { try fm.removeItem(at: from) }
        return made
    }

    /// Moves the file to the Trash and returns its bytes, so the panel can put it back.
    package static func delete(_ name: String) throws -> Data {
        guard let file = url(name), let data = try? Data(contentsOf: file) else { throw RecorderError("That sound isn't there.") }
        do { try trash(file) } catch CocoaError.featureUnsupported {
            // A volume with no Trash: the only case where the file is removed outright.
            try FileManager.default.removeItem(at: file)
        }
        return data
    }

    package static func restore(_ data: Data, named: String) throws -> String {
        guard decode(data) != nil else { throw RecorderError("That sound can't be put back.") }
        return try place(data, stem: named)
    }

    /// How much of a recording is read for a preset: 20 minutes. A podcast episode of hours would not fit in memory,
    /// and the evenness is the middle of 60 s windows, so a longer stretch would not change it.
    package static let longest = 20.0 * 60

    /// A preset from a recording of a voice the person likes: its tone and how even it is. Only its first `longest` seconds are read.
    package static func fromRecording(_ url: URL) throws -> Sound {
        let rate = 48000.0
        let unreadable = RecorderError("That file has no sound Free the Cam can read.")
        guard let x = try? VoiceTone.read(url, rate: rate, seconds: longest), !x.isEmpty else { throw unreadable }
        let speech = VoiceTone.speechSeconds(x, rate: rate), whole = Double(x.count) / rate
        guard speech >= 30, speech >= whole * 0.4 else {
            throw RecorderError("That file has less than 30 seconds of clear talking, so there's nothing to match.")
        }
        guard let tone = VoiceTone.tone(x, rate: rate) else { throw unreadable }
        let evenness = VoiceTone.spread(x, rate: rate).map { VoiceTone.evenness(spread: $0) } ?? 0
        return Sound(name: url.deletingPathExtension().lastPathComponent, target: tone, evenness: evenness, loudness: -14, strength: 1)
    }
}
