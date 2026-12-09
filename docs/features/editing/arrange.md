# Arrange

Change the order of a take, copy a part of it, or make a part shorter.

## Rules

- A plain drag anywhere on the timeline moves the playhead, over parts, gaps, the ruler and the empty rows. It follows the mouse and stops at both ends.
- Hold Cmd or Shift and drag a part to move it. The key counts when the drag starts. Letting go of it mid-drag does not turn the drag into a playhead drag. The part goes between two other parts, or to the start or end. A yellow line shows where.
- Hovering a part says so. The open hand shows while Cmd or Shift is held over it. The bars of notes and blurs work the same way. Only their ends are dragged without a key.
- Clicking only selects, and still moves the playhead to the click.
- A copy goes right after the original, with a visible gap between them.
- Drag a part's left or right edge to make it shorter or longer. On the recording itself that makes a cut, so it can be dragged back. Copies and moved parts are trimmed on their own.
- Cuts can be hidden (`H`). They take no room then, on the timeline only. The video is the same.
- The timeline keeps its scale while an edge is dragged.
- Blurs, silences, shared screens and words go with the part they are in.
- The recording itself is never changed, and everything can be undone.

## How to

1. Hold `Cmd` or `Shift` and drag a part to move it. The yellow line shows where it lands.
2. Click a part and press `Cmd+D` to duplicate it. The copy goes right after it.
3. Drag a part's left or right edge to make it shorter or longer.
4. Press `H` to hide the red cuts so the timeline shows only what is in the video.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Parts could not be put in another order. | Drag and drop, with a right-click menu. |
| 2026-12-07 | Dragging anywhere on the timeline moved the playhead, which is what moving a part needs. | Parts are dragged. The ruler and the playhead itself still move the playhead. |
| 2026-12-08 | A plain drag on a part moved it, so the playhead could not be dragged across the picture and voice rows. | A plain drag moves the playhead everywhere. Parts move with Cmd or Shift held. Replaces the 2026-12-07 row where parts were dragged without a key. |
| 2026-12-07 | Red cuts were always in the way. | Show cuts, or `H`. |
| 2026-12-07 | A part could only be made shorter where it met a cut. | Every edge can be dragged. |
| 2026-12-07 | Zooming was two small buttons. | A slider, `Cmd +`, `Cmd -` and `Cmd 0`. The handle above the timeline changes its height. |

## Code

`Sections.swift` in the `Editing` target. A moved part is a deleted stretch, and an added part that plays that stretch of the same take. Its `fill.file` is `.`, see [FORMAT.md](../../FORMAT.md). `EditTimeline` handles the mouse.
