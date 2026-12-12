import Foundation

/// Everything the app asked an AI to write, kept on this Mac so it can be read back later in one place:
/// what the person put in, what was pulled in to write it, what was sent, what came out, and what they said about it.
/// One JSON file for each generation. The app only adds files and appends feedback; nothing is ever deleted.
/// Nothing here is sent anywhere or read back into a prompt.
package struct GenerationLog: Sendable {
    package var folder: URL

    package init(folder: URL) { self.folder = folder }

    /// Tests never write in the person's own log.
    package static let standard = GenerationLog(
        folder: NSClassFromString("XCTestCase") == nil
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Free the Cam/Generations", isDirectory: true)
            : FileManager.default.temporaryDirectory.appendingPathComponent("ftc-test-generations", isDirectory: true))

    /// One piece that went into what was sent.
    package struct Pulled: Codable, Equatable, Sendable {
        /// "type", "style", "playbook", "page", "reel" or "feedback".
        package var role: String
        /// A file or choice name, a page's link, "Reel" or "Earlier ratings".
        package var name: String
        /// Length of the piece's text as it was sent.
        package var characters: Int

        package init(role: String, name: String, characters: Int) {
            self.role = role
            self.name = name
            self.characters = characters
        }
    }

    /// One rating. Rating again adds another.
    package struct Feedback: Codable, Equatable, Sendable {
        package var at: Date
        package var good: Bool
        package var why: String
        /// The script's text when it was rated, only when it differs from `output.text` (the person edited it).
        package var edited: String?

        package init(at: Date, good: Bool, why: String, edited: String? = nil) {
            self.at = at
            self.good = good
            self.why = why
            self.edited = edited
        }
    }

    package struct Record: Codable, Equatable, Sendable {
        package var version = 1
        /// A UUID string.
        package var id: String
        /// "script".
        package var kind: String
        package var at: Date
        /// The id of the record that Generate Again started from.
        package var again: String?
        /// For a script: about, type, style, length, seconds, styleSource ("none", "saved", "pasted", "link", "video"), links (one in each line).
        package var input: [String: String]
        package var pulled: [Pulled]
        /// Exactly what went to the model.
        package var sent: Sent
        package var output: Output
        package var feedback: [Feedback]

        package struct Sent: Codable, Equatable, Sendable {
            package var system: String
            package var text: String
            /// "plan" or "key".
            package var reader: String

            package init(system: String, text: String, reader: String) {
                self.system = system
                self.text = text
                self.reader = reader
            }
        }

        package struct Output: Codable, Equatable, Sendable {
            package var title: String
            /// The file's name only.
            package var file: String
            package var text: String
            /// How long the model took.
            package var seconds: Double

            package init(title: String, file: String, text: String, seconds: Double) {
                self.title = title
                self.file = file
                self.text = text
                self.seconds = seconds
            }
        }

        package init(id: String, kind: String, at: Date, again: String? = nil, input: [String: String], pulled: [Pulled], sent: Sent, output: Output, feedback: [Feedback] = []) {
            self.id = id
            self.kind = kind
            self.at = at
            self.again = again
            self.input = input
            self.pulled = pulled
            self.sent = sent
            self.output = output
            self.feedback = feedback
        }
    }

    // MARK: Writing

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func name(_ record: Record) -> String {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd-HHmmss"
        return "\(day.string(from: record.at))-\(record.id.prefix(8)).json"
    }

    /// A new file in the folder, which is made on the first write. A file that is already there is never overwritten: this throws.
    package func add(_ record: Record) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try Self.encoder().encode(record)
        try data.write(to: folder.appendingPathComponent(name(record)), options: .withoutOverwriting)
    }

    /// Appends a rating to the record's own file, which is rewritten whole and atomically. Throws when the id isn't there.
    package func rate(_ id: String, _ feedback: Feedback) throws {
        guard var found = entries().first(where: { $0.record.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        found.record.feedback.append(feedback)
        try Self.encoder().encode(found.record).write(to: found.file, options: .atomic)
    }

    // MARK: Reading

    /// Every file that reads as a record, oldest first. A file that can't be decoded is left alone and skipped.
    private func entries() -> [(file: URL, record: Record)] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        let decoder = Self.decoder()
        let found = names.filter { $0.hasSuffix(".json") }.sorted().compactMap { name -> (file: URL, record: Record)? in
            let file = folder.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: file), let record = try? decoder.decode(Record.self, from: data) else { return nil }
            return (file, record)
        }
        // Stable: records made in the same second stay in file name order.
        return found.enumerated().sorted { ($0.element.record.at, $0.offset) < ($1.element.record.at, $1.offset) }.map(\.element)
    }

    package func record(_ id: String) -> Record? { entries().first { $0.record.id == id }?.record }

    /// Oldest first.
    package func all() -> [Record] { entries().map(\.record) }
}
