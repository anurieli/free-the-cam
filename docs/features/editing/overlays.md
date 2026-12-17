# Overlays

The last stage of editing. Once the cuts, color and sound are done, Claude adds overlays on top of the finished cut: captions, logos, graphics, b-roll and sound effects, as the notes ask. "Edit" means everything in the app, so this stage has its own name.

## Rules

- Overlays only ever add on top. The cuts, color and timing are the person's and stay as they are.
- The notes are the instructions. A note on the picture says what goes where (a logo, a photo, a headline); the notes for the whole video say the style.
- The Overlays tab is at the right of the editor, with Items, Transcript, Color and Sound. It shows once the take has a note, or when opened from Overlays... in the Note button's right-click menu or from Make Overlays under Export. Keeping it hidden before that keeps the tabs short.
- The tab has: one line on what overlays are; the Make Overlays button; the take's jobs, each a click from its page; the notes in time order, each a click away from its place; Whole Video... for the notes for the whole video; what Claude made, each to play with Copy Caption beside it; and How Claude makes them..., which opens Settings, AI, Overlays.
- Make Overlays has one way. It shows What Claude will get, and Start starts a job on this take ([Let Claude work in the background](../jobs.md)). Claude makes only what the notes ask for, and lays each piece on the take as a [layer](layers.md). It makes no video. Cuts and timing stay. Who added a layer links to its job.
- A click always says what it did. When the job starts, a line at the top of the room says so, with Open in Jobs. While the take is opening or its voice is being cleaned, it says what it waits for.
- What Claude will get lists every note with its time, tag, words, link, placement and place, then the notes for the whole video, with Your Instructions and Lessons to open. A note with nothing on it, or in a part that is cut, is marked and not sent. A note with only a tag or a link is marked and sent. With nothing to make, Start is off.
- A note that is done goes away as its overlay lands, in the same Undo. Notes are drawn over the picture, so one that stayed would cover its overlay. Claude says which note each layer is for, by its id. A note no layer names stays, and the app never guesses by time or place.
- Take back all brings back the notes those layers were made for. Deleting one layer doesn't: that is the person's choice, and Undo is there.
- The tab stays while the take has overlays a job made, also with no notes left.
- The page and the message to Claude are made from the same thing (`OverlayBrief`), so what is shown is what is sent. Exact Message shows it word for word.
- The instructions and lessons say how things look and sound, never what else to add.
- With background work off, the page says Start turns it on for all jobs, and that what Claude reads goes to Anthropic.
- Without Claude Code on the Mac it says so, and nothing starts.
- Copy Finished Video for Claude, under Export, is the way outside the app: it saves the finished video in a new `<take>_for-claude_vN` folder in the exports folder, with the notes, what is said and a picture at each note, and copies a message to paste into Claude. It reuses the last folder when the take hasn't changed.
- That message points Claude at two files in the Training folder, `overlays/instructions.md` (how the person wants overlays made, theirs to edit) and `overlays/lessons.md` (every note on an earlier result, newest first), and tells it to read both first.
- It tells Claude to save the result in a new folder `<take>_overlays_vN` in the same exports folder, counting up and never replacing one, with the video and `caption.md`. That shows as Overlays vN in the take's Exports and in the tab, with its caption ready to copy.
- It tells Claude to add every note the person gives on a result to the top of the lessons file as a dated line, so the same note is never needed twice.
- The app makes the two files when they are missing and never writes over them. Clear in Training data moves them to the Trash with the rest; the instructions come back as the starting text.
- Settings, AI, Overlays has the Claude connection (Connect and Disconnect, and the two switches for agents) and How Claude makes them, with Open for each file.

- Overlays is how a job starts. What a job leaves can also be [layers](layers.md), which the person changes by hand in the editor. A finished video Claude made still shows under Exports and in this tab, as before.

## How to

1. Edit the take: cuts, color, sound.
2. Press `W` on the picture wherever something should go and write what: a logo, a photo, a headline. Tag it if you like. Right-click Note for notes about the whole video, such as the caption style.
3. Open the Overlays tab at the right and click Make Overlays. Check the notes it shows, then click Start. Claude works in the background, and each overlay lands on the take in place of its note. Click one to change it. A note that stays wasn't done: the job says why.
4. A note marked in the list isn't sent. Click Cancel, write on it or delete it, and click Make Overlays again. Open in Jobs at the top shows Claude working.
5. To work with Claude yourself instead, choose Copy Finished Video for Claude under Export and paste the message. That result is in the Overlays tab and in the take's Exports. Click it to play it, and Copy Caption to post.
6. Tell Claude what to change. It adds each note to your lessons, so the next video starts from them.
7. To change how Claude makes overlays for every video, open Settings, AI, Overlays, then Open beside Your instructions.

Caption rules Claude follows (they are in `LayerReader.about`, which it reads with `set_layers`): Editorial unless you picked a style; stacked for short punchy lines; sentence case, accents only on numbers and the one key word; 2 to 3 words a line, never 1 or 2 alone on a page; one thought per caption, held until the next, no gaps; text just under the chin on the chest, fixed for the phrase, clear of gestures; no on-screen text that repeats a caption; captions keep running over B-roll; real logos and screenshots, never rebuilt fakes.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-13 | "Edit with Claude" sounded like all of editing, which also means cutting, cleaning up, masking, color and sound. Starting it was hidden in the Export menu, apart from the notes it acts on, and nothing kept the person's notes on a result for the next video. | Named Overlays. Its own tab with the notes, the button and the results. Settings, AI, Overlays has the person's instructions and the lessons Claude adds, both in the Training folder. |
| 2026-12-15 | What Claude made was one finished video, so a small change meant another round. | The tab is the way to start a job. Claude can lay what it makes over the take as [layers](layers.md), each changed or deleted on its own. Finished videos still show in Exports. |
| 2026-12-15 | Making overlays meant leaving the app, pasting a message and waiting there. | When jobs are on, the button starts one. The old way stays for when they're off. |
| 2026-12-16 | With jobs off, the button made a video, copied a message and said "Copied" for a second. The person looked in Jobs and found nothing. | It asks, with Turn On and Make first. What it did stays at the top, and a job is one click away. |
| 2026-12-16 | The choice between making it here and getting the whole video was one more thing to decide, and nothing showed whether Claude had read the notes, tags and links. | One way: only the edits the notes ask for. The page before it starts shows every note as Claude gets it, and marks those it can't use. The whole video is its own line under Export. |
| 2026-12-16 | The first real job made every overlay, and none could be seen. Each lay exactly where and when its note was, under the note's dark box. | Each layer says which note it was made for, and that note goes away as the layer lands. |
| 2026-12-17 | Claude's captions covered faces, jumped around, repeated words on screen and left 1 or 2 words alone. | Ariel's edit rules for captions are now in what Claude reads with `set_layers`: Editorial by default, stacked for punchy lines, text under the chin and fixed per phrase, no duplicates. |

## Code

`OverlaysPanel.swift` (the tab), `OverlayJob.swift` (what a click does, the job and what it's asked; tests in `BrollEditorTests`), `OverlaySettings.swift` and the Overlays page in `AIPages.swift`, `Handoff.finishedPrompt` and `overlaysLines` in `TakeActions.swift`, the overlays files in `TrainingFolder.swift`. Tests: `OverlaysTests`.
