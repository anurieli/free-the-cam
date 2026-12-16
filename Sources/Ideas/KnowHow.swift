import Darwin
import Foundation

/// A skill: a folder with a `SKILL.md`, which says what Claude should do for one kind of job. Only read here. The person edits it in their own editor.
package struct Skill: Identifiable, Equatable, Sendable {
    /// What Claude calls it.
    package var id: String
    /// The same, in words.
    package var name: String
    /// What it does, in a sentence.
    package var about: String
    /// All it says about itself.
    package var description: String
    /// The folder it's grouped in, if the skills are in groups. nil: straight in the skills folder.
    package var group: String?
    package var file: URL
    package var changed: Date
    package var lessons: [Lesson]

    /// One thing it learned, from the section in the file that is called lessons.
    package struct Lesson: Equatable, Sendable {
        package var text: String
        package var date: Date?
    }
}

/// How a finished video should look: a folder with a `STYLE.md`.
package struct Style: Identifiable, Equatable, Sendable {
    package var id: String { file.path }
    package var name: String
    package var about: String
    /// Where the look comes from, in words or a web address, if the file says so.
    package var source: String?
    package var date: Date
    package var file: URL
}

package enum KnowHow {
    /// The skills in a folder, by name: each in a folder of its own, or those in groups. Folders that start with `_` or `.` are templates and the like.
    package static func skills(in folder: URL) -> [Skill] {
        guard let root = try? Folder(opening: folder) else { return [] }
        var out: [Skill] = []
        for (name, dir) in folders(root) {
            if let s = skill(name, dir, group: nil) { out.append(s); continue }
            for (inner, dir) in folders(dir) { if let s = skill(inner, dir, group: words(name)) { out.append(s) } }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    package static func styles(in folder: URL) -> [Style] {
        guard let root = try? Folder(opening: folder) else { return [] }
        return folders(root).compactMap { style($0, $1) }.sorted { $0.date > $1.date }
    }

    private static func folders(_ f: Folder) -> [(String, Folder)] {
        ((try? f.names()) ?? []).filter { !$0.hasPrefix(".") && !$0.hasPrefix("_") && f.kind($0) == S_IFDIR }.compactMap { n in (try? f.inside(n)).map { (n, $0) } }
    }

    private static func open(_ name: String, _ f: Folder) -> (MarkdownFile, made: Date, changed: Date)? {
        guard f.kind(name) == S_IFREG, let (data, fd) = (try? f.open(name)) ?? nil else { return nil }
        defer { close(fd) }
        var s = stat()
        fstat(fd, &s)
        return (MarkdownFile(data), Date(timeIntervalSince1970: Double(s.st_birthtimespec.tv_sec)), Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec)))
    }

    private static func skill(_ folder: String, _ f: Folder, group: String?) -> Skill? {
        guard let (file, _, changed) = open("SKILL.md", f) else { return nil }
        let id = file.string("name") ?? folder, description = plain(file.string("description") ?? "").replacingOccurrences(of: "\n", with: " ")
        return Skill(id: id, name: words(id), about: firstSentence(description), description: description, group: group,
                     file: f.url.appendingPathComponent("SKILL.md"), changed: changed, lessons: lessons(file))
    }

    private static func style(_ folder: String, _ f: Folder) -> Style? {
        guard let (file, made, _) = open("STYLE.md", f) else { return nil }
        let lines = (file.body..<max(file.body, file.lines.count)).map { MarkdownFile.text(file.lines[$0]) }
        var title = file.string("title") ?? file.string("name") ?? lines.lazy.compactMap { MarkdownFile.heading($0) }.first { $0.level == 1 }?.text ?? words(folder)
        // "Edit style: Name" says twice what it is.
        if let r = title.range(of: #"^(edit(ing)? )?style\s*:\s*"#, options: [.regularExpression, .caseInsensitive]) { title.removeSubrange(r) }
        // The first text that is a sentence, not a heading, a list, a quote, a table or a picture.
        var about = ""
        for l in lines.map(\.trimmed) {
            let isText = l.first.map { !"#-*+>|!`<".contains($0) || l.hasPrefix("**") } ?? false
            if isText { about += (about.isEmpty ? "" : " ") + l } else if !about.isEmpty { break }
        }
        let said = lines.lazy.map { plain($0.trimmed) }.first { $0.range(of: #"^(- )?source\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil }?.split(separator: ":", maxSplits: 1).last.map { String($0).trimmed }
        return Style(name: plain(title), about: plain(about), source: file.string("source") ?? said,
                     date: (file.string("created") ?? file.string("date")).flatMap(Idea.date) ?? made, file: f.url.appendingPathComponent("STYLE.md"))
    }

    /// The list items under each heading that says lessons, up to the next heading as big.
    private static func lessons(_ f: MarkdownFile) -> [Skill.Lesson] {
        var out: [Skill.Lesson] = [], level: Int?, code = false, indent = 0
        for i in f.body..<max(f.body, f.lines.count) {
            let line = MarkdownFile.text(f.lines[i]), bare = line.trimmed
            if bare.hasPrefix("```") || bare.hasPrefix("~~~") { code.toggle(); continue }
            if code { continue }
            if let h = MarkdownFile.heading(line) {
                if h.text.range(of: #"\blessons?\b"#, options: [.regularExpression, .caseInsensitive]) != nil { if level == nil || h.level <= level! { level = h.level } } else if let l = level, h.level <= l { level = nil }
                continue
            }
            guard level != nil else { continue }
            let space = line.prefix { $0 == " " || $0 == "\t" }.count
            if let mark = bare.range(of: #"^([-*+]|\d+[.)])\s+"#, options: .regularExpression) {
                if out.isEmpty || space <= indent { indent = space; out.append(lesson(String(bare[mark.upperBound...]))); continue }
                out[out.count - 1].text += " " + plain(String(bare[mark.upperBound...]))
            } else if !bare.isEmpty, space > indent, !out.isEmpty {
                out[out.count - 1].text += " " + plain(bare)
            }
        }
        return out.filter { !$0.text.isEmpty }
    }

    private static func lesson(_ s: String) -> Skill.Lesson {
        let text = plain(s)
        guard let r = text.range(of: #"^\(?\d{4}-\d{2}-\d{2}\)?\s*[:.,-]?\s*"#, options: .regularExpression), let d = text.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else { return .init(text: text) }
        return .init(text: String(text[r.upperBound...]), date: Idea.date(String(text[d])))
    }

    /// Without the marks that make words bold or a link.
    static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmed
    }

    static func firstSentence(_ s: String) -> String {
        guard let end = s.range(of: #"[.!?](?=\s+["'(]?[A-Z])"#, options: .regularExpression) else { return s }
        return String(s[..<end.upperBound])
    }

    /// `short-form-cut` as Short form cut.
    static func words(_ id: String) -> String {
        let s = id.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").trimmed
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}
