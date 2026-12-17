import Foundation

/// Someone else in the take. Their voice is a track of its own, beside the take's mic. Their picture is the shared screen's card (a call), or a file of their own.
/// Kept in the take's timeline, so changing one can be undone. New in 1.81.
package struct Guest: Codable, Equatable, Identifiable {
    /// Also in the layouts: the card `guest:<id>`, for a guest with a picture of their own.
    package var id: String
    package var name: String
    /// The files with their voice, for each recording. Their time is the recording's time plus `offset`.
    package var voices: [String: [Timeline.Picture]]
    /// The files with their picture, the same way. nil: they are on the shared screen.
    package var pictures: [String: [Timeline.Picture]]?
    /// nil: 1.
    package var volume: Double?
    /// Their whole voice is off.
    package var muted: Bool?
    /// Where only their voice is silent, in the take's time.
    package var quiet: [Timeline.Range]?
    /// Remove noise, and how the voice sounds. The sound needs Remove noise, as for yours.
    package var clean: Bool?
    package var sound: Sound?

    package static let unnamed = "Guest"
    package static let loudest = 2.0

    package init(id: String = UUID().uuidString, name: String = unnamed, voices: [String: [Timeline.Picture]] = [:], pictures: [String: [Timeline.Picture]]? = nil) {
        self.id = id
        self.name = name
        self.voices = voices
        self.pictures = pictures
    }

    /// How loud they play, never outside what can be picked.
    package var gain: Double { volume.map { $0.isFinite ? min(max($0, 0), Self.loudest) : 1 } ?? 1 }
    package var files: [String] { (Array(voices.values) + Array((pictures ?? [:]).values)).flatMap { $0 }.map(\.file) }
    package var card: CardSource? { pictures?.values.contains { !$0.isEmpty } == true ? .guest(id) : nil }

    /// Beside the take's movie, for the voice of a call: `<take>.guest-1.WAV`.
    package static func voiceURL(for movie: URL, _ n: Int = 1) -> URL { movie.deletingPathExtension().appendingPathExtension("guest-\(n).WAV") }

    /// The ones there are, in order.
    package static func voiceURLs(for movie: URL) -> [URL] {
        var out: [URL] = []
        while true {
            let next = voiceURL(for: movie, out.count + 1)
            guard FileManager.default.fileExists(atPath: next.path) else { return out }
            out.append(next)
        }
    }
}

extension Timeline {
    package var guestFiles: [String] { (guests ?? []).flatMap(\.files) }

    package func guest(_ id: String) -> Guest? { guests?.first { $0.id == id } }

    package mutating func changeGuest(_ id: String, _ body: (inout Guest) -> Void) {
        guard let i = guests?.firstIndex(where: { $0.id == id }) else { return }
        body(&guests![i])
    }

    /// The guest on the shared screen gets what a call recorded for `movie`. A take that has one keeps it, with the new recording added.
    package mutating func addCall(_ voice: String, for movie: String, length: Double) {
        let one = Picture(file: voice, offset: 0, length: length)
        var all = guests ?? []
        if let i = all.firstIndex(where: { $0.pictures == nil }) { all[i].voices[movie] = [one] } else { all.append(Guest(voices: [movie: [one]])) }
        guests = all
    }
}

extension Guest {
    /// On a take that has just been recorded: the sound of the call, if any was. true: there is a guest now.
    @discardableResult package static func attach(to movie: URL, length: Double, marks: [Mark], splits: [Double] = [], removed: [Mark] = []) throws -> Bool {
        guard let voice = voiceURLs(for: movie).first else { return false }
        var edit = try Edit.load(for: movie)
        var t = edit.timeline ?? Timeline(marks: marks, splits: splits, removed: removed)
        t.addCall(voice.lastPathComponent, for: movie.lastPathComponent, length: length)
        edit.timeline = t
        try edit.save(for: movie)
        return true
    }
}

/// Who talks when. Worked out from the voices when a take ends, for editing later. New in 1.81.
package struct Turn: Codable, Equatable {
    /// `me`, or a guest's id.
    package var who: String
    package var start: Double, end: Double
    package static let me = "me"

    package init(who: String, start: Double, end: Double) {
        self.who = who
        self.start = start
        self.end = end
    }
}
