# Editing basics

Play a take, cut it, undo.

## Rules

- The recording is never changed. Every edit is saved by itself and can be undone, after quitting too.
- Undo says what it undid.
- Cuts stay where they are on the timeline, in red, unless they are hidden. Deleted parts are gone from it.
- An edge that can be dragged lights up, and shows the time while dragged.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | Undo forgot everything on quitting, and did not cover recordings. | A history saved with each take, 10 steps or as many as you set. |
| 2026-12-07 | It was not clear what could be dragged. | Edges light up. |

## Code

`EditorModel` and `EditTimeline`. The edits themselves are in the `Editing` target.
