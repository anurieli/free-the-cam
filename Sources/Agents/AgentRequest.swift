import Foundation

/// Something another program asks the app to do now. It leaves this in a folder, the app takes it out, does it, and leaves an answer.
/// Unlike a note, it doesn't wait for the app to be opened: a recording must never start long after it was asked for.
package struct AgentRequest: Codable, Equatable {
    package static let schemaName = "freethecam.request/1"

    package enum What: String, Codable { case start, pause, resume, stop, status, bring, attach, saveVersion = "save_version", openVersion = "open_version", placeCaptions = "place_captions" }

    package var schema = schemaName
    package var id = UUID()
    package var from: String
    package var what: What
    /// After this it's thrown away.
    package var until: Date
    package var project: String?
    package var title: String?
    /// "app" or "own_card".
    package var camera: String?
    package var take: String?
    package var path: String?
    /// Which version of the take to open.
    package var version: UUID?
    /// Where captions go: a `CaptionPlace`, or the middle every one gets, as shares of the picture. `ids`: only these.
    package var place: String?, x: Double?, y: Double?, ids: [String]?

    package init(from: String, what: What, until: Date, project: String? = nil, title: String? = nil, camera: String? = nil, take: String? = nil, path: String? = nil, version: UUID? = nil) {
        self.version = version
        self.from = from
        self.what = what
        self.until = until
        self.project = project
        self.title = title
        self.camera = camera
        self.take = take
        self.path = path
    }

    package static func folder(in notes: URL) -> URL { notes.appendingPathComponent("Requests") }

    func leave(in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(id.uuidString + ".json")
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        return url
    }

    /// Takes them out, so nobody else can, and the one that asked can't take them back.
    package static func claim(in folder: URL, now: Date = Date()) -> [AgentRequest] {
        let fm = FileManager.default
        var out: [AgentRequest] = []
        for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? [] {
            if url.pathExtension == "answer" {
                // Nobody read it.
                let left = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                if left.timeIntervalSince(now) < -3600 { try? fm.removeItem(at: url) }
            }
            guard url.pathExtension == "json" else { continue }
            let request = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AgentRequest.self, from: $0) }
            guard (try? fm.removeItem(at: url)) != nil, let request, request.schema == schemaName else { continue }
            // Never for longer than this, whatever it says.
            if request.until > now, request.until.timeIntervalSince(now) < 30 { out.append(request) }
        }
        return out
    }
}

/// What the app says back.
package struct AgentAnswer: Codable, Equatable {
    /// A stretch of the take without a pause, and whether it was found in the camera's file.
    package struct Piece: Codable, Equatable {
        package var recording: String
        package var start: Double, end: Double
        /// "sure", "check" or "none".
        package var match: String
        package var cameraStart: Double?
        enum CodingKeys: String, CodingKey { case recording, start, end, match, cameraStart = "camera_start" }

        package init(recording: String, start: Double, end: Double, match: String, cameraStart: Double?) {
            self.recording = recording
            self.start = start
            self.end = end
            self.match = match
            self.cameraStart = cameraStart
        }
    }

    package var ok = true
    package var message: String
    package var state: String?
    package var seconds: Double?
    package var project: String?
    package var take: String?
    package var camera: String?
    package var mayRecord: Bool?
    package var applied: Bool?
    package var pieces: [Piece]?
    package var version: String?
    /// Saved first, so nothing was lost.
    package var savedFirst: String?
    enum CodingKeys: String, CodingKey { case ok, message, state, seconds, project, take, camera, mayRecord = "agents_may_record", applied, pieces, version, savedFirst = "saved_first" }

    package init(_ message: String, ok: Bool = true) {
        self.message = message
        self.ok = ok
    }

    package static func no(_ message: String) -> AgentAnswer { .init(message, ok: false) }

    static func url(for id: UUID, in folder: URL) -> URL { folder.appendingPathComponent(id.uuidString + ".answer") }

    package func leave(for id: UUID, in folder: URL) {
        try? JSONEncoder().encode(self).write(to: Self.url(for: id, in: folder), options: .atomic)
    }
}
