import Document
import Foundation

package extension FootageRoom {
    /// The library on this Mac, for an AI program: what is in the clips, and never where they are.
    static let searching: FootageSearching = { question in
        guard let tool = FootageTool() else { throw FootageTrouble.absent }
        return try await FootageRoom(tool).search(question)
    }

    func search(_ q: FootageQuestion) async throws -> [FootageHit] {
        do { return try await find(q) } catch FootageTrouble.said {
            // Footage's own words can have a drive or a folder in them.
            throw FootageTrouble.said("Footage can't be searched right now.")
        }
    }

    private func find(_ q: FootageQuestion) async throws -> [FootageHit] {
        let all = try await list(), words = LibrarySearch.words(q.words)
        let clips = (all.clips + all.elsewhere).filter { c in
            // An id with a slash is a path.
            // One on a drive that isn't plugged in would lay an empty picture over the video.
            !c.id.contains("/") && (c.file != nil || c.drive == nil) && (!q.unused || c.usedIn.isEmpty) && (q.section.map { s in c.sections.contains { LibrarySearch.plain($0) == LibrarySearch.plain(s) } } ?? true)
        }
        guard !words.isEmpty else { return clips.prefix(q.limit).map { Self.hit($0, []) } }
        // A Footage from before its transcripts could be read can still search them.
        let said = try? await transcripts(), first = said == nil ? (try? await moments(q.words)) ?? [:] : [:]
        let found = clips.enumerated().compactMap { i, c -> (words: Int, at: Int, hit: FootageHit)? in
            let lines = said?[c.id] ?? first[c.id].map { [$0] } ?? [], texts = lines.map { LibrarySearch.plain($0.text) }, about = LibrarySearch.about(c)
            let n = words.count { w in about.contains(w) || texts.contains { $0.contains(w) } }
            return n == 0 ? nil : (n, i, Self.hit(c, LibrarySearch.moments(words, in: lines, plain: texts)))
        }
        // Clips with every word, or else the ones with the most. Newest first among the same.
        let full = found.filter { $0.words == words.count }
        return (full.isEmpty ? found.sorted { ($0.words, $1.at) > ($1.words, $0.at) } : full).prefix(q.limit).map(\.hit)
    }

    private static func hit(_ c: LibraryClip, _ moments: [SaidLine]) -> FootageHit {
        .init(id: c.id, title: c.label, sections: c.sections, tags: c.tags, length: c.length, usedIn: c.usedIn, moments: moments.map { .init(start: $0.start, text: $0.text.trimmingCharacters(in: .whitespaces)) })
    }
}

package extension LibrarySearch {
    /// The lines with the most of the words, by time.
    static func moments(_ words: [String], in lines: [SaidLine], plain texts: [String], most: Int = 5) -> [SaidLine] {
        let counts = texts.map { t in words.count { t.contains($0) } }
        guard let top = counts.max(), top > 0 else { return [] }
        return Array(lines.indices.filter { counts[$0] == top }.prefix(most).map { lines[$0] })
    }
}
