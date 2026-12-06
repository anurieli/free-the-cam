import Foundation

/// A script on disk, as the editor opened it.
struct ScriptFile {
    let url: URL
    let text: String
    private let data: Data
    private let encoding: String.Encoding

    enum Failure: LocalizedError {
        case changed, encoding
        var errorDescription: String? {
            switch self {
            case .changed: return "This file was changed outside Free the Cam. Save your version as a new script instead."
            case .encoding: return "This file cannot store some of these characters. Save your version as a new script instead."
            }
        }
    }

    init(_ url: URL) throws {
        self.url = url
        data = try Data(contentsOf: url)
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
            encoding = .utf8
        } else {
            var found = String.Encoding.utf8
            text = try String(contentsOf: url, usedEncoding: &found)
            encoding = found
        }
    }

    /// Writes back to the same file, unless something else changed it meanwhile.
    func save(_ new: String) throws {
        let target = url.resolvingSymlinksInPath()  // an atomic write would replace a link
        guard try Data(contentsOf: target) == data else { throw Failure.changed }
        guard let out = new.data(using: encoding) else { throw Failure.encoding }
        try out.write(to: target, options: .atomic)
    }

    /// Never overwrites: a taken name gets a number.
    static func create(title: String, text: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = fileName(title)
        var number = 1
        while true {
            let url = folder.appendingPathComponent(number == 1 ? "\(name).md" : "\(name) \(number).md")
            do {
                try Data(text.utf8).write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                number += 1
            }
        }
    }

    static func fileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let clean = title.components(separatedBy: bad).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))
        return clean.isEmpty ? "Untitled script" : String(clean.prefix(80))
    }

    /// Where the reader's place lands after the lines were edited.
    static func place(of line: Int, from old: [String], to new: [String]) -> Int {
        guard old.indices.contains(line), !new.isEmpty else { return 0 }
        var removed = Set<Int>(), inserted: [Int] = []
        for change in new.difference(from: old) {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): inserted.append(offset)
            }
        }
        let kept = !removed.contains(line)
        var place = line - removed.filter { $0 < line }.count
        for offset in inserted.sorted() where offset < place || (kept && offset == place) { place += 1 }
        return min(place, new.count - 1)
    }
}
