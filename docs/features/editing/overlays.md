# Overlays

The last stage of editing. Once the cuts, color and sound are done, Claude adds overlays on top of the finished cut: captions, logos, graphics, b-roll and sound effects, as the notes ask. "Edit" means everything in the app, so this stage has its own name.

## Rules

- Overlays only ever add on top. The cuts, color and timing are the person's and stay as they are.
- The notes are the instructions. A note on the picture says what goes where (a logo, a photo, a headline); the notes for the whole video say the style.
- The Overlays tab is at the right of the editor, with Items, Transcript, Color and Sound. It shows once the take has a note, or when opened from Overlays... in the Note button's right-click menu or from Make Overlays with Claude under Export. Keeping it hidden before that keeps the tabs short.
- The tab has: one line on what overlays are; the Make Overlays button; the take's jobs, each a click from its page; the notes in time order, each a click away from its place; Whole Video... for the notes for the whole video; what Claude made, each to play with Copy Caption beside it; and How Claude makes them..., which opens Settings, AI, Overlays.
- With [Let Claude work in the background](../jobs.md) on, Make Overlays starts a job on this take. It gets the notes with when each shows in the recording, the notes for the whole video, and the instructions and lessons below, and lays each piece on the take as a [layer](layers.md). It makes no video. Cuts and timing stay. Who added a layer links to its job.
- A click always says what it did. When the job starts, a line at the top of the room says so, with Open in Jobs. While the take is opening or its voice is being cleaned, it says what it waits for.
- With it off, the button is Make Overlays with Claude, and it asks: Turn On and Make, which turns it on and starts the job, or Copy for Claude Instead. Nothing more is remembered: the switch is the memory.
- Without Claude Code on the Mac it doesn't ask. It says so, and copies.
- Copying does what Copy Finished Video for Claude did: it saves the finished video in a new `<take>_for-claude_vN` folder in the exports folder, with the notes, what is said and a picture at each note, and copies a message to paste into Claude. It reuses the last folder when the take hasn't changed.
- The message points Claude at two files in the Training folder, `overlays/instructions.md` (how the person wants overlays made, theirs to edit) and `overlays/lessons.md` (every note on an earlier result, newest first), and tells it to read both first.
- It tells Claude to save the result in a new folder `<take>_overlays_vN` in the same exports folder, counting up and never replacing one, with the video and `caption.md`. That shows as Overlays vN in the take's Exports and in the tab, with its caption ready to copy.
- It tells Claude to add every note the person gives on a result to the top of the lessons file as a dated line, so the same note is never needed twice.
- The app makes the two files when they are missing and never writes over them. Clear in Training data moves them to the Trash with the rest; the instructions come back as the starting text.
- Settings, AI, Overlays has the Claude connection (Connect and Disconnect, and the two switches for agents) and How Claude makes them, with Open for each file.

- Overlays is how a job starts. What a job leaves can also be [layers](layers.md), which the person changes by hand in the editor. A finished video Claude made still shows under Exports and in this tab, as before.

## How to

1. Edit the take: cuts, color, sound.
2. Press `W` on the picture wherever something should go and write what: a logo, a photo, a headline. Tag it if you like. Right-click Note for notes about the whole video, such as the caption style.
3. Open the Overlays tab at the right and click Make Overlays. Claude works in the background, and each overlay lands on the take. Click one to change it.
4. If it asks, background work is off. Turn On and Make does it here, and Open in Jobs at the top shows it working. Copy for Claude Instead gets a message to paste into Claude.
5. When Claude is done with a message, the result is in the Overlays tab and in the take's Exports. Click it to play it, and Copy Caption to post.
6. Tell Claude what to change. It adds each note to your lessons, so the next video starts from them.
7. To change how Claude makes overlays for every video, open Settings, AI, Overlays, then Open beside Your instructions.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-13 | "Edit with Claude" sounded like all of editing, which also means cutting, cleaning up, masking, color and sound. Starting it was hidden in the Export menu, apart from the notes it acts on, and nothing kept the person's notes on a result for the next video. | Named Overlays. Its own tab with the notes, the button and the results. Settings, AI, Overlays has the person's instructions and the lessons Claude adds, both in the Training folder. |
| 2026-12-15 | What Claude made was one finished video, so a small change meant another round. | The tab is the way to start a job. Claude can lay what it makes over the take as [layers](layers.md), each changed or deleted on its own. Finished videos still show in Exports. |
| 2026-12-15 | Making overlays meant leaving the app, pasting a message and waiting there. | When jobs are on, the button starts one. The old way stays for when they're off. |
| 2026-12-16 | With jobs off, the button made a video, copied a message and said "Copied" for a second. The person looked in Jobs and found nothing. | It asks, with Turn On and Make first. What it did stays at the top, and a job is one click away. |

## Code

`OverlaysPanel.swift` (the tab), `OverlayJob.swift` (what a click does, the job and what it's asked; tests in `BrollEditorTests`), `OverlaySettings.swift` and the Overlays page in `AIPages.swift`, `Handoff.finishedPrompt` and `overlaysLines` in `TakeActions.swift`, the overlays files in `TrainingFolder.swift`. Tests: `OverlaysTests`.
