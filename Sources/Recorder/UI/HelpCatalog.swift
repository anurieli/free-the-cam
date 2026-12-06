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
        .init(title: "Start here", note: "Recording and editing should be simple.", entries: [
            .init(name: "1. Record", text: "Press R to start, Space to pause and Cmd . to stop."),
            .init(name: "2. Go back and fix it", keys: ["E"],
                  text: "Messed up? Press E while recording or paused. Cut a part, record over it, add something you forgot, or clean up your voice. Press E again to keep recording."),
            .init(name: "3. Send it off", text: "Export the video and post it, or give it to your editor."),
            .init(name: "What it isn't", text: "This is recording software, not video editing software. It gets you the best raw footage, without the fidgeting."),
        ]),
        .init(title: "Recording", entries: [
            .init(name: "Record", keys: ["R"], text: "Starts a new take."),
            .init(name: "Pause, Resume", keys: ["Space"],
                  text: "Nothing is recorded while paused. Resume continues the same video with no gap."),
            .init(name: "Stop", keys: ["Cmd ."], text: "Ends the take and saves it."),
            .init(name: "Mute", keys: ["M"],
                  text: "The video keeps recording, with silence. It stays muted until you press M again."),
        ]),
        .init(title: "Screen and frame", note: "Record your screen while you talk. The camera and the screen are saved as separate videos, and Export puts them together.", entries: [
            .init(name: "Add screen", text: "Pick a screen, window or app to show."),
            .init(name: "Layouts", keys: ["1", "2", "3"],
                  text: "1 is just you. 2 floats the screen over you. 3 fills the picture with the screen and floats you on top. Switch any time, also while recording."),
            .init(name: "Move it", text: "Drag the floating rectangle to move it. Drag a corner to resize it. Moves made while recording are in the video."),
            .init(name: "From another app", keys: ["Control Option 1", "2", "3"],
                  text: "Switches layouts while you're in the app you're showing. Control Option Space pauses."),
            .init(name: "Frame", text: "Makes the video horizontal, vertical, or the camera's own shape. Pick it before recording, or change it later in the editor."),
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
        .init(title: "Takes", entries: [
            .init(name: "Projects", text: "Pick a project above the takes. New takes are saved in it. Each project is a folder."),
            .init(name: "Open a take", text: "Click it to play and edit it. Each one shows its length, size and folder."),
            .init(name: "More", text: "Right-click a take to rename it, move it to another project or put it in the Trash."),
        ]),
        .init(title: "Editing", note: "Edits are saved by themselves. Your recording is never changed.", entries: [
            .init(name: "Back to recording", keys: ["R"], text: "Goes back to the camera. Press it again to start a new take."),
            .init(name: "Keep recording", keys: ["E"], text: "Carries on from the end of this take, as one video."),
            .init(name: "Play, Pause", keys: ["Space"], text: "Plays the take with the cuts taken out."),
            .init(name: "Show original", keys: ["C"], text: "Plays everything you recorded, cuts included."),
            .init(name: "Cut in and Cut out", keys: ["I", "O"],
                  text: "Cuts from one point to another. Drag the red edges to adjust a cut, or turn it off in the list."),
            .init(name: "Split", keys: ["S"], text: "Splits the take where you are, so you can select one side."),
            .init(name: "Cut or Put back", keys: ["Delete"], text: "Cuts the part you clicked. If it's already cut, puts it back."),
            .init(name: "Retake", keys: ["N"],
                  text: "Records over the take from where you are, for as long as you talk. To pick the part first, use Cut in, or Split and click it. "
                      + "Press R to start and Cmd . when done. The original stays, so you can switch back in the list."),
            .init(name: "Insert", keys: ["A"], text: "Records a new part and adds it where you are. Nothing is cut."),
            .init(name: "Silence", keys: ["M"],
                  text: "Silences the voice and keeps the picture, for the part you clicked or from Cut in to here."),
            .init(name: "Clean", text: "Takes out rumble and room noise and evens out your voice. Turn it off to compare."),
            .init(name: "Cut long pauses", text: "Finds every silence of a second or more and cuts it."),
            .init(name: "Move around", keys: ["Left", "Right"], text: "One frame at a time. Add Shift for a second. Pinch the timeline to zoom."),
            .init(name: "Export", text: "Saves the edited video or just the voice, next to the recording."),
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
