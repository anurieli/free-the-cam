# Export

Get the video out.

## Rules

- What you see in the editor is what is exported.
- An export never replaces an earlier one.
- A raw package has everything that was recorded, with the cuts, for an editor.
- If more than half of the recording would be left out, it asks first and lists the longest stretches and why.
- Save to Media exports the final MP4 of one take, or several in turn, into a folder the person picks. It remembers the folder.
- Copy Finished Video for Claude is for when the person is done editing. It exports the finished video the ordinary way into a folder `<take>_for-claude_vN`, with `notes.md` and `notes.json` (if there are notes) and `transcript.txt` and `transcript.json` (if there is a transcript), all in the finished video's time, and copies a short message that says where they are. For each note it also makes `stills/note-01.png` and so on: the finished video at the note's start with the note's box outlined, read from the finished file once it is written, one at a time and off the main thread. A still that fails is skipped, and none are sent anywhere. It has no cut lists, no raw files and no brackets.
- It reuses the newest such folder if the take hasn't changed since, and the notes still say the same (not counting which stills were made), and otherwise makes a new version. Notes shorter than the shortest note in Notes Settings last that long in the notes of every export, never past the end of the video. It shows progress and can be cancelled like any export. A cancelled or failed one copies nothing and leaves no folder.
- Copy Raw Files for Claude is the older handoff, for an agent that edits from the original files. It uses the newest raw package, or makes one if the take was changed since. The two are labeled so they can't be confused: finished video, or raw files.
- Every export's name ends with the title the person gave the take, and versions keep counting across titles. Older names are still found, and never renamed.

## How to

1. Click Export.
2. For a video to post, choose Video for posting. For just the voice, choose Voice only.
3. For an editor, choose Raw Package.
4. For Claude to add graphics, b-roll and captions, choose Copy Finished Video for Claude, and paste what it copies.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | An editor needs the whole recording, not the cut one. | Raw package. |
| 2026-12-07 | A raw package left out nearly a whole talk. A 5 second Record over had replaced 68 seconds, and nothing said so. | Record over replaces only what is recorded, and the export asks before leaving out most of a take. |
| 2026-12-07 | Telling an agent where the files are took several copied paths. | Copy Handoff Prompt for an Agent. |
| 2026-12-08 | The handoff gave Claude the raw recording, cut lists and a transcript with cut words in brackets, but the person was done editing and wanted graphics, b-roll and captions on the finished video. | Copy Finished Video for Claude hands over the finished video, its notes and its words in the finished video's time. The raw handoff is now Copy Raw Files for Claude. |
| 2026-12-08 | Exports were hard to tell apart by file name. | Their names end with the take's title, and versions keep counting across titles. || 2026-12-08 | An agent adding a graphic or a photo had the words of a note but not where it sits on the picture. | The finished folder has a still of each note's box on the video, and its notes say placement and link. See [Notes](../editing/notes.md). |

## Code

`ExportJob`, `TakeActions`, `FinishedPackage`, `ExportName`, `Timeline.leftOut`, `EditMedia.build`, and the `Interop` target.
