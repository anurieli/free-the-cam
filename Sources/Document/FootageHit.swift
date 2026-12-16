import Foundation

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
