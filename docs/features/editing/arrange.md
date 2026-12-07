# Arrange

Change the order of a take, copy a part of it, or make a part shorter.

## Rules

- Drag a part on the timeline to move it. It goes between two other parts, or to the start or end. A yellow line shows where.
- Clicking only selects. Dragging the ruler, or the playhead, moves the playhead.
- A copy goes right after the original, with a visible gap between them.
- Drag a part's left or right edge to make it shorter or longer. On the recording itself that makes a cut, so it can be dragged back. Copies and moved parts are trimmed on their own.
- Cuts can be hidden (`H`). They take no room then, on the timeline only. The video is the same.
- The timeline keeps its scale while an edge is dragged.
- Blurs, silences, shared screens and words go with the part they are in.
- The recording itself is never changed, and everything can be undone.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Parts could not be put in another order. | Drag and drop, with a right-click menu. |
| 2026-12-07 | Dragging anywhere on the timeline moved the playhead, which is what moving a part needs. | Parts are dragged. The ruler and the playhead itself still move the playhead. |
| 2026-12-07 | Red cuts were always in the way. | Show cuts, or `H`. |
| 2026-12-07 | A part could only be made shorter where it met a cut. | Every edge can be dragged. |
| 2026-12-07 | Zooming was two small buttons. | A slider, `Cmd +`, `Cmd -` and `Cmd 0`. The handle above the timeline changes its height. |

## Code

`Sections.swift` in the `Editing` target. A moved part is a deleted stretch, and an added part that plays that stretch of the same take. Its `fill.file` is `.`, see [FORMAT.md](../../FORMAT.md). `EditTimeline` handles the mouse.
