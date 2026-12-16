import Document
import Foundation
import Jobs

extension AgentServer {
    static let searchFootage: [String: Any] = [
        "name": "search_footage",
        "description": "Finds clips in the person's own footage library, by what is in them and what is said in them. Search here first when you need B-roll. Each has its id, title, sections, tags, length in seconds, the videos it's used in, and the moments where the words are said, with start in seconds from the clip's own beginning. To lay one over a take, use set_layers with kind broll, clip as the id, and from where it starts. Only reads.",
        "inputSchema": ["type": "object", "properties": [
            "query": ["type": "string", "description": "A few words. Leave it out to list clips."],
            "section": ["type": "string", "description": "Only this section, like B-roll."],
            "not_used_yet": ["type": "boolean", "description": "Only clips that aren't in a video yet."],
            "limit": ["type": "integer", "description": "At most this many, up to 50. 20 if left out."],
        ] as [String: Any], "required": [String]()] as [String: Any],
        "annotations": ["readOnlyHint": true, "destructiveHint": false, "openWorldHint": false],
    ]

    static let makeClip: [String: Any] = [
        "name": "make_clip",
        "description": "Makes one short video clip with AI, without sound, for this job. It costs real money: OpenCam checks this job's limit first and asks the person if it's over it. Use it only when search_footage has nothing that fits, or when the person asked for a made clip. It takes a few minutes. The clip is put in this job's assets folder and marked Made by AI. Don't call may_spend or log its cost yourself.",
        "inputSchema": ["type": "object", "properties": [
            "prompt": ["type": "string", "description": "What the clip shows, in a few plain sentences: what is in it, how it moves, the light."],
            "seconds": ["type": "integer", "description": "How long, 3 to 15. No longer than you need: it costs by the second."],
            "shape": ["type": "string", "enum": ["16:9", "9:16", "1:1"], "description": "The video's shape."],
        ] as [String: Any], "required": ["prompt", "seconds", "shape"]] as [String: Any],
        "annotations": ["readOnlyHint": false, "destructiveHint": false, "openWorldHint": true],
    ]

    static let showClips: [String: Any] = [
        "name": "show_clips",
        "description": "Shows the person clips from their footage or takes of theirs, as pictures they can click. Call it when you found some for them, with the best first. It changes nothing.",
        "inputSchema": ["type": "object", "properties": [
            "clips": ["type": "array", "description": "At most 30.", "items": ["type": "object", "properties": [
                "id": ["type": "string", "description": "A clip's id from search_footage, or a take's from list_takes."],
                "start": ["type": "number", "description": "The moment that matters, in seconds from the clip's own beginning. Leave it out if it's all of it."],
                "note": ["type": "string", "description": "Why this one, in at most ten plain words."],
            ] as [String: Any], "required": ["id"]] as [String: Any]] as [String: Any],
        ] as [String: Any], "required": ["clips"]] as [String: Any],
        "annotations": ["readOnlyHint": true, "destructiveHint": false, "openWorldHint": false],
    ]

    func showClips(_ given: [String: Any]) throws -> String {
        guard let all = given["clips"] as? [[String: Any]], !all.isEmpty else { throw Wrong(text: "clips is a list, each with an id from search_footage or list_takes.") }
        let shown = try all.prefix(30).map { c -> Job.Shown in
            guard let id = (c["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty, id.count <= 1000 else { throw Wrong(text: "Each clip needs its id, from search_footage or list_takes.") }
            let start = (c["start"] as? NSNumber)?.doubleValue, note = (c["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .init(id: id, start: start.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }, note: note.isEmpty ? nil : String(Secrets.strip(note).prefix(200)))
        }
        if let answering { answering(shown) } else if let desk, desk.mine != nil {
            do { try desk.show(shown) } catch let t as JobTrouble { throw Wrong(text: t.text) }
        } else { throw Wrong(text: "Only a job that OpenCam runs can show clips.") }
        return "The person sees \(shown.count == 1 ? "it" : "them") now."
    }

    func searchFootage(_ given: [String: Any]) async throws -> String {
        guard let footage else { throw Wrong(text: "There is no footage library here.") }
        let query = (given["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), section = (given["section"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let limit = min(50, max(1, (given["limit"] as? NSNumber)?.intValue ?? 20))
        let hits: [FootageHit]
        do { hits = try await footage(.init(words: query, section: section, unused: given["not_used_yet"] as? Bool ?? false, limit: limit)) } catch {
            throw Wrong(text: Secrets.strip(error.localizedDescription))
        }
        func r(_ x: Double) -> NSDecimalNumber { .init(string: String(format: "%.2f", x.isFinite ? x : 0)) }
        return text(["clips": hits.prefix(limit).map { h -> [String: Any] in
            ["id": h.id, "title": h.title, "sections": h.sections, "tags": h.tags, "length": r(h.length), "used_in": h.usedIn, "moments": h.moments.map { ["start": r($0.start), "text": $0.text] as [String: Any] }]
        }], pretty: true)
    }

    func makeClip(_ given: [String: Any]) async throws -> String {
        guard let desk, let clips else { throw Wrong(text: "Only a job that OpenCam runs can make clips.") }
        guard let seconds = given["seconds"] as? NSNumber, seconds.doubleValue == seconds.doubleValue.rounded(), abs(seconds.doubleValue) < 1000 else { throw Wrong(text: "seconds is a whole number.") }
        do { return try await desk.makeClip(.init(prompt: given["prompt"] as? String ?? "", seconds: seconds.intValue, shape: given["shape"] as? String ?? ""), with: clips) } catch let t as JobTrouble { throw Wrong(text: t.text) }
    }
}
