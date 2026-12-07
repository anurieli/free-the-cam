import Document
import Editing
import Transcription

/// Every explanation in the How to card. docs/CAPABILITIES.md carries the same text, checked by a test.
struct HelpSection {
    struct Entry {
        let name: String
        var keys: [String] = []
        let text: String
    }

    let title: String
    /// Which part of the app it is about.
    let group: String
    var note: String?
    let entries: [Entry]
}

enum HelpCatalog {
    static let sections: [HelpSection] = [
        .init(title: "Start here", group: "Start here", note: "Recording and editing should be simple.", entries: [
            .init(name: "1. Record", text: "Pick your camera and mic at the top. Press R to start, Space to pause and Cmd . to stop."),
            .init(name: "2. Go back and fix it", keys: ["E"],
                  text: "Messed up? Press E while recording or paused. Cut a part, record over it, add something you forgot, or clean up your voice. Press E again to keep recording."),
            .init(name: "3. Send it off", text: "Export the final video and post it, or export a raw package for your editor."),
            .init(name: "4. Not sure what something does?", keys: ["?"], text: "Rest the mouse on it to find out. Then press ? to read more about it here."),
            .init(name: "What it isn't", text: "This is recording software, not video editing software. It gets you the best raw footage, without the fidgeting."),
        ]),
        .init(title: "What's new", group: "Start here", note: "The last few versions. The full list is in the changelog on GitHub.", entries: [
            .init(name: "Version 1.18", text: "Transcripts are better. They keep your ums and repeats, so you can cut them, and a 17-minute take takes seconds. For an older take, click Make it again above its transcript."),
            .init(name: "Version 1.17", text: "When you delete a take that Footage has too, you pick whether it goes only from Free the Cam or everywhere."),
            .init(name: "Version 1.16", text: "Clean up and Find fillers can use your ChatGPT plan, with no key, or your own models in Ollama. Pick one in Settings."),
            .init(name: "Version 1.15", text: "Find fillers now understands what you said, instead of using a list of words. Clean up and fillers can use your Claude plan, with no key. And Settings can connect Claude with one click."),
            .init(name: "Version 1.14", text: "The camera and mic go off when you're not recording. Click the picture to turn them on, or press R. And if your picture is the wrong way around, use Flip Picture."),
            .init(name: "Version 1.13", text: "Let Claude on your Mac read your transcripts and suggest cuts. Set it up in Settings, under Agents."),
            .init(name: "Version 1.12", text: "Clean up reads your transcript and suggests what to cut. Find repeats spots what you said twice. Both are in Items."),
            .init(name: "Version 1.9", text: "While recording or paused, scroll back on the recording bar, zoom, or click Whole take to see everything. Click an older sentence and cut it."),
            .init(name: "Version 1.8", text: "Filming on your camera's own card? Pick Camera records to its own card in the camera menu. Your takes wait for the camera's file, and Free the Cam offers to attach it when it turns up."),
            .init(name: "Version 1.7", text: "Import videos from a camera card, Footage or anywhere else. Or put your camera's own video in place of the picture recorded here, lined up by sound."),
            .init(name: "Version 1.6", text: "Right-click a take or project to show, save, send, move or trash it. Takes go to Footage only when you send them. Export warns you before it leaves out most of a take."),
            .init(name: "Version 1.5", text: "Record over and Insert stay in the editor. They ask first, then you watch the new part grow on the timeline. Stop, and it's in."),
            .init(name: "Version 1.4", text: "Your words show on the recording bar as you talk, and Scrap shows which ones it will cut before you press it. Press it again to go back another sentence."),
            .init(name: "Version 1.3", text: "Drag parts of your take into another order, or duplicate them. Drag a part's edges to make it shorter. Hide your cuts with H, and zoom with the slider beside the timeline."),
            .init(name: "Version 1.2", text: "Everything fits in the window, whatever its size. Click a take's name to rename it. The panel at the right is now Items: pick a type and change one or many at once."),
            .init(name: "Version 1.1.4", text: "Continue recording always adds to the end. Insert adds a part without removing anything. Record over replaces one, and used to be called Retake. You see the new part grow while you record it."),
            .init(name: "Version 1.1.3", text: "Switch screens or resize a window while recording, and each one stays sharp."),
            .init(name: "Version 1.1", text: "Restart and cancel a recording, edit your script while you record, add or remove a shared screen at any time, and blurs that follow the mouse."),
        ]),
        .init(title: "Basic controls", group: "Recording", entries: [
            .init(name: "Record", keys: ["R"], text: "Starts a new take. You don't have to wait for the last one to be copied or sent."),
            .init(name: "Pause, Resume", keys: ["Space"],
                  text: "Nothing is recorded while paused. Resume continues the same video with no gap."),
            .init(name: "Stop", keys: ["Cmd ."], text: "Ends the take and saves it."),
            .init(name: "Restart", keys: ["Cmd R"], text: "Throws away what you're recording and starts again right away, from the top of your script. The old try goes to the Trash."),
            .init(name: "Cancel recording", keys: ["Cmd Delete"], text: "Stops and doesn't keep it. Your script goes back to the top. The recording goes to the Trash, and you can click Put it back."),
            .init(name: "Mute", keys: ["M"],
                  text: "The video keeps recording, with silence. It stays muted until you press M again."),
            .init(name: "Camera, mic and format", text: "The menus at the top pick your camera and mic. The picture is never scaled. You can't change them during a take."),
            .init(name: "Camera settings", text: "Click Picture, beside the mic menu, to pick the size, frames a second and type. Only what your camera offers is listed. Auto uses the best picture, and tries a smaller one if nothing arrives. A green dot means the picture is arriving. Reconnect camera starts it again."),
            .init(name: "Camera on and off", text: "To save battery, the camera and mic are only on while you record, or after you turn them on. Click the black picture to see yourself before a take, or just press R: it starts as soon as the camera is ready. They go off after a take, when you edit, when the window is hidden, and after 2 minutes without a click or key."),
            .init(name: "Mirror", text: "In the Picture panel. Flips what this camera shows left to right, for new takes. The recording isn't changed, so Flip Picture takes it back."),
            .init(name: "No picture", text: "Click Reconnect. If that doesn't help, turn the camera off, unplug it, wait 10 seconds, plug it in and turn it on. On an Osmo, tap Webcam on its screen. Copy Camera Details, in the Help menu, copies what the camera was asked for and what it sends."),
            .init(name: "Levels", text: "The bar at the bottom right is how loud you are. If it says CLIP, you're too loud: turn the mic down or move back. Drops are frames the Mac couldn't keep up with. There should be none."),
            .init(name: "Frame", text: "Makes the video horizontal, vertical, or the camera's own shape. Pick it before recording, or change it later in the editor."),
        ]),
        .init(title: "Screen sharing", group: "Recording", note: "Record your screen while you talk. There are two ways to show it, and you can switch at any time, even while recording.", entries: [
            .init(name: "Add screen", text: "Click it above the picture and pick a screen, window or app. A window or app is best: a whole screen can show Free the Cam too. The box takes the window's shape. The size it's recorded at is at the right."),
            .init(name: "Screen over me", keys: ["2"], text: "You fill the picture, and your screen floats over you in a rounded rectangle."),
            .init(name: "Me over screen", keys: ["3"], text: "Your screen fills the picture, and you move down to the bottom."),
            .init(name: "Fill", text: "With you over the screen: your screen covers the whole picture, and its edges may be cut off. Off shows all of it."),
            .init(name: "Just me", keys: ["1"], text: "Hides the screen. Press 2 or 3 to bring it back."),
            .init(name: "Remove screen", text: "The X on your screen, or right-click it for more. You can add, change or remove a screen while recording, and the video goes on."),
            .init(name: "Move it", text: "Drag the floating rectangle to move it, or a corner to resize it. Moves you make while recording are in the video."),
            .init(name: "From another app", keys: ["Control Option 1", "2", "3"],
                  text: "Switches while you're in the app you're showing. Control Option Space pauses."),
            .init(name: "Change it later", text: "Open the take. On the Screen row of the timeline, drag the ends of a bar to change when your screen shows, or right-click for the layout."),
            .init(name: "What gets saved", text: "Two separate videos, you and your screen. Export puts them together."),
        ]),
        .init(title: "Reading a script", group: "Recording", note: "Show your script while you record. To write or change one, see Script.", entries: [
            .init(name: "Open Script", keys: ["Cmd O"],
                  text: "Opens a text or Markdown file. Recent ones are in the Script menu."),
            .init(name: "Script: side, top, off", keys: ["T"],
                  text: "Shows the script beside the picture, over the top of it, or not at all."),
            .init(name: "Move a line", keys: ["Up", "Down"], text: "Moves without marking a cut. You can also click a line."),
            .init(name: "Text size", keys: ["+", "-"], text: "Makes the script larger or smaller. The two letter buttons above the script do the same."),
        ]),
        .init(title: "Follow Voice", group: "Recording",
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
        .init(title: "Marking mistakes", group: "Recording",
              note: "These buttons leave notes for the edit. They never cut or delete any video. They work during a take, paused or not.",
              entries: [
            .init(name: "Scrap", keys: ["X"],
                  text: "Press it right after you flub a sentence to mark that sentence to cut. Press it again right away to go back another sentence. The red dashes on the recording bar show what it cuts. If it can't find where the sentence starts, it cuts 10 seconds."),
            .init(name: "The recording bar",
                  text: "Your video as you record it. Each blue block is a sentence, with your words in it. Red is cut, gray is muted, a yellow line is where you paused. The thin bar below is the whole take. Words need macOS 26. Without them you see your sound."),
            .init(name: "See the whole take", keys: ["Cmd 0", "Cmd +", "Cmd -"], text: "While recording or paused, scroll on the recording bar to look back, or drag the thin bar below it. Pinch or use the slider to zoom. Whole take shows everything so far. Back to live follows what you're recording again."),
            .init(name: "Cut an older part", keys: ["Delete"], text: "Click a sentence on the recording bar, or drag over any part of it. Its words show below. Click Cut this, or press Delete. Cmd Z puts it back. Scrap still cuts the last thing you said."),
            .init(name: "Cut in", keys: ["I"],
                  text: "Marks where a bad part starts. Press Cut out where it ends."),
            .init(name: "Cut out", keys: ["O"], text: "Marks where the bad part ends. Press Cut in first."),
            .init(name: "Back line", keys: ["B"],
                  text: "Redo a line of your script. The script goes back one line, and your last try at that line is marked to cut. To go back further, click an earlier line."),
            .init(name: "Star", keys: ["K"], text: "Marks a moment you liked."),
            .init(name: "Undo", keys: ["Cmd Z"], text: "Takes back your last mark or layout change. Shift Cmd Z does it again."),
            .init(name: "Adjust a mark", keys: ["Option Left", "Option Right"],
                  text: "A new mark has a white outline for 6 seconds. These keys move its start, and adding Shift moves its end. You can also drag marks on the timeline during a take."),
            .init(name: "Change what a button does",
                  text: "Right-click Scrap, Cut in, Cut out or Back line to set how far it goes."),
        ]),
        .init(title: "Editing basics", group: "Editing", note: "Edits are saved by themselves. Your recording is never changed.", entries: [
            .init(name: "Back to recording", keys: ["R"], text: "Goes back to the camera. Press it again to start a new take."),
            .init(name: "Play, Pause", keys: ["Space"], text: "Plays the take with the cuts taken out."),
            .init(name: "Show original", keys: ["C"], text: "Plays everything you recorded, cuts included."),
            .init(name: "Cut in and Cut out", keys: ["I", "O"],
                  text: "Cuts from one point to another. Drag the red edges to adjust a cut, or turn it off in the Items panel."),
            .init(name: "Split", keys: ["S"], text: "Splits the take where you are, so you can select one side."),
            .init(name: "Delete or Put back", keys: ["Delete"], text: "Deletes the part you clicked. If you clicked a red cut, puts it back."),
            .init(name: "Undo an edit", keys: ["Cmd Z"], text: "Takes back your last change, even one you recorded over, and even after you quit. Shift Cmd Z does it again. You get 10 steps, or more in Settings."),
            .init(name: "Silence", keys: ["M"],
                  text: "Silences the voice and keeps the picture, for the part you clicked or from Cut in to here."),
            .init(name: "Picture and Voice", text: "The switches beside the timeline turn each one off, here and in the export. The slider is how loud your voice is."),
            .init(name: "Clean", text: "Takes out rumble and room noise and evens out your voice. Turn it off to compare."),
            .init(name: "Move around", keys: ["Left", "Right"], text: "One frame at a time. Add Shift for a second. Or drag the numbers above the timeline, or the white line."),
            .init(name: "Zoom", keys: ["Cmd +", "Cmd -", "Cmd 0"], text: "Zoom in for small cuts, or out to see more. You can also pinch, or use the slider beside the timeline. Cmd 0 shows the whole take. Drag the handle above the timeline to change its height."),
        ]),
        .init(title: "Arrange", group: "Editing", note: "Split a take with S first. Then each part can go anywhere. Undo takes it back.", entries: [
            .init(name: "Move a part", text: "Drag it on the timeline. The yellow line shows where it lands. Or right-click it and choose Move to Start or Move to End."),
            .init(name: "Duplicate a part", keys: ["Cmd D"], text: "Click a part and press Cmd D, or right-click it. The copy goes right after it."),
            .init(name: "Shorten a part", text: "Drag its left or right edge. Drag it back out to get the rest again."),
            .init(name: "Show or hide cuts", keys: ["H"], text: "Hides the red cuts, so the timeline shows only what's in the video. Press H again to show them."),
        ]),
        .init(title: "Add to a take", group: "Editing", note: "Open a take, or press E while recording, and move to the spot you want.", entries: [
            .init(name: "Record over", keys: ["N"],
                  text: "Replaces the take from where you are, for as long as you record. It asks first. You stay in the editor, hear the last 2 seconds, and see the new part grow on the timeline. "
                      + "Press Cmd . when done, or Esc to cancel. The original is kept, so you can undo."),
            .init(name: "Insert", keys: ["A"], text: "Splits the take where you are and adds a new part there, right on the timeline. It asks first, and nothing is removed."),
            .init(name: "Delete a part", keys: ["Delete"], text: "Click a part and press Delete. It's gone from the video. For a part you recorded over, click it: the Items panel can go back to the original, or delete the original and keep the new one."),
            .init(name: "Clean up unused parts", text: "Moves recordings you deleted or undid to the Trash, to free up space. The button shows up once undo can't bring them back."),
            .init(name: "Continue recording", keys: ["E"], text: "Carries on from the end of this take, as one video, after a short countdown. Or click the + at the end of the timeline."),
        ]),
        .init(title: "Items", group: "Editing", note: "Everything you did to a take is listed at the right: cuts, blurs, stars and more. Click something on the timeline and it's selected here too.", entries: [
            .init(name: "Pick a type", text: "Click Cuts, Fillers, Blurs or another one at the top. You see one type at a time, with its own buttons and settings."),
            .init(name: "Pick one or many", keys: ["Cmd click", "Shift click"], text: "Click one to go there. Tick more boxes, or Select all, to change several at once. Then turn them off, put them back or delete them. Undo takes it back."),
            .init(name: "Turn one off", text: "The switch beside a cut plays that part again without losing the cut. Turn it on to cut it again."),
            .init(name: "Change several blurs", text: "Under Blurs, select the ones you want. How strong they are, the soft edge and squares change for all of them."),
            .init(name: "Clean up", text: "Under Suggested. Reads your transcript and suggests what to cut, like things you said twice and slips. Each one says why, and nothing is cut until you say so. Reading a long take on this Mac takes a minute or more."),
            .init(name: "Tell it what to cut", text: "Under Suggested. Write it in your own words before you click Clean up, like \u{201C}cut everything about my dog\u{201D} or \u{201C}keep only the part about sleep\u{201D}. Leave it empty for a normal clean up."),
            .init(name: "Pick who cleans up", text: "In Settings, for Clean up and Find fillers. Claude and ChatGPT are best. They get the transcript's text but not your video or sound. They use the plan you already pay for, through Claude Code or Codex on your Mac, and need no key. Ollama and Apple's AI are free and nothing leaves this Mac, but they miss more."),
            .init(name: "Find repeats", text: "Under Repeats. Finds sentences you said more than once, also when you stopped halfway and started over. It suggests cutting the earlier tries and keeping the last whole one. The gear sets how close together and how alike they have to be."),
            .init(name: "Check a suggestion", text: "Suggestions are dashed here and on the timeline, and nothing is cut yet. Play it, then click Cut it or Keep it. Cut all suggested does the whole list at once, and one Undo takes it back."),
            .init(name: "Find fillers", text: "Under Fillers. Finds ums, stammers, restarts and words like \"you know\", but only where they mean nothing. It also listens for ums the transcript left out. Play each one, then cut it or keep it."),
            .init(name: "How tight", text: "Light finds only what anyone would cut. Normal adds filler words. Tight adds small ones, like a So that opens a sentence. Click Find fillers again after you change it."),
            .init(name: "Keep breaths", text: "On, the pause after a filler stays, which sounds natural. Off, it's cut too."),
            .init(name: "Edited by Claude", text: "What Claude cut by itself, with its reasons. It shows up once there is some. Turn one off to play it again, or click Undo all of these."),
            .init(name: "Cut long pauses", text: "Under Pauses. Finds every silence as long as you pick, and cuts it."),
        ]),
        .init(title: "Transcript", group: "Editing", note: "Cut your video by deleting words. Open a take and click Transcript at the top right. It's made on this Mac, in English, and needs macOS 15 and an Apple chip.", entries: [
            .init(name: "Make transcript", text: "Turns what you said into text. The first time, it downloads Bark, a free speech model that keeps your ums and repeats. It's 420 MB. Parts you add or record over are included."),
            .init(name: "Make it again", text: "Listens to this take again and replaces the transcript. Your cuts stay. Use it for takes you made a transcript of before version 1.18."),
            .init(name: "Pick who listens", text: "In Settings, Transcripts use. Bark is best for cutting ums. Apple's is built into macOS 26, and leaves most of them out. With both, nothing you say leaves this Mac."),
            .init(name: "Go to a word", text: "Click it. The word being said is green."),
            .init(name: "Cut words", keys: ["Delete", "X"], text: "Drag over the words first. Cut words are crossed out."),
            .init(name: "Put words back", text: "Click a crossed-out word, or select several and press Delete."),
            .init(name: "Transcript text size", text: "The two letter buttons beside Search make the words smaller or larger. Your size is kept."),
            .init(name: "Search", text: "Type in the box and press Return for the next match. Esc goes back."),
        ]),
        .init(title: "Blur", group: "Editing", note: "Hide a face, a name or anything else in the picture. It's hidden in the videos you export. Your recording still shows it, so don't share that one.", entries: [
            .init(name: "Blur", keys: ["B"], text: "Press B and drag over what to hide. For an oval or your own shape, use the Blur menu at the top."),
            .init(name: "Draw it", text: "Draw around the thing, or click its corners and double-click to finish."),
            .init(name: "Move and resize", text: "Drag the blur on the picture. Drag its dots to change its shape. The picture changes as you drag."),
            .init(name: "When it shows", text: "It starts where you are and lasts 5 seconds. Drag the ends of its purple bar to change that."),
            .init(name: "How it looks", text: "Click the blur, or choose Blur Settings in the Blur menu. At the right you can set how strong it is, how soft its edge is, or squares instead."),
            .init(name: "It moves", text: "Turn it on, go to another moment, and drag the blur to where the thing is now. The blur glides between the two."),
            .init(name: "Duplicate a blur", text: "Right-click the blur, on the picture or on its purple bar, and choose Duplicate."),
            .init(name: "Unblur", keys: ["Delete"], text: "Removes the blur you clicked. Or right-click it and choose Delete."),
        ]),
        .init(title: "Script", group: "Editing", note: "Write it here and fix it as you go, even while recording.", entries: [
            .init(name: "New Script", keys: ["Cmd N"], text: "An empty script, ready to type or paste into. It saves itself when you click away."),
            .init(name: "Edit Script", keys: ["Cmd E"], text: "Double-click a line and type. You can do it while recording too. Click away or press Cmd Return to save, or Esc to go back to how it was. Follow Voice waits until you're done."),
            .init(name: "Name a script", text: "Click its name, above the script. Files you keep in other folders can't be renamed here."),
        ]),
        .init(title: "Agents", group: "Editing", note: "Let an AI program on your Mac, like Claude, help you edit. It can read your transcripts, cut, star and rename. It never touches your recordings.", entries: [
            .init(name: "Connect Claude", text: "In Settings, click Connect beside Claude Code or the Claude app. It adds Free the Cam to Claude's settings and changes nothing else. Then start a new Claude Code session, or quit the Claude app and open it again. Disconnect takes it out."),
            .init(name: "Ask Claude", text: "Make a transcript of your take first. Then ask Claude something like \u{201C}read my newest take in Free the Cam and cut the fillers\u{201D}. The transcript goes to Claude. Your video and sound don't."),
            .init(name: "Check what Claude suggests", text: "It shows up by itself in Items, under Suggested, with a reason. Nothing is cut until you click Cut it. If Free the Cam is closed, the suggestions wait until you open it."),
            .init(name: "Let agents edit directly", text: "In Settings. On, Claude can cut by itself when you ask. Everything it cuts is in Items, under Edited by Claude, and Undo takes it back. Off, it can only suggest."),
        ]),
        .init(title: "Takes and projects", group: "Saving", entries: [
            .init(name: "What a take is", text: "One recording, with its edits. The video file is never changed, so you can always go back."),
            .init(name: "What a project is", text: "A folder for takes that belong together. In Finder its name ends in .ftc. It has your recordings in media and your exports in exports."),
            .init(name: "Unsorted", text: "Where takes go when no project is picked. In Finder, it's the folder called Inbox.ftc."),
            .init(name: "The exports folder", text: "Finished videos and raw packages go here, inside each project. A new export never replaces an older one."),
            .init(name: "Projects", text: "Pick a project above the takes. New takes are saved in it. Each project is a folder."),
            .init(name: "Project menu", text: "Click the three dots beside the project's name, or right-click it. Show it in Finder, save or move all its takes, or move the project to the Trash."),
            .init(name: "Open a take", text: "Click it to play and edit it. Each one shows its length, size and folder."),
            .init(name: "Rename a take", text: "Click its name above the picture, or double-click it in the list. Return saves it."),
            .init(name: "Trash a take", keys: ["Delete"], text: "Click the trash can on it, or select takes and press Delete. You're asked first. The take, its parts, exports and edits go to the Mac's Trash, and the space is free once you empty it. You can put it back. Copies on another drive stay. So do copies in Footage, unless you pick Delete Everywhere."),
            .init(name: "Delete everywhere", text: "If Footage has copies of what you delete, you can pick Only from Free the Cam, or Delete Everywhere. Everywhere also moves Footage's copies to the Trash, on its drive or this Mac. You see what goes, and Put it back brings back both. Nothing on a camera's card is touched."),
            .init(name: "Select several takes", keys: ["Cmd A"], text: "Cmd-click takes to select them, or Shift-click to select everything in between. Cmd A selects all of them, and Esc none. Then delete them together."),
            .init(name: "Take menu", text: "Right-click a take, or click its three dots. Show it in Finder, save the video, send it to Footage, move it to another project or put it in the Trash. With several takes selected, it does it to all of them."),
            .init(name: "Move to a project", text: "Right-click a take and choose Move to Project. Its parts, edits and exports go with it. Click Move back to undo it."),
            .init(name: "Save to Media", text: "Saves the finished video, with your cuts, in a folder you pick. It starts in Movies, then remembers the last one you used."),
            .init(name: "Send to Footage", text: "If you have Footage, sends it a copy of the take. Takes it has are marked In Footage. Settings can send every take by itself."),
        ]),
        .init(title: "Import", group: "Saving", note: "Filmed something with another camera? Bring it in. It's copied, and the original stays where it is.", entries: [
            .init(name: "Import a video", text: "Plug in the camera's card, click Import above your takes, choose Import Video and pick the files. Or drag them into the window. Each one becomes a take you can edit like any other."),
            .init(name: "Import from Footage", text: "If you have Footage, click Import and choose Import from Footage. Pick clips and click Import. If a drive isn't plugged in, it says which one."),
            .init(name: "Camera records to its own card", text: "In the camera menu at the top, choose Camera records to its own card. Press record on your camera, then press R here. Film and mark mistakes as usual, then stop both. To see yourself here, click Picture and choose a reference picture."),
            .init(name: "Reference picture", text: "What the Mac's camera sees while your real camera films. It lets you see yourself, edit before the camera's file is attached, and have something if the camera fails. It's saved small, at 720p or less. Choose Off in the Picture panel to save only sound."),
            .init(name: "Attach the camera file", text: "Takes filmed that way say Waiting for camera file. Put the card in your Mac, or import the clip. When Free the Cam offers to attach it, click Attach, check that the two pictures match, and click Use This Picture."),
            .init(name: "Flip the picture", text: "Is your picture the wrong way around? Right-click the take and choose Flip Picture. In the editor, it's in the Picture menu. Screen shares aren't flipped, and Undo takes it back. A raw package keeps the picture as it was recorded."),
            .init(name: "Replace the picture", text: "Recorded here while another camera filmed you too? Right-click the take, choose Replace Picture with Camera File and pick its video. It's lined up by sound, part by part if you paused. Your cuts stay, and Undo brings the old picture back."),
        ]),
        .init(title: "Export", group: "Saving", entries: [
            .init(name: "Export", text: "Final video saves your edit. Raw package saves everything you recorded, for an editor. Both go in the project's exports folder. For older takes, they're next to the recording."),
            .init(name: "Copy handoff prompt", text: "Copies a message you can paste to an AI agent. It says where the take, the raw files, your cuts and the transcript are. If there's no up to date raw package, it makes one first."),
            .init(name: "Most of it left out", text: "If more than half of what you recorded wouldn't be in an export, you're asked first and shown what's missing."),
            .init(name: "Raw package", text: "One folder with every video and mic recording, the transcript, and your cuts in files that Final Cut Pro, DaVinci Resolve and Premiere Pro open. Blurs aren't in it."),
        ]),
        .init(title: "Settings", group: "Saving", note: "Click the gear at the top, or press Cmd comma.", entries: [
            .init(name: "Where takes go", text: "The folder your recordings are saved in. Takes you already have stay where they are."),
            .init(name: "After each take", text: "Copy every take to a second drive, run your own command, or do nothing."),
            .init(name: "Video codec", text: "How the video is saved. HEVC is right for nearly everyone. ProRes files are about ten times larger, 2 GB a minute or more."),
            .init(name: "Undo steps", text: "How many changes you can take back in each take. They're kept after you quit."),
            .init(name: "Scripts", text: "The folder new scripts go in, and whether recording pauses while you edit one."),
        ]),
    ]

    /// In order.
    static let groups = sections.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }

    /// The tooltip for a control, by entry name.
    static func tip(_ name: String) -> String {
        let found = sections.flatMap(\.entries).first { $0.name == name }
        assert(found != nil, "No help for \(name)")
        let settings = ["Scrap", "Cut in", "Cut out", "Back line"].contains(name) ? " Right-click for settings." : ""
        return (found?.text ?? "") + settings
    }

    /// The title of the section an entry is in.
    static func section(of entry: String) -> String? { sections.first { $0.entries.contains { $0.name == entry } }?.title }

    static let voiceTip = "Listens to the mic on this Mac, finds your place in the script and scrolls to it. "
        + "It never records or cuts anything. When it's on, it listens all the time: before a take, recording, paused or muted."

    static var markdown: String {
        groups.map { group in
            (["### \(group)"] + sections.filter { $0.group == group }.map { section in
                var lines = section.title == group ? [] : ["#### \(section.title)", ""]
                if let note = section.note { lines += [note, ""] }
                lines += section.entries.map { entry in
                    let keys = entry.keys.isEmpty ? "" : " (" + entry.keys.map { "`\($0)`" }.joined(separator: ", ") + ")"
                    return "- **\(entry.name)**\(keys): \(entry.text)"
                }
                return lines.joined(separator: "\n")
            })
            .joined(separator: "\n\n")
        }
        .joined(separator: "\n\n")
    }
}
