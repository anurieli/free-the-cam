# Blur

Hide something in the picture.

## Rules

- The picture changes while the mouse moves.
- Its settings show only when a blur is selected, in the [Items panel](items.md) under Blurs.
- Right-click duplicates or deletes it.
- It is in the export only. The recording still shows everything, and the app says so.

## How to

1. Press `B` and drag over what to hide. For an oval or your own shape, use the Masking button at the bottom.
2. Drag it, or its dots, to change it. Drag the ends of its purple bar to change when it shows.
3. Click it, or choose Blur Settings under Masking, to set how strong it is.
4. To follow something that moves, turn on It moves, go to another moment, and drag it to where the thing is now.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Dragging a blur showed nothing until it was let go. | It follows the mouse. |
| 2026-12-07 | Its settings were on top of the list of cuts. | They are under Blurs, and can change several at once. |
| 2026-12-08 | The Blur menu was in the top bar, away from the other tools. | It is the Masking button, in the row at the bottom. |

## Code

`BlurView.swift`, `LiveBlur.swift`, and `BlurDrawing` in `Render`.
