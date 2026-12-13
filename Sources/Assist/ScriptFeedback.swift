import Document
import Foundation

/// What the person said about one script they were given: good or bad, and why.
package struct ScriptRating: Equatable, Sendable {
    /// "2026-12-11".
    package var date: String
    package var good: Bool
    package var type: String
    /// "None" with no style.
    package var style: String
    /// "None" with no audience, and on lines written before audiences.
    package var audience: String
    /// For example "60 seconds".
    package var length: String
    /// The script's file name.
    package var script: String
    /// One line.
    package var why: String

    package init(date: String, good: Bool, type: String, style: String, audience: String = "None", length: String, script: String, why: String) {
        self.date = date
        self.good = good
        self.type = type
        self.style = style
        self.audience = audience
        self.length = length
        self.script = script
        self.why = why
    }
}

/// The good or bad log, a Markdown file the person can read and edit: `scripts/ratings.md` in the Training folder. Newest first, under `# Script feedback`.
/// Anything in it that is not a readable entry stays exactly where it is.
package struct ScriptFeedback: Sendable {
    package static let title = "# Script feedback"
    /// Entries of the same type, style and audience that go to the AI, then others.
    package static let alike = 6, others = 4
    /// Characters.
    package static let longest = 300

    /// Always the Training folder's, never the content library's. Under tests that is a temporary one, so tests never write in the person's own file.
    package static let url = TrainingFolder.standard.ratings

    package let file: URL

    package init(file: URL) { self.file = file }

    package static let standard = ScriptFeedback(file: url)

    // MARK: Reading

    private var lines: [String] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n")
    }

    /// The entry that starts at this line, if one does.
    /// "Script:" and "Why:" are read with or without the space after the colon, since an editor may trim it.
    private static func entry(_ lines: [String], at i: Int) -> ScriptRating? {
        guard i + 2 < lines.count, lines[i].hasPrefix("## "),
              let script = value(lines[i + 1], "Script:"), let why = value(lines[i + 2], "Why:") else { return nil }
        let parts = lines[i].dropFirst(3).components(separatedBy: " | ")
        // Five parts, or six with the audience after the length. A line with no audience reads as None.
        guard parts.count == 5 || parts.count == 6, parts[1] == "Good" || parts[1] == "Bad" else { return nil }
        return ScriptRating(date: parts[0], good: parts[1] == "Good", type: parts[2], style: parts[3], audience: parts.count == 6 ? parts[5] : "None",
                            length: parts[4], script: script, why: why)
    }

    /// What follows the label, one space after it taken off.
    private static func value(_ line: String, _ label: String) -> String? {
        guard line.hasPrefix(label) else { return nil }
        let rest = line.dropFirst(label.count)
        return String(rest.hasPrefix(" ") ? rest.dropFirst() : rest)
    }

    /// Newest first.
    package func all() -> [ScriptRating] {
        let lines = lines
        return lines.indices.compactMap { Self.entry(lines, at: $0) }
    }

    /// The entry for a script file, found the way `save` stores its name.
    package func rating(forScript name: String) -> ScriptRating? {
        let name = Self.name(name)
        return all().first { $0.script == name }
    }

    // MARK: Saving

    private static func name(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "|", with: "/")
    }

    private static func block(_ r: ScriptRating) -> [String] {
        ["## \(name(r.date)) | \(r.good ? "Good" : "Bad") | \(name(r.type)) | \(name(r.style)) | \(name(r.length))"
            + (name(r.audience) == "None" ? "" : " | \(name(r.audience))"),
         "Script: \(name(r.script))",
         "Why: \(Learning.short(r.why, longest))"]
    }

    /// Adds on top. An entry for the same script file is replaced.
    /// A file that is there but cannot be read is never overwritten: this throws.
    package func save(_ rating: ScriptRating) throws {
        var lines: [String] = []
        if FileManager.default.fileExists(atPath: file.path) {
            lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
        }
        let script = Self.name(rating.script)
        var i = 0
        while i < lines.count {
            if let old = Self.entry(lines, at: i), old.script == script {
                lines.removeSubrange(i..<i + 3)
                if i > 0, lines[i - 1].isEmpty { lines.remove(at: i - 1); i -= 1 }
            } else { i += 1 }
        }
        let top = lines.firstIndex(of: Self.title) ?? {
            lines.insert(Self.title, at: 0)
            return 0
        }()
        lines.insert(contentsOf: [""] + Self.block(rating), at: top + 1)
        if lines.last != "" { lines.append("") }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(lines.joined(separator: "\n").utf8).write(to: file, options: .atomic)
    }

    // MARK: What goes to the AI

    /// Up to 6 for this type, style and audience, then up to 4 more of the newest others.
    package func toSend(type: String, style: String, audience: String = "None") -> [ScriptRating] {
        let all = all()
        let alike = all.filter { $0.type == type && $0.style == style && $0.audience == audience }
        let first = Array(alike.prefix(Self.alike))
        let rest = all.filter { r in !first.contains(r) }
        return first + rest.prefix(Self.others)
    }

    /// One line each, for the prompt.
    package static func lines(_ ratings: [ScriptRating]) -> String {
        ratings.map { "\($0.good ? "Good" : "Bad") (\($0.type), \($0.style), \($0.length)\($0.audience == "None" ? "" : ", for \($0.audience)")): \($0.why)" }.joined(separator: "\n")
    }

    // MARK: Moving an old file in

    /// Adds the entries of an older ratings file (the content library's `_Playbook/script-feedback.md`, or the old `Recorder/script-feedback.md`)
    /// to this one. An entry that is the same in every field is kept once. Newest first by date, the order of the files kept among the same day.
    /// Text that is not an entry is kept, under `## Kept from <path>`. Nothing is removed from `old`; this throws if `into` could not be written,
    /// or if either file can't be read.
    package static func merge(old: URL, into file: URL) throws {
        let fm = FileManager.default
        let mine = fm.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") : []
        let theirs = try String(contentsOf: old, encoding: .utf8).components(separatedBy: "\n")

        /// Entries with their own lines, and the lines that are neither an entry, the title nor blank.
        func split(_ lines: [String]) -> (entries: [(rating: ScriptRating, lines: [String])], rest: [String]) {
            var entries: [(ScriptRating, [String])] = [], rest: [String] = []
            var i = 0
            while i < lines.count {
                if let rating = entry(lines, at: i) { entries.append((rating, Array(lines[i..<i + 3]))); i += 3 }
                else {
                    if lines[i] != title { rest.append(lines[i]) }
                    i += 1
                }
            }
            // Blank lines inside the text stay; the ones at its ends do not.
            while rest.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { rest.removeFirst() }
            while rest.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { rest.removeLast() }
            return (entries, rest)
        }
        let a = split(mine), b = split(theirs)
        var seen: [ScriptRating] = [], kept: [(rating: ScriptRating, lines: [String])] = []
        for e in a.entries + b.entries where !seen.contains(e.rating) {
            seen.append(e.rating)
            kept.append(e)
        }
        // Stable: the same day keeps the order it had.
        let sorted = kept.enumerated().sorted { ($0.element.rating.date, $1.offset) > ($1.element.rating.date, $0.offset) }.map(\.element)

        var out = [title, ""]
        for e in sorted { out += e.lines + [""] }
        out += a.rest
        let note = b.rest.joined(separator: "\n")
        if !b.rest.isEmpty, !mine.joined(separator: "\n").contains(note) {
            if out.last != "" { out.append("") }
            out += ["## Kept from \(old.path)"] + b.rest + [""]
        }
        if out.last != "" { out.append("") }
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(out.joined(separator: "\n").utf8).write(to: file, options: .atomic)
    }
}
