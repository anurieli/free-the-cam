# Export

Get the video out.

## Rules

- What you see in the editor is what is exported.
- An export never replaces an earlier one.
- A raw package has everything that was recorded, with the cuts, for an editor.
- If more than half of the recording would be left out, it asks first and lists the longest stretches and why.
- Save to Media exports the final MP4 of one take, or several in turn, into a folder the person picks. It remembers the folder.
- The handoff prompt tells an agent where everything is. It uses the newest raw package, or makes one if the take was changed since.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | An editor needs the whole recording, not the cut one. | Raw package. |
| 2026-12-07 | A raw package left out nearly a whole talk. A 5 second Record over had replaced 68 seconds, and nothing said so. | Record over replaces only what is recorded, and the export asks before leaving out most of a take. |
| 2026-12-07 | Telling an agent where the files are took several copied paths. | Copy Handoff Prompt for an Agent. |

## Code

`ExportJob`, `TakeActions`, `Timeline.leftOut`, `EditMedia.build`, and the `Interop` target.
