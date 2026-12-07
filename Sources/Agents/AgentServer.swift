import Document
import Editing
import Foundation
import Transcription

/// Speaks MCP, one JSON message per line, so an AI program on this Mac can read transcripts and suggest cuts.
package final class AgentServer {
    private let library: () -> AgentLibrary
    private let folder: URL
    private let mayCut: () -> Bool
    private let patience: Double
    private var client = "An AI"

    /// `patience`: seconds to wait for the app to pick a note up.
    package init(library: @escaping () -> AgentLibrary, folder: URL, mayCut: @escaping () -> Bool, patience: Double = 5) {
        self.library = library
        self.folder = folder
        self.mayCut = mayCut
        self.patience = patience
    }

    private struct Wrong: Error { let text: String }

    /// nil: nothing to answer.
    package func answer(_ line: String) async -> String? {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
            return text(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "That isn't JSON."]])
        }
        // A notification, or an answer to something never asked.
        guard let id = message["id"], let method = message["method"] as? String else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        func reply(_ result: [String: Any]) -> String { text(["jsonrpc": "2.0", "id": id, "result": result]) }
        switch method {
        case "initialize":
            let name = (params["clientInfo"] as? [String: Any])?["name"] as? String ?? ""
            client = name.lowercased().contains("claude") ? "Claude" : name.isEmpty ? "An AI" : String(name.prefix(40))
            let known = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"], asked = params["protocolVersion"] as? String ?? ""
            return reply(["protocolVersion": known.contains(asked) ? asked : "2025-06-18", "capabilities": ["tools": [String: Any]()],
                          "serverInfo": ["name": "free-the-cam", "version": "1"], "instructions": Self.instructions])
        case "ping": return reply([:])
        case "tools/list": return reply(["tools": Self.tools])
        case "tools/call":
            let name = params["name"] as? String ?? "", given = params["arguments"] as? [String: Any] ?? [:]
            do {
                return reply(["content": [["type": "text", "text": try await call(name, given)]]])
            } catch {
                return reply(["content": [["type": "text", "text": (error as? Wrong)?.text ?? error.localizedDescription]], "isError": true])
            }
        default: return text(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "There is no \(method)."]])
        }
    }

    private func text(_ value: Any, pretty: Bool = false) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: Tools

    static let instructions = """
    Free the Cam is a recording app on this Mac. Its takes are videos of someone talking. Read a take's transcript with get_transcript, then put forward what to cut with suggest_cuts. \
    Suggestions show up in the app, where the person plays each one and decides. Times are seconds in the recording. Recordings are never changed.
    """

    private static var tools: [[String: Any]] {
        let string = ["type": "string"], number = ["type": "number"], int = ["type": "integer"], bool = ["type": "boolean"]
        func tool(_ name: String, _ about: String, _ properties: [String: Any] = [:], _ required: [String] = [], reads: Bool = true) -> [String: Any] {
            ["name": name, "description": about, "inputSchema": ["type": "object", "properties": properties, "required": required] as [String: Any],
             "annotations": ["readOnlyHint": reads, "destructiveHint": false, "openWorldHint": false]]
        }
        func about(_ type: [String: String], _ text: String) -> [String: Any] { type.merging(["description": text]) { $1 } }
        let take = about(string, "The take's id, from list_takes.")
        let cut: [String: Any] = ["type": "object", "properties": [
            "first_line": about(int, "First transcript line to cut. Use lines rather than times when you can."), "last_line": about(int, "Last transcript line to cut. The same as first_line if left out."),
            "start": about(number, "Instead of lines: where the cut starts, in seconds."), "end": about(number, "Instead of lines: where the cut ends, in seconds."),
            "reason": about(string, "Why, in at most ten plain words. The person reads this."),
        ] as [String: Any], "required": ["reason"]]
        let cuts: [String: Any] = ["take": take, "cuts": ["type": "array", "items": cut] as [String: Any]]
        return [
            tool("list_projects", "Lists the projects that takes are in."),
            tool("list_takes", "Lists takes, newest first.", ["project": about(string, "Only takes in this project.")]),
            tool("get_transcript", "What was said in a take, as numbered lines with times in seconds. Also which lines are cut already, what is suggested, what was said more than once, and filler words.",
                 ["take": take, "words": about(bool, "Also give each word with its time."), "from": about(number, "Only from this second."), "to": about(number, "Only up to this second.")], ["take"]),
            tool("suggest_cuts", "Suggests parts of a take to cut. They show up in the app for the person to accept or turn down. Nothing is cut.",
                 cuts.merging(["replace": about(bool, "Take back what you suggested for this take before.")]) { $1 }, ["take", "cuts"], reads: false),
            tool("apply_cuts", "Cuts parts of a take without asking. Only works if the person turned that on in Free the Cam's Settings. They can undo it. Use suggest_cuts unless they asked you to cut.", cuts, ["take", "cuts"], reads: false),
        ]
    }

    private func call(_ name: String, _ given: [String: Any]) async throws -> String {
        switch name {
        case "list_projects": return text(["projects": library().projects()], pretty: true)
        case "list_takes":
            let format = ISO8601DateFormatter(), all = library(), wanted = given["project"] as? String
            return text(["takes": all.takes().filter { wanted == nil || $0.project == wanted }.map { t -> [String: Any] in
                ["id": t.id, "title": t.title, "project": t.project, "recorded": format.string(from: all.date(t)), "seconds": round(t.length)]
            }], pretty: true)
        case "get_transcript": return try await transcript(given)
        case "suggest_cuts": return try await leave(given, apply: false)
        case "apply_cuts":
            guard mayCut() else { throw Wrong(text: "Cutting without asking is off. The person can turn on Let agents apply cuts directly in Free the Cam's Settings. Use suggest_cuts instead.") }
            return try await leave(given, apply: true)
        default: throw Wrong(text: "There is no tool called \(name).")
        }
    }

    private func find(_ given: [String: Any]) throws -> (AgentLibrary, AgentLibrary.Take) {
        let all = library(), id = given["take"] as? String ?? ""
        guard let take = all.takes().first(where: { $0.id == id }) else { throw Wrong(text: "There is no take \(id). Use list_takes to find its id.") }
        return (all, take)
    }

    private func heard(_ all: AgentLibrary, _ take: AgentLibrary.Take) async throws -> [Word] {
        guard let words = try await all.words(take) else { throw Wrong(text: "This take has no transcript yet. The person can open it in Free the Cam and click Transcript, then Make transcript.") }
        return words
    }

    private func transcript(_ given: [String: Any]) async throws -> String {
        let (all, take) = try find(given), words = try await heard(all, take), t = take.timeline
        let from = Self.double(given["from"]) ?? -1, to = Self.double(given["to"]) ?? .infinity
        func r(_ x: Double) -> NSDecimalNumber { .init(string: String(format: "%.2f", x)) }
        func inside(_ a: Double, _ b: Double) -> Bool { b > from && a < to }
        // Lines keep their numbers, whatever part is asked for and whatever is cut meanwhile.
        let lines = Tidy.lines(words).enumerated().filter { inside($1.start, $1.end) }.map { n, l -> [String: Any] in
            let mine = words.filter { $0.start >= l.start && $0.end <= l.end + 0.001 }, cut = mine.filter(t.isCut).count
            var out: [String: Any] = ["line": n, "start": r(l.start), "end": r(l.end), "text": l.text]
            if cut > 0 { out["cut"] = cut == mine.count ? "all" : "partly" }
            return out
        }
        func listed(_ cuts: [Timeline.Cut]) -> [[String: Any]] {
            cuts.filter { $0.fill == nil && $0.gone != true && inside($0.start, $0.end) }.map { ["start": r($0.start), "end": r($0.end), "why": $0.hint?.reason ?? $0.why] }
        }
        var out: [String: Any] = [
            "take": take.id, "title": take.title, "lines": lines, "cuts": listed(t.cuts.filter(\.on)), "suggested": listed(t.cuts.filter(\.isSuggestion)),
            "repeats": t.repeats(in: words, .init()).filter { inside($0.range.start, $0.range.end) }.map { s -> [String: Any] in
                ["start": r(s.range.start), "end": r(s.range.end), "said_again_at": r(s.hint.keep?.start ?? 0)]
            },
            "fillers": Transcript.fillers(in: words).filter { !t.isCut(words[$0.words.lowerBound]) && inside(words[$0.words.lowerBound].start, words[$0.words.upperBound - 1].end) }.map { f -> [String: Any] in
                ["start": r(words[f.words.lowerBound].start), "end": r(words[f.words.upperBound - 1].end), "text": words[f.words].map(\.text).joined(separator: " "), "sure": f.sure]
            },
        ]
        if given["words"] as? Bool == true { out["words"] = words.filter { inside($0.start, $0.end) }.map { [r($0.start), r($0.end), $0.text] as [Any] } }
        return text(out)
    }

    private static func double(_ x: Any?) -> Double? { (x as? NSNumber)?.doubleValue }
    private static func int(_ x: Any?) -> Int? { double(x).flatMap { $0.isFinite && abs($0) < 1e9 && $0 == $0.rounded() ? Int($0) : nil } }

    private func leave(_ given: [String: Any], apply: Bool) async throws -> String {
        let (all, take) = try find(given)
        guard let wanted = given["cuts"] as? [[String: Any]], !wanted.isEmpty, wanted.count <= 1000 else { throw Wrong(text: "Give 1 to 1000 cuts.") }
        var lines: [Tidy.Line]?
        var cuts: [AgentNote.Cut] = []
        for (n, c) in wanted.enumerated() {
            let reason = c["reason"] as? String ?? ""
            if let first = Self.int(c["first_line"]) {
                if lines == nil { lines = Tidy.lines(try await heard(all, take)) }
                let last = Self.int(c["last_line"]) ?? first
                guard let l = lines, first >= 0, first <= last, last < l.count else { throw Wrong(text: "Cut \(n + 1): there are no lines \(first) to \(last). Nothing was suggested.") }
                cuts.append(.init(start: l[first].start, end: l[last].end, reason: reason))
            } else if let start = Self.double(c["start"]), let end = Self.double(c["end"]), start >= 0, end > start, end.isFinite {
                cuts.append(.init(start: start, end: end, reason: reason))
            } else {
                throw Wrong(text: "Cut \(n + 1) needs first_line, or a start and a later end. Nothing was suggested.")
            }
        }
        let url = try AgentNote(take: take.id, from: client, apply: apply, replace: given["replace"] as? Bool ?? false, cuts: cuts).leave(in: folder)
        let until = Date().addingTimeInterval(patience)
        while Date() < until, FileManager.default.fileExists(atPath: url.path) { try await Task.sleep(for: .milliseconds(100)) }
        let n = cuts.count == 1 ? "1 part" : "\(cuts.count) parts"
        if FileManager.default.fileExists(atPath: url.path) { return "Left \(n) for Free the Cam. It takes them in once the app is open and this take isn't busy." }
        return apply ? "Sent \(n) to Free the Cam to cut. The person can undo it there." : "Suggested \(n). The person can check them in Free the Cam, in Items under Suggested. Nothing is cut yet."
    }
}
