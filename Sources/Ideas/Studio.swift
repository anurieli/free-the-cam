import Darwin
import Foundation

/// The studio folder: one place for ideas, skills, styles and the log of every job. The person picks where it goes, and the app makes what is missing.
///
/// It is laid out after ICM, the Interpretable Context Methodology: each stage is a numbered folder, and plain Markdown files say where you are,
/// where to go and what to do there, so any AI program can work in it with nothing else to set up. See docs/FORMAT.md.
package struct Studio: Equatable, Sendable {
    package static let key = "studioFolder", name = "OpenCam", logs = "logs", config = "_config"

    /// One thing in the studio, for the list the person sees before anything is made.
    package struct Part: Equatable, Sendable, Identifiable {
        package enum What: String, Sendable { case idea, inProgress, published, skills, styles, config, logs }
        package var what: What
        /// The folder's name. Its own name if it was there before.
        package var name: String
        package var isThere: Bool
        package var id: String { what.rawValue }
    }

    package let root: URL
    /// It has stage folders already, so only what the app needs is added.
    package let wasThere: Bool
    package let parts: [Part]
    /// Guides that will be added, by their place in the studio. Never one that is there.
    package let guides: [String]

    package static func folder(_ defaults: UserDefaults) -> URL? { ContentFolders.folder(key, defaults) }

    private static let names: [(Part.What, [String])] = [
        (.idea, ["00-ideas", "01-ideas", "ideas"]), (.inProgress, ["01-in-progress", "02-in-progress", "in-progress"]), (.published, ["02-published", "03-published", "published"]),
        (.skills, ["skills"]), (.styles, ["styles"]), (.config, [config]), (.logs, [logs]),
    ]
    private static let stages: [Part.What] = [.idea, .inProgress, .published]

    // MARK: Looking

    /// What picking this place would do. Nothing is made yet. A folder that is a studio is used as it is, else it gets a folder named OpenCam.
    package static func look(at place: URL) -> Studio {
        if isStudio(place) || place.lastPathComponent == name { return Studio(place) }
        return Studio(place.appendingPathComponent(name, isDirectory: true))
    }

    /// Two stages, so that some other folder with one called "published" in it isn't taken for one.
    private static func isStudio(_ url: URL) -> Bool { stages.filter { existing($0, in: url) != nil }.count >= 2 }

    private static func existing(_ what: Part.What, in root: URL) -> String? {
        let there = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for wanted in names.first(where: { $0.0 == what })!.1 {
            guard let name = there.first(where: { $0.lowercased() == wanted }) else { continue }
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isFolder), isFolder.boolValue { return name }
        }
        return nil
    }

    private init(_ root: URL) {
        self.root = root
        let was = Self.isStudio(root)
        wasThere = was
        parts = Self.names.compactMap { what, names in
            if let name = Self.existing(what, in: root) { return Part(what: what, name: name, isThere: true) }
            // Someone who has a studio has their own place for their voice, and may have no skills or styles.
            if was, [.skills, .styles, .config].contains(what) { return nil }
            return Part(what: what, name: names[0], isThere: false)
        }
        let all = Self.texts(parts, was: was).map(\.path)
        func there(_ path: String) -> Bool { (try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(path).path)) != nil }
        // AGENTS.md and CLAUDE.md say the same thing to different programs. With one of them there, the person has said it already.
        let said = there("AGENTS.md") || there("CLAUDE.md")
        guides = all.filter { !there($0) && !(said && ["AGENTS.md", "CLAUDE.md"].contains($0)) }
    }

    /// There is something to make.
    package var adds: Bool { parts.contains { !$0.isThere } || !guides.isEmpty }

    package func url(_ what: Part.What) -> URL? { parts.first { $0.what == what }.map { root.appendingPathComponent($0.name, isDirectory: true) } }

    // MARK: Making

    /// Makes what is missing. Nothing that is there is changed, moved or replaced, also not if it came there a moment ago.
    package func make() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let top = try Folder(opening: root)
        for part in parts where !part.isThere && top.kind(part.name) == 0 { _ = try top.makeFolder(part.name) }
        let texts = Dictionary(Self.texts(parts, was: wasThere).map { ($0.path, $0.text) }) { a, _ in a }
        for path in guides {
            let bits = path.split(separator: "/").map(String.init), name = bits.last!
            // A folder that is a link leads out of the studio. It is read, and gets nothing.
            guard let folder = bits.count == 1 ? top : try? top.inside(bits[0]), folder.kind(name) == 0, let text = texts[path] else { continue }
            try folder.create(name, Data(text.utf8), like: nil)
        }
        top.sync()
    }

    /// The app reads from here from now on. A skills or styles folder picked before stays if the studio has none.
    package func use(_ defaults: UserDefaults) {
        defaults.set(root.path, forKey: Self.key)
        for (what, key) in [(Part.What.idea, ContentFolders.idea), (.inProgress, ContentFolders.inProgress), (.published, ContentFolders.published), (.skills, ContentFolders.skills), (.styles, ContentFolders.styles)] {
            if let url = url(what) { defaults.set(url.path, forKey: key) }
        }
    }

    // MARK: The guides

    private static func texts(_ parts: [Part], was: Bool) -> [(path: String, text: String)] {
        func name(_ w: Part.What) -> String? { parts.first { $0.what == w }?.name }
        let idea = name(.idea)!, doing = name(.inProgress)!, out = name(.published)!, logs = name(.logs)!
        let voice = name(.config).map { "| ../\($0)/voice.md | Full file | How this person sounds |\n| ../\($0)/rules.md | Full file | What always holds |\n" } ?? ""
        var all: [(String, String)] = [
            ("AGENTS.md", """
            # Studio

            Where someone who makes videos keeps their ideas, from the first thought to the finished video. OpenCam, the app they record and edit in, reads and writes here too.

            The layout follows ICM, the Interpretable Context Methodology: numbered folders are the stages, and each has a CONTEXT.md that says what to read, what to do and what to leave behind. Read CONTEXT.md here next, then only the one of the stage you work in.

            - One idea is one Markdown file, or one folder with an index.md and all that belongs to it.
            - The folder an idea is in is its stage. Move the whole idea to move it on.
            - Keep the fields at the top of an idea that start with `ftc_`. OpenCam finds its takes and jobs by them.
            - Never delete an idea, and never change what the person wrote without being asked.
            - Recordings aren't here. OpenCam keeps them, and never changes one.

            """),
            ("CLAUDE.md", "@AGENTS.md\n"),
            ("CONTEXT.md", """
            # Where to go

            | What you want to do | Go to |
            |---|---|
            | Keep a new idea, or work one out | \(idea)/CONTEXT.md |
            | Write the script, record or edit | \(doing)/CONTEXT.md |
            | Note where a video went out | \(out)/CONTEXT.md |
            \(name(.config).map { "| Learn how this person sounds, and their rules | \($0)/ |\n" } ?? "")\(name(.skills).map { "| See how a kind of job is done | \($0)/<name>/SKILL.md |\n" } ?? "")\(name(.styles).map { "| Give a video a certain look | \($0)/<name>/STYLE.md |\n" } ?? "")| See what was made, step by step, and what it cost | \(logs)/ |

            """),
            ("\(idea)/CONTEXT.md", contract("New ideas", """
            | What was said or pasted | The whole thing | The idea itself |
            | ../\(doing)/ and ../\(out)/ | Titles only | So no idea is here twice |
            """, ["Look for the idea in all three stages first. If it's there, add to that one.", "Write the thought in the person's own words, under a title of a few words.", "Say where it came from, if you know: a link, a person, a recording."],
            "| The idea | <name>.md, or <name>/index.md | Title, thought, where it came from |", "The person picks which idea to make. Don't move one on by yourself.")),
            ("\(doing)/CONTEXT.md", contract("In progress", "| The idea | Full file | The thought, the script and what is linked |\n" + voice, ["Write the script under a heading that says Script. Keep the thought above it.", "The person records it in OpenCam, which links the take to the idea.", "Edit with OpenCam's tools, as a job, so every step is in ../\(logs)/."],
            "| The script | In the idea's file, under Script | Plain words, to read out loud |\n| The video | With its take, in OpenCam | Linked in the idea |", "The person reads the script before recording, and looks at the video before it goes out.")),
            ("\(out)/CONTEXT.md", contract("Published", "| The idea | Full file | What was made |\n| The finished video | With its take, in OpenCam | What went out |\n", ["Move the idea here once its first video is out.", "Write down where and when it went out, with the link."],
            "| Where it went | In the idea's file | Date, place, link |", "Only the person posts. Never post, send or publish anything.")),
            ("\(logs)/CONTEXT.md", """
            # Logs

            One file for each job OpenCam ran: what was asked, every step, the files, what it cost and what came out. OpenCam writes them when a job ends. Passwords and keys that can be recognized are taken out.

            Read one to learn what was tried before. Don't change them: when a job goes on, OpenCam writes its file again.

            """),
        ]
        if let config = name(.config), !was {
            all.append(("\(config)/voice.md", "# Voice\n\nHow you sound. Claude reads this before it writes for you. Replace these lines with your own.\n\n- Words you use, and words you never use:\n- Who you talk to:\n- Two or three things you wrote or said that sound like you:\n"))
            all.append(("\(config)/rules.md", "# Rules\n\nWhat always holds for your videos. Claude reads this before every job. Replace these lines with your own.\n\n- How long a short may be:\n- Fonts, colors and captions:\n- What never goes in a video:\n"))
        }
        return all
    }

    /// Each stage has the same three parts, and where the person looks before it goes on.
    private static func contract(_ title: String, _ inputs: String, _ process: [String], _ outputs: String, _ check: String) -> String {
        """
        # \(title)

        ## Inputs

        | What | How much | Why |
        |---|---|---|
        \(inputs.trimmingCharacters(in: .newlines))

        ## Process

        \(process.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n"))

        ## Outputs

        | What | Where | Form |
        |---|---|---|
        \(outputs)

        ## Checkpoint

        \(check)

        """
    }
}
