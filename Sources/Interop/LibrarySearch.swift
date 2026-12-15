import Foundation

/// Finds clips by their words, and the moment those words were said.
package enum LibrarySearch {
    package struct Hit: Equatable, Sendable {
        package let clip: LibraryClip
        /// Where in the clip the words were said. nil: they are only in its title, tags and so on.
        package let moment: SaidLine?

        package init(clip: LibraryClip, moment: SaidLine?) {
            self.clip = clip
            self.moment = moment
        }
    }

    /// Plain letters and numbers, so "Café" is found by "cafe" and "T-shirt" by "tshirt".
    package static func plain(_ s: String) -> String {
        String(s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " })
    }

    package static func words(_ query: String) -> [String] { plain(query).split(separator: " ").map(String.init) }

    /// What a clip is searched by, apart from what was said.
    package static func about(_ c: LibraryClip) -> String {
        var all: [String] = [c.label, c.name, c.title ?? "", c.summary ?? "", c.camera, c.idea ?? ""]
        for more in [c.tags, c.sections, c.topics, c.people, c.places] { all += more }
        return plain(all.joined(separator: " "))
    }

    /// The moment the words were said: the whole phrase if it is there, else the line with the most of them.
    /// A phrase often runs over two lines, so a line is also read with the next one.
    package static func moment(_ words: [String], in lines: [SaidLine], plain texts: [String]) -> SaidLine? {
        guard !words.isEmpty else { return nil }
        let phrase = words.joined(separator: " ")
        if let i = texts.firstIndex(where: { $0.contains(phrase) }) { return lines[i] }
        if words.count > 1 {
            for i in texts.indices.dropLast() where (texts[i] + " " + texts[i + 1]).contains(phrase) { return lines[i] }
        }
        var best: (count: Int, at: Int)?
        for (i, text) in texts.enumerated() {
            let n = words.count { text.contains($0) }
            if n > (best?.count ?? 0) { best = (n, i) }
        }
        return best.map { lines[$0.at] }
    }

    /// Clips where every word is somewhere: about it, or said in it.
    package static func find(_ query: String, in clips: [LibraryClip], said: [String: [SaidLine]], plainSaid: [String: [String]]) -> [Hit] {
        let words = words(query)
        guard !words.isEmpty else { return clips.map { Hit(clip: $0, moment: nil) } }
        return clips.compactMap { clip in
            let about = about(clip), lines = said[clip.id] ?? [], texts = plainSaid[clip.id] ?? []
            guard words.allSatisfy({ w in about.contains(w) || texts.contains { $0.contains(w) } }) else { return nil }
            return Hit(clip: clip, moment: moment(words, in: lines, plain: texts))
        }
    }
}
