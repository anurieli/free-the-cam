/// Every explanation in the How to card. docs/CAPABILITIES.md carries the same text, checked by a test.
struct HelpSection {
    struct Entry {
        let name: String
        var keys: [String] = []
        let text: String
    }

    let title: String
    var note: String?
    let entries: [Entry]
}

enum HelpCatalog {
    static let sections: [HelpSection] = [
        .init(title: "Recording", entries: [
            .init(name: "Record", keys: ["R"], text: "Starts a new take."),
            .init(name: "Pause, Resume", keys: ["Space"],
                  text: "Nothing is recorded while paused. Resume continues the same video with no gap."),
            .init(name: "Stop", keys: ["Cmd ."], text: "Ends the take and saves it."),
            .init(name: "Mute", keys: ["M"],
                  text: "The video keeps recording, with silence. It stays muted until you press M again."),
        ]),
        .init(title: "Marking mistakes",
              note: "These buttons leave notes for the edit. They never cut or delete any video. They work during a take, paused or not.",
              entries: [
            .init(name: "Scrap", keys: ["X"],
                  text: "Press it right after you flub a sentence to mark that sentence to cut. It goes back to your last pause in talking, or 10 seconds if it finds none."),
            .init(name: "Cut in", keys: ["I"],
                  text: "Marks where a bad part starts. Press Cut out where it ends."),
            .init(name: "Cut out", keys: ["O"], text: "Marks where the bad part ends. Press Cut in first."),
            .init(name: "Back line", keys: ["B"],
                  text: "Redo a line of your script. The script goes back one line, and your last try at that line is marked to cut. To go back further, click an earlier line."),
            .init(name: "Star", keys: ["K"], text: "Marks a moment you liked."),
            .init(name: "Undo", keys: ["Cmd Z"], text: "Removes the last mark."),
            .init(name: "Adjust a mark", keys: ["Option Left", "Option Right"],
                  text: "A new mark has a white outline for 6 seconds. These keys move its start, and adding Shift moves its end. You can also drag marks on the timeline during a take."),
            .init(name: "Change what a button does",
                  text: "Right-click Scrap, Cut in, Cut out or Back line to set how far it goes."),
        ]),
        .init(title: "Script", entries: [
            .init(name: "New Script", keys: ["Cmd N"], text: "Type or paste a script."),
            .init(name: "Edit Script", keys: ["Cmd E"], text: "Change the script on screen. Stop the take first."),
            .init(name: "Open Script", keys: ["Cmd O"],
                  text: "Opens a text or Markdown file. Recent ones are in the Script menu."),
            .init(name: "Script: side, top, off", keys: ["T"],
                  text: "Shows the script beside the picture, over the top of it, or not at all."),
            .init(name: "Move a line", keys: ["Up", "Down"], text: "Moves without marking a cut. You can also click a line."),
            .init(name: "Text size", keys: ["+", "-"], text: "Makes the script bigger or smaller."),
        ]),
        .init(title: "Follow Voice",
              note: "Follow Voice moves the script for you as you read it aloud. It never starts, stops or changes the recording. You need a script open. It listens on this Mac only, in English.",
              entries: [
            .init(name: "Turn it on or off", keys: ["V"],
                  text: "The switch is above the script. It starts off. It only moves forward, and the arrow keys always work too."),
            .init(name: "Before recording", text: "It follows you, so you can rehearse."),
            .init(name: "While recording",
                  text: "It follows you and notes when you said each line, so Back line knows what to mark."),
            .init(name: "While paused",
                  text: "It keeps listening. Reading the script aloud still moves it, so turn Follow Voice off if you don't want that."),
            .init(name: "While muted", text: "Same as paused: your sound isn't recorded, but Follow Voice still hears you."),
        ]),
    ]

    /// The tooltip for a control, by entry name.
    static func tip(_ name: String) -> String {
        let found = sections.flatMap(\.entries).first { $0.name == name }
        assert(found != nil, "No help for \(name)")
        let settings = ["Scrap", "Cut in", "Cut out", "Back line"].contains(name) ? " Right-click for settings." : ""
        return (found?.text ?? "") + settings
    }

    static let voiceTip = "Listens to the mic on this Mac, finds your place in the script and scrolls to it. "
        + "It never records or cuts anything. When it's on, it listens all the time: before a take, recording, paused or muted."

    static var markdown: String {
        sections.map { section in
            var lines = ["### \(section.title)", ""]
            if let note = section.note { lines += [note, ""] }
            lines += section.entries.map { entry in
                let keys = entry.keys.isEmpty ? "" : " (" + entry.keys.map { "`\($0)`" }.joined(separator: ", ") + ")"
                return "- **\(entry.name)**\(keys): \(entry.text)"
            }
            return lines.joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }
}
