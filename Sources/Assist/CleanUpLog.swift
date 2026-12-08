import Document
import Foundation

/// What Clean up, Cut Fillers and Cut Repeats did, one entry for each run, so a miss can be looked into. It stays on this Mac.
package enum CleanUpLog {
    /// Tests never write in the person's own log.
    package static let url = NSClassFromString("XCTestCase") == nil ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Recorder/clean-up.log")
        : FileManager.default.temporaryDirectory.appendingPathComponent("ftc-test-clean-up.log")
    package static let limit = 1_000_000

    package struct Cut: Equatable, Sendable {
        package let start: Double, end: Double
        package let kind: String, reason: String, words: String

        package init(start: Double, end: Double, kind: String, reason: String, words: String) {
            self.start = start
            self.end = end
            self.kind = kind
            self.reason = reason
            self.words = words
        }
    }

    /// The first words said in a stretch.
    package static func said(_ words: [Word], from start: Double, to end: Double, count: Int = 8) -> String {
        words.filter { $0.start >= start - 0.05 && $0.end <= end + 0.05 }.prefix(count).map(\.text).joined(separator: " ")
    }

    package static func entry(date: Date = Date(), take: String, what: String, engine: String, model: String?, effort: String?, words: Int, seconds: Double,
                              cuts: [Cut], error: String? = nil, notes: [String] = []) -> String {
        var lines = ["\(date.formatted(.iso8601)) \(what)", "take: \(take)", "engine: \(engine)" + (model.map { ", model: \($0)" } ?? "") + (effort.map { ", effort: \($0)" } ?? ""),
                     "words: \(words), seconds: \(String(format: "%.1f", seconds))"]
        lines += notes
        if let error { lines.append("error: \(error)") } else if cuts.isEmpty { lines.append("cut: nothing") }
        for c in cuts {
            lines.append("cut \(clock(c.start))-\(clock(c.end)) \(c.kind): \(c.reason) | \(c.words)")
        }
        return lines.joined(separator: "\n") + "\n\n"
    }

    static func clock(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t) / 60, t - Double(Int(t) / 60 * 60)) }

    /// Adds an entry. Past `limit`, the oldest entries go.
    package static func append(_ entry: String, to file: URL = url, limit: Int = CleanUpLog.limit) {
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        text += entry
        while text.utf8.count > limit, let end = text.range(of: "\n\n") {
            let rest = text[end.upperBound...]
            text = rest.isEmpty ? "" : String(rest)
            if rest.isEmpty { break }
        }
        if text.utf8.count > limit { text = String(text.suffix(limit / 2)) }
        try? Data(text.utf8).write(to: file, options: .atomic)
    }
}
