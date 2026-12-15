import Foundation
import Jobs

/// A clip of the person's own footage, as an AI program may see it: what's in it, and never where it is.
package struct FootageHit: Equatable, Sendable {
    package struct Moment: Equatable, Sendable {
        package var start: Double
        package var text: String
        package init(start: Double, text: String) {
            self.start = start
            self.text = text
        }
    }

    package var id: String
    package var title: String
    package var sections: [String]
    package var tags: [String]
    package var length: Double
    /// Titles of the videos it's in.
    package var usedIn: [String]
    /// Where the words were said.
    package var moments: [Moment]

    package init(id: String, title: String, sections: [String] = [], tags: [String] = [], length: Double, usedIn: [String] = [], moments: [Moment] = []) {
        self.id = id
        self.title = title
        self.sections = sections
        self.tags = tags
        self.length = length
        self.usedIn = usedIn
        self.moments = moments
    }
}

package struct FootageQuestion: Equatable, Sendable {
    package var words: String
    package var section: String?
    /// Only clips that aren't in a video yet.
    package var unused = false
    package var limit = 20
    package init(words: String, section: String? = nil, unused: Bool = false, limit: Int = 20) {
        self.words = words
        self.section = section
        self.unused = unused
        self.limit = limit
    }
}

/// Looks in the footage library. What goes wrong is said in words for the person.
package typealias FootageSearching = @Sendable (FootageQuestion) async throws -> [FootageHit]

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
        "description": "Makes one short video clip with AI, without sound, for this job. It costs real money: Free the Cam checks this job's limit first and asks the person if it's over it. Use it only when search_footage has nothing that fits, or when the person asked for a made clip. It takes a few minutes. The clip is put in this job's assets folder and marked Made by AI. Don't call may_spend or log its cost yourself.",
        "inputSchema": ["type": "object", "properties": [
            "prompt": ["type": "string", "description": "What the clip shows, in a few plain sentences: what is in it, how it moves, the light."],
            "seconds": ["type": "integer", "description": "How long, 3 to 15. No longer than you need: it costs by the second."],
            "shape": ["type": "string", "enum": ["16:9", "9:16", "1:1"], "description": "The video's shape."],
        ] as [String: Any], "required": ["prompt", "seconds", "shape"]] as [String: Any],
        "annotations": ["readOnlyHint": false, "destructiveHint": false, "openWorldHint": true],
    ]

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
        guard let desk, let clips else { throw Wrong(text: "Only a job that Free the Cam runs can make clips.") }
        guard let seconds = given["seconds"] as? NSNumber, seconds.doubleValue == seconds.doubleValue.rounded(), abs(seconds.doubleValue) < 1000 else { throw Wrong(text: "seconds is a whole number.") }
        do { return try await desk.makeClip(.init(prompt: given["prompt"] as? String ?? "", seconds: seconds.intValue, shape: given["shape"] as? String ?? ""), with: clips) } catch let t as JobTrouble { throw Wrong(text: t.text) }
    }
}
