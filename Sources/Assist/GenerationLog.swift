import Foundation

/// Everything the app asked an AI to write, kept on this Mac so it can be read back later in one place:
/// what the person put in, what was pulled in to write it, what was sent, what came out, and what they said about it.
/// One JSON file for each generation. The app only adds files and appends feedback; nothing is ever deleted.
/// Nothing here is sent anywhere. The writer reads the scripts the person trained on back into a prompt, on this Mac.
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

    /// One of the three versions written for a script, whether or not it was picked.
    package struct Draft: Codable, Equatable, Sendable {
        /// "Story", "Cost" or "Claim".
        package var angle: String
        package var title: String
        /// The version as shown: for a long script, only the opening, with its heading.
        package var text: String
        /// The user text sent for this call, angle line included. The system text is `sent.system`.
        package var user: String
        /// How long this call took.
        package var seconds: Double

        package init(angle: String, title: String, text: String, user: String, seconds: Double) {
            self.angle = angle
            self.title = title
            self.text = text
            self.user = user
            self.seconds = seconds
        }
    }

    /// A call that did not come back: one of the three, or the rest of a long script ("Rest").
    package struct Failure: Codable, Equatable, Sendable {
        package var angle: String
        package var message: String
        package var seconds: Double
        /// The user text that call sent. Absent in records that did not keep it.
        package var text: String?

        package init(angle: String, message: String, seconds: Double, text: String? = nil) {
            self.angle = angle
            self.message = message
            self.seconds = seconds
            self.text = text
        }
    }

    /// The second call for a long script: the rest after the chosen opening.
    package struct Rest: Codable, Equatable, Sendable {
        /// The user text sent, with the chosen opening in its own tag.
        package var text: String
        package var seconds: Double

        package init(text: String, seconds: Double) {
            self.text = text
            self.seconds = seconds
        }
    }

    /// One Train on this click. Clicking again adds another; the last is the final.
    package struct Trained: Codable, Equatable, Sendable {
        package var at: Date
        /// The script file's text at that moment.
        package var final: String
        /// Whether `final` differs from the picked version (`output.text`).
        package var changed: Bool
        /// Lines of the picked version that are not in the final, and lines of the final that are not in the picked version.
        package var removed: [String]
        package var added: [String]
        package var why: String

        package init(at: Date, final: String, changed: Bool, removed: [String], added: [String], why: String) {
            self.at = at
            self.final = final
            self.changed = changed
            self.removed = removed
            self.added = added
            self.why = why
        }

        /// The lines that went and the lines that came, ignoring empty lines and each line's outer spaces.
        package static func diff(from old: String, to new: String) -> (removed: [String], added: [String]) {
            func lines(_ text: String) -> [String] {
                text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            func missing(_ a: [String], from b: [String]) -> [String] {
                var left: [String: Int] = [:]
                for line in b { left[line, default: 0] += 1 }
                return a.filter { line in
                    if let n = left[line], n > 0 {
                        left[line] = n - 1
                        return false
                    }
                    return true
                }
            }
            let a = lines(old), b = lines(new)
            return (missing(a, from: b), missing(b, from: a))
        }
    }

    /// The app version and build, so a record says which app wrote it. "test" under XCTest.
    package static var appVersion: String {
        if NSClassFromString("XCTestCase") != nil { return "test" }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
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
        /// The app version and build that wrote it. Absent in older records.
        package var app: String?
        /// The three versions, in the order Story, Cost, Claim, those that came back. Absent in older records. `output` stays empty until one is picked.
        package var drafts: [Draft]?
        /// The calls that failed, with their messages.
        package var failed: [Failure]?
        /// The angle of the version that was used.
        package var picked: String?
        /// A long script's second call.
        package var rest: Rest?
        /// Every Train on this.
        package var trained: [Trained]?

        package struct Sent: Codable, Equatable, Sendable {
            package var system: String
            package var text: String
            /// "plan", "chatgpt" or "key".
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

        package init(id: String, kind: String, at: Date, again: String? = nil, input: [String: String], pulled: [Pulled], sent: Sent, output: Output, feedback: [Feedback] = [],
                     app: String? = nil, drafts: [Draft]? = nil, failed: [Failure]? = nil, picked: String? = nil, rest: Rest? = nil, trained: [Trained]? = nil) {
            self.app = app
            self.drafts = drafts
            self.failed = failed
            self.picked = picked
            self.rest = rest
            self.trained = trained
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
        let stem = "\(day.string(from: record.at))-\(record.id.prefix(8))"
        let slug = Self.slug(record.output.title.isEmpty ? record.drafts?.first?.title ?? "" : record.output.title)
        return slug.isEmpty ? "\(stem).json" : "\(stem)-\(slug).json"
    }

    /// A short name for a file: lower case letters and digits, joined by hyphens, at most 40 characters.
    package static func slug(_ title: String) -> String {
        var out = "", gap = false
        for char in title.lowercased() {
            if char.isASCII, char.isLetter || char.isNumber {
                if gap, !out.isEmpty { out.append("-") }
                gap = false
                out.append(char)
            } else {
                gap = true
            }
        }
        return String(out.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// A new file in the folder, which is made on the first write. A file that is already there is never overwritten: this throws.
    package func add(_ record: Record) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try Self.encoder().encode(record)
        try data.write(to: folder.appendingPathComponent(name(record)), options: .withoutOverwriting)
        writeReadme()
    }

    /// Rewrites one record's own file, whole and atomically. Throws when the id isn't there.
    private func change(_ id: String, _ body: (inout Record) -> Void) throws {
        guard var found = find(id) else { throw CocoaError(.fileNoSuchFile) }
        body(&found.record)
        try Self.encoder().encode(found.record).write(to: found.file, options: .atomic)
    }

    /// Appends a rating to the record's own file, which is rewritten whole and atomically. Throws when the id isn't there.
    package func rate(_ id: String, _ feedback: Feedback) throws {
        try change(id) { $0.feedback.append(feedback) }
    }

    /// A version was used: sets what came out, which angle it was and, for a long script, the second call.
    package func pick(_ id: String, angle: String, output: Record.Output, rest: Rest? = nil) throws {
        try change(id) {
            $0.picked = angle
            $0.output = output
            if let rest { $0.rest = rest }
        }
    }

    /// A call failed after the versions came back (the rest of a long script).
    package func fail(_ id: String, _ failure: Failure) throws {
        try change(id) { $0.failed = ($0.failed ?? []) + [failure] }
    }

    /// Train on this: adds an entry. Each click adds one.
    package func train(_ id: String, _ trained: Trained) throws {
        try change(id) { $0.trained = ($0.trained ?? []) + [trained] }
    }

    // MARK: Export and learning

    /// Every record as one line of JSON, oldest first so the newest is last, a newline after each. The originals are not touched.
    package func exportLines() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return all().compactMap { try? encoder.encode($0) }.map { String(decoding: $0, as: UTF8.self) + "\n" }.joined()
    }

    /// `free-the-cam-training-yyyy-MM-dd.jsonl`
    package static func exportName(_ day: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return "free-the-cam-training-\(format.string(from: day)).jsonl"
    }

    /// Just what choosing examples needs, so `sent` (up to 400,000 characters) is never decoded.
    private struct Trainable: Decodable {
        var at: Date
        var input: [String: String]
        var drafts: [Draft]?
        var picked: String?
        var trained: [Trained]?
    }

    /// Up to `limit` scripts the person trained on, for the writer: the same type first, then the same audience, then the newest.
    /// The final text of the last Train on this, and the first line of each version that was not picked. Together at most `cap`
    /// characters: when they are more, the older ones are dropped, and one that is alone and still too long is cut. `audience` "None" is no audience.
    package func examples(type: String, audience: String, limit: Int = 3, cap: Int = 12_000) -> [ScriptExample] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        let decoder = Self.decoder()
        let marker = Data("\"trained\"".utf8)
        var found: [(record: Trainable, index: Int)] = []
        for (index, name) in names.filter({ $0.hasSuffix(".json") }).sorted().enumerated() {
            // Most files were never trained on: they are read, and not decoded.
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)), data.range(of: marker) != nil,
                  let one = try? decoder.decode(Trainable.self, from: data), !(one.trained ?? []).isEmpty else { continue }
            found.append((one, index))
        }
        // Oldest first, as `all()` is.
        let trained = found.sorted { ($0.record.at, $0.index) < ($1.record.at, $1.index) }.map(\.record)
        func rank(_ record: Trainable) -> Int {
            (record.input["type"] == type ? 2 : 0) + ((record.input["audience"] ?? "None") == audience ? 1 : 0)
        }
        // Best rank first, the newest first within a rank.
        let order = trained.enumerated().sorted { a, b in
            rank(a.element) != rank(b.element) ? rank(a.element) > rank(b.element) : a.offset > b.offset
        }.prefix(limit).map(\.element)
        // Oldest first again, so the oldest is dropped first when over the cap.
        var chosen = order.sorted { $0.at < $1.at }.map { record -> ScriptExample in
            let passed = (record.drafts ?? []).filter { $0.angle != record.picked }.compactMap { draft in
                draft.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("#") }
            }
            return ScriptExample(final: record.trained?.last?.final ?? "", passedOver: passed)
        }
        func size(_ example: ScriptExample) -> Int { example.final.count + example.passedOver.reduce(0) { $0 + $1.count } }
        while chosen.count > 1, chosen.reduce(0, { $0 + size($1) }) > cap { chosen.removeFirst() }
        // The newest alone is still too long: its opening lines are left out and its text is cut to fit.
        if var only = chosen.first, size(only) > cap {
            only.passedOver = []
            only.final = String(only.final.prefix(cap))
            chosen = [only]
        }
        return chosen
    }

    // MARK: The README

    /// A plain description of the folder, written once. A README that is already there is never changed.
    private func writeReadme() {
        try? Data(Self.readme.utf8).write(to: folder.appendingPathComponent("README.md"), options: .withoutOverwriting)
    }

    package static let readme = """
    # Generations

    Free the Cam keeps one file here for every script it has written. Nothing here is sent anywhere. It is yours: read it, copy it, move it.

    ## The files

    Each `.json` file is one run of Generate Script. The name is the time, the first 8 characters of its id, and a short form of the title: `2026-12-12-101500-1a2b3c4d-my-title.json`. The app adds to a file when you rate or train a script; it never deletes one.

    ## What is in a file

    - `id`, `kind` (`script`), `at` (when), `app` (the app version and build that wrote it), `version` (always 1), `again` (the id of the run Generate Again started from).
    - `input`: what you chose. `about`, `type`, `style`, `audience`, `length`, `seconds`, `styleSource` (`none`, `saved`, `pasted`, `link` or `video`), `links`.
    - `pulled`: each piece that went into the prompt, with its length in characters. Roles: `playbook`, `type`, `style`, `audience`, `feedback`, `examples`, `page`, `reel`.
    - `sent`: the system text, once, and the user text before the angle line was added, and `reader` (`plan`, `chatgpt` or `key`).
    - `drafts`: the three versions written at the same time. Each has its `angle` (`Story`, `Cost` or `Claim`), `title`, `text`, the `user` text sent for that call, and the `seconds` the call took. For a long script a draft is only the opening.
    - `failed`: calls that did not come back, with the `message` and `seconds`. An angle of `Rest` is the second call of a long script.
    - `picked`: the angle of the version you used. `output`: the script as it was first written (`title`, `file`, `text`, `seconds`); empty until you pick one.
    - `rest`: for a long script, the second call: the user `text` sent (with your chosen opening) and its `seconds`.
    - `feedback`: every Good or Bad: `at`, `good`, `why`, and `edited` (the script's text then, only if you had changed it).
    - `trained`: every Train on this: `at`, `final` (the script as you left it), `changed` (whether it differs from `output.text`), `removed` and `added` (the lines that went and the lines that came), and `why`.

    ## Training data

    Settings, AI, Scripts, Export Training Data... writes all of these as one `.jsonl` file: one run on each line, the same fields, the newest last. The files here are not touched.
    """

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

    package func record(_ id: String) -> Record? { find(id)?.record }

    /// One record by id. The file name has the id's first 8 characters, so those files are read first; every file is read only
    /// when no name matches (a file named some older way).
    private func find(_ id: String) -> (file: URL, record: Record)? {
        if let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) {
            let decoder = Self.decoder()
            for name in names.sorted() where name.hasSuffix(".json") && name.contains("-" + id.prefix(8)) {
                let file = folder.appendingPathComponent(name)
                if let data = try? Data(contentsOf: file), let record = try? decoder.decode(Record.self, from: data), record.id == id { return (file, record) }
            }
        }
        return entries().first { $0.record.id == id }
    }

    /// Oldest first.
    package func all() -> [Record] { entries().map(\.record) }
}
