import Document
import Editing
import Foundation

/// Cuts another program wants made. It leaves this in a folder, and the app picks it up, so only the app ever changes a take.
package struct AgentNote: Codable, Equatable {
    package static let schemaName = "freethecam.agent/1"

    package struct Cut: Codable, Equatable {
        package var start: Double, end: Double
        package var reason: String

        package init(start: Double, end: Double, reason: String) {
            self.start = start
            self.end = end
            self.reason = reason
        }
    }

    package var schema = schemaName
    package var id = UUID()
    /// The take, as `AgentLibrary` names it.
    package var take: String
    package var from: String
    /// Cut them, if the person allows it. Otherwise they are suggestions.
    package var apply = false
    /// The same program's earlier suggestions go.
    package var replace = false
    package var cuts: [Cut]

    package init(take: String, from: String, apply: Bool = false, replace: Bool = false, cuts: [Cut]) {
        self.take = take
        self.from = from
        self.apply = apply
        self.replace = replace
        self.cuts = cuts
    }

    package var suggestions: [Timeline.Suggestion] {
        cuts.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }.prefix(1000).map {
            let why = $0.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return .init(range: .init(start: $0.start, end: $0.end), hint: .init(reason: why.isEmpty ? "Suggested" : String(why.prefix(160)), by: String(from.prefix(40))))
        }
    }

    /// What undoing it is called.
    package func step(cut: Bool) -> String { (cut ? "Cuts from " : "Suggestions from ") + String(from.prefix(40)) }

    /// Returns how many there were.
    package func put(in t: inout Timeline, length: Double, cut: Bool) -> Int {
        t.suggest(suggestions, why: "Suggested", in: length, by: String(from.prefix(40)), replace: replace, on: cut)
    }

    // MARK: The folder

    package static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Free the Cam/Agents")
    }

    /// Where it is, to see if it's been picked up.
    package func leave(in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))-\(id.uuidString).json")
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        return url
    }

    /// Oldest first. nil: it can't be read.
    package static func waiting(in folder: URL) -> [(url: URL, note: AgentNote?)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let note = size < 2_000_000 ? (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AgentNote.self, from: $0) } : nil
            return (url, note?.schema == schemaName ? note : nil)
        }
    }
}
