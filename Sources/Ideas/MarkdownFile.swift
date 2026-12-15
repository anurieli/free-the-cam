import Foundation

/// A Markdown file with fields at its top, as bytes. Only the field or the piece of text that is asked for is changed:
/// every other byte stays, whatever the line endings are, and whatever else is in there.
struct MarkdownFile {
    private(set) var lines: [[UInt8]]
    /// The lines between the two `---`. nil: there are no fields.
    private(set) var head: Range<Int>?

    private static let newline: UInt8 = 10, space: UInt8 = 32, tab: UInt8 = 9
    private static let mark: [UInt8] = [0xEF, 0xBB, 0xBF]

    init(_ data: Data) {
        lines = []
        var line: [UInt8] = []
        for byte in data {
            line.append(byte)
            if byte == Self.newline { lines.append(line); line = [] }
        }
        if !line.isEmpty { lines.append(line) }
        findHead()
    }

    var data: Data { Data(lines.joined()) }

    private mutating func findHead() {
        head = nil
        guard let first = lines.first, Self.text(first).trimmingEnd == "---" else { return }
        guard let end = lines.indices.dropFirst().first(where: { ["---", "..."].contains(Self.text(lines[$0]).trimmingEnd) }) else { return }
        // Two lines drawn across the page are not fields.
        guard (1..<end).allSatisfy({ i in
            let t = Self.text(lines[i])
            return t.allSatisfy(\.isWhitespace) || t.hasPrefix("#") || Self.continues(t) || Self.key(of: t) != nil
        }) else { return }
        head = 1..<end
    }

    /// Where the text starts.
    var body: Int { head.map { $0.upperBound + 1 } ?? 0 }

    /// Fields written another way, which this can't add to.
    var hasForeignFields: Bool {
        guard head == nil, let first = lines.first else { return false }
        let t = Self.text(first).trimmingEnd
        return t == "+++" || t == ";;;" || (t.hasPrefix("{") && lines.contains { Self.text($0).trimmingEnd == "}" })
    }

    /// How this file ends its lines.
    var ending: [UInt8] {
        guard let first = lines.first(where: { $0.last == Self.newline }) else { return [Self.newline] }
        return first.suffix(2) == [13, Self.newline] ? [13, Self.newline] : [Self.newline]
    }

    /// A line without its ending or the mark some programs put at the start of a file.
    static func text(_ line: [UInt8]) -> String {
        var line = line[...]
        if line.starts(with: mark) { line = line.dropFirst(3) }
        if line.last == newline { line = line.dropLast() }
        if line.last == 13 { line = line.dropLast() }
        return String(decoding: line, as: UTF8.self)
    }

    func text(_ range: Range<Int>) -> String { range.map { Self.text(lines[$0]) }.joined(separator: "\n") }

    // MARK: Fields

    enum Value: Equatable { case text(String), list([String]) }

    fileprivate static func key(of line: String) -> String? {
        guard let first = line.unicodeScalars.first, !" \t-#[]{}".unicodeScalars.contains(first) else { return nil }
        if first == "\"" || first == "'" {
            guard let close = line.dropFirst().firstIndex(of: Character(first)), line[line.index(after: close)...].drop(while: { $0 == " " }).first == ":" else { return nil }
            return String(line[line.index(after: line.startIndex)..<close])
        }
        var i = line.startIndex
        while let colon = line[i...].firstIndex(of: ":") {
            let after = line.index(after: colon)
            if after == line.endIndex || line[after] == " " || line[after] == "\t" { return String(line[..<colon]).trimmingEnd }
            i = after
        }
        return nil
    }

    /// A line that belongs to the field above it.
    private static func continues(_ line: String) -> Bool {
        guard let first = line.first else { return false }
        return first == " " || first == "\t" || first == "]" || first == "}" || line == "-" || line.hasPrefix("- ")
    }

    private func place(of key: String) -> Range<Int>? {
        guard let head, let start = head.first(where: { Self.key(of: Self.text(lines[$0])) == key }) else { return nil }
        var end = start + 1
        for i in (start + 1)..<max(start + 1, head.upperBound) {
            let t = Self.text(lines[i])
            if Self.continues(t), !t.allSatisfy(\.isWhitespace) { end = i + 1 } else if !t.allSatisfy(\.isWhitespace) { break }
        }
        return start..<end
    }

    func has(_ key: String) -> Bool { place(of: key) != nil }
    /// There, and not as plain words: a list, or fields of its own.
    func isOdd(_ key: String) -> Bool {
        guard has(key) else { return false }
        if case .text? = value(key) { return false }
        return true
    }

    func value(_ key: String) -> Value? {
        guard let at = place(of: key) else { return nil }
        let first = Self.text(lines[at.lowerBound]), more = at.dropFirst().map { Self.text(lines[$0]) }
        // The key itself has no colon followed by a space, so the first one is the field's.
        var colon = first.startIndex
        while let next = first[colon...].firstIndex(of: ":") {
            let after = first.index(after: next)
            colon = after
            if after == first.endIndex || first[after] == " " || first[after] == "\t" { break }
        }
        return YAML.value(String(first[colon...]), more)
    }

    func string(_ key: String) -> String? {
        if case .text(let t)? = value(key), !t.isEmpty { return t }
        return nil
    }

    /// One thing is a list of one.
    func list(_ key: String) -> [String] {
        switch value(key) {
        case .list(let l)?: return l.filter { !$0.isEmpty }
        case .text(let t)?: return t.isEmpty ? [] : [t]
        case nil: return []
        }
    }

    /// nil takes the field out.
    mutating func set(_ key: String, _ value: Value?) {
        let end = ending
        func line(_ s: String) -> [UInt8] { Array(s.utf8) + end }
        var new: [[UInt8]] = []
        switch value {
        case .text(let t)?: new = [line("\(key): \(YAML.quoted(t))")]
        case .list(let l)?: new = [line("\(key):")] + l.map { line("  - \(YAML.quoted($0))") }
        case nil: break
        }
        if let at = place(of: key) {
            lines.replaceSubrange(at, with: new)
            head = head!.lowerBound..<(head!.upperBound + new.count - at.count)
        } else if let head {
            lines.insert(contentsOf: new, at: head.upperBound)
            self.head = head.lowerBound..<(head.upperBound + new.count)
        } else if !new.isEmpty {
            // The mark stays the first thing in the file.
            var fence = line("---")
            if lines.first?.starts(with: Self.mark) == true { lines[0].removeFirst(3); fence = Self.mark + fence }
            lines.insert(contentsOf: [fence] + new + [line("---")], at: 0)
            head = 1..<(1 + new.count)
        }
    }

    // MARK: Text

    /// The lines in a stretch that have something on them, from the first to the last.
    func filled(_ range: Range<Int>) -> Range<Int>? {
        func blank(_ i: Int) -> Bool { Self.text(lines[i]).allSatisfy(\.isWhitespace) }
        guard let a = range.first(where: { !blank($0) }), let b = range.last(where: { !blank($0) }) else { return nil }
        return a..<(b + 1)
    }

    /// Puts other text where a stretch's text is. The empty lines around it stay.
    mutating func replace(_ range: Range<Int>, with text: String) {
        let end = ending
        var new = text.components(separatedBy: "\n").map { Array($0.utf8) + end }
        if text.isEmpty { new = [] }
        if let old = filled(range) {
            // A file that ended without a line ending still does.
            if lines[old.upperBound - 1].last != Self.newline, !new.isEmpty { new[new.count - 1].removeLast(end.count) }
            return lines.replaceSubrange(old, with: new)
        }
        guard !new.isEmpty else { return }
        finishLastLine()
        var at = range.upperBound
        if range.isEmpty, at > 0 { lines.insert(end, at: at); at += 1 }
        if at < lines.count { new.append(end) }
        lines.insert(contentsOf: new, at: at)
    }

    mutating func insert(_ text: String, at line: Int) {
        finishLastLine()
        lines.insert(Array(text.utf8) + ending, at: line)
    }

    /// Adds to the end, with an empty line before it.
    mutating func append(_ new: [String]) {
        finishLastLine()
        if let last = lines.last, !Self.text(last).allSatisfy(\.isWhitespace) { lines.append(ending) }
        lines += new.map { Array($0.utf8) + ending }
    }

    private mutating func finishLastLine() {
        if let last = lines.indices.last, lines[last].last != Self.newline { lines[last] += ending }
    }

    /// 1 to 6 for a heading, and its words.
    static func heading(_ line: String) -> (level: Int, text: String)? {
        let level = line.prefix { $0 == "#" }.count, rest = line.dropFirst(level)
        guard (1...6).contains(level), rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var words = rest.trimmingCharacters(in: .whitespaces)
        // Marks at the end close it only after a space: "# C#" is about C#.
        let open = words.reversed().drop { $0 == "#" }
        if open.isEmpty || open.first == " " || open.first == "\t" { words = String(open.reversed()) }
        return (level, words.trimmingCharacters(in: .whitespaces))
    }

    /// The first big heading that says something. What is between ``` is code.
    static func bigHeading(_ lines: [String]) -> (at: Int, text: String)? {
        var fence: String?
        for (i, line) in lines.enumerated() {
            let start = String(line.drop { $0 == " " }.prefix(3))
            if let open = fence { if start == open { fence = nil }; continue }
            if start == "```" || start == "~~~" { fence = start; continue }
            if let h = heading(line), h.level == 1, !h.text.isEmpty { return (i, h.text) }
        }
        return nil
    }

    /// Other words in a heading. Its marks, its spaces and how its line ends stay.
    mutating func setHeading(_ line: Int, _ words: String) {
        let old = lines[line], text = Self.text(old), marks = text.prefix { $0 == "#" }, gap = text.dropFirst(marks.count).prefix { $0 == " " || $0 == "\t" }
        let end = old.suffix(old.last == Self.newline ? (old.dropLast().last == 13 ? 2 : 1) : 0)
        let closes = words.hasSuffix("#") || text.dropFirst(marks.count).trimmingCharacters(in: .whitespaces).hasSuffix(" #")
        let new = String(marks) + (gap.isEmpty ? " " : String(gap)) + words + (closes ? " #" : "")
        var bytes: [UInt8] = old.starts(with: Self.mark) ? Self.mark : []
        bytes += Array(new.utf8)
        bytes += end
        lines[line] = bytes
    }
}

extension String {
    var trimmingEnd: String {
        var s = self[...]
        while let last = s.last, last == " " || last == "\t" { s.removeLast() }
        return String(s)
    }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// As much of YAML as the top of a note has: words, quoted words, long text and lists.
enum YAML {
    static func quoted(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if u.value < 32 || (0x7F...0x9F).contains(u.value) || [0x2028, 0x2029, 0xFEFF].contains(u.value) { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }

    static func value(_ first: String, _ more: [String]) -> MarkdownFile.Value? {
        let start = first.trimmingCharacters(in: .whitespaces), rest = more.map { $0.trimmingCharacters(in: .whitespaces) }
        switch start.first {
        case "|"?, ">"?: return .text(block(more, folds: start.first == ">"))
        case "["?:
            var all = ([start] + rest).joined(separator: " ")[...]
            return .list(flow(&all))
        case "\""?, "'"?:
            var all = ([start] + rest).joined(separator: " ")[...]
            return .text(scalar(&all, ends: []))
        case "{"?: return nil
        case nil, "#"?:
            let filled = rest.filter { !$0.isEmpty && !$0.hasPrefix("#") }
            if filled.isEmpty { return .text("") }
            if filled[0] == "-" || filled[0].hasPrefix("- ") {
                return .list(filled.filter { $0.hasPrefix("- ") }.map { var s = $0.dropFirst(2).drop { $0 == " " }; return scalar(&s, ends: []) })
            }
            // Fields inside a field aren't anything this reads.
            if MarkdownFile.key(of: filled[0]) != nil { return nil }
            return .text(filled.joined(separator: " "))
        default:
            var all = ([start] + rest.filter { !$0.isEmpty }).joined(separator: " ")[...]
            return .text(scalar(&all, ends: []))
        }
    }

    private static func block(_ lines: [String], folds: Bool) -> String {
        let indent = lines.filter { !$0.allSatisfy(\.isWhitespace) }.map { $0.prefix { $0 == " " }.count }.min() ?? 0
        let text = lines.map { String($0.dropFirst(indent)).trimmingEnd }
        guard folds else { return text.joined(separator: "\n").trimmed }
        return text.reduce(into: "") { out, l in
            if l.isEmpty { out += "\n" } else { out += (out.isEmpty || out.hasSuffix("\n") ? "" : " ") + l }
        }.trimmed
    }

    private static func flow(_ s: inout Substring) -> [String] {
        s = s.dropFirst()
        var out: [String] = []
        while true {
            s = s.drop { $0 == " " || $0 == "\t" || $0 == "," }
            guard let c = s.first, c != "]" else { return out }
            let before = s.count
            out.append(scalar(&s, ends: [",", "]"]))
            if s.count == before { return out }
        }
    }

    private static func scalar(_ s: inout Substring, ends: Set<Character>) -> String {
        var out = String.UnicodeScalarView()
        switch s.first {
        case "'"?:
            s = s.dropFirst()
            while let c = s.first {
                s = s.dropFirst()
                if c == "'" { if s.first == "'" { s = s.dropFirst() } else { break } }
                out.append(contentsOf: c.unicodeScalars)
            }
        case "\""?:
            var u = s.unicodeScalars.dropFirst()
            func hex(_ n: Int) -> UInt32 { let h = String(String.UnicodeScalarView(u.prefix(n))); u = u.dropFirst(n); return UInt32(h, radix: 16) ?? 0xFFFD }
            while let c = u.popFirst(), c != "\"" {
                guard c == "\\", let e = u.popFirst() else { out.append(c); continue }
                switch e {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "x": out.append(Unicode.Scalar(hex(2)) ?? "\u{FFFD}")
                case "U": out.append(Unicode.Scalar(hex(8)) ?? "\u{FFFD}")
                case "u":
                    var v = hex(4)
                    if (0xD800..<0xDC00).contains(v), u.starts(with: "\\u".unicodeScalars) { u = u.dropFirst(2); v = 0x10000 + (v - 0xD800) << 10 + (hex(4) &- 0xDC00) & 0x3FF }
                    out.append(Unicode.Scalar(v) ?? "\u{FFFD}")
                default: out.append(e)
                }
            }
            s = Substring(u)
        default:
            let end = s.firstIndex { ends.contains($0) } ?? s.endIndex
            var plain = s[..<end]
            if let note = plain.range(of: " #") { plain = plain[..<note.lowerBound] }
            s = s[end...]
            return plain.trimmingCharacters(in: .whitespaces)
        }
        return String(out)
    }
}
