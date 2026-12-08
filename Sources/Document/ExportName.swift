import Foundation

/// How exports are named: the take's file name, a version, and the title the person gave the take, so they are easy to recognize.
package enum ExportName {
    /// The longest a title is, in letters.
    package static let longest = 60

    /// The title as it goes in a file name. nil: there is none, or it is only the take's own file name.
    package static func safe(_ title: String?, take: String) -> String? {
        guard let title else { return nil }
        let bad = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "/:\\"))
        var text = String(title.unicodeScalars.map { bad.contains($0) ? " " : Character($0) })
        text = text.split(whereSeparator: { $0 == " " }).joined(separator: " ")
        while text.hasPrefix(".") { text.removeFirst() }
        text = String(text.prefix(longest)).trimmingCharacters(in: .whitespaces)
        while text.hasPrefix(".") { text.removeFirst() }
        guard !text.isEmpty, text.caseInsensitiveCompare(take) != .orderedSame else { return nil }
        return text
    }

    /// The title the person gave a take, if they did.
    package static func title(of movie: URL) -> String? {
        let title = (try? Edit.load(for: movie))?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return title?.isEmpty == false ? title : nil
    }

    /// ` - My Title`, or nothing.
    package static func suffix(_ title: String?, take: String) -> String {
        safe(title, take: take).map { " - \($0)" } ?? ""
    }

    /// One more than the highest version of `stem` (like `REC_1_raw_v`) in a folder, whatever follows its number. `REC_1` never counts `REC_12`.
    package static func next(_ stem: String, in folder: URL) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let highest = names.compactMap { name -> Int? in
            guard name.hasPrefix(stem) else { return nil }
            let digits = name.dropFirst(stem.count).prefix { $0.isASCII && $0.isNumber }
            return Int(digits)
        }.max() ?? 0
        return highest + 1
    }
}
