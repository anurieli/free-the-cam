# Export

Get the video out.

## Rules

- What you see in the editor is what is exported.
- An export never replaces an earlier one.
- A raw package has everything that was recorded, with the cuts, for an editor.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | An editor needs the whole recording, not the cut one. | Raw package. |

## Code

`ExportJob`, `EditMedia.build`, and the `Interop` target.
