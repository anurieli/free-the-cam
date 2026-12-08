# Blur

Hide something in the picture.

## Rules

- The picture changes while the mouse moves.
- Its settings show only when a blur is selected, in the [Items panel](items.md) under Blurs.
- Right-click duplicates or deletes it.
- It is in the export only. The recording still shows everything, and the app says so.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Dragging a blur showed nothing until it was let go. | It follows the mouse. |
| 2026-12-07 | Its settings were on top of the list of cuts. | They are under Blurs, and can change several at once. |
| 2026-12-08 | The Blur menu was in the top bar, away from the other tools. | It is the Masking button, in the row at the bottom. |

## Code

`BlurView.swift`, `LiveBlur.swift`, and `BlurDrawing` in `Render`.
