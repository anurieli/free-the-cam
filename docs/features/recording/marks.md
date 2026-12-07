# Marking mistakes

Note a mistake while recording, and fix it later.

## Rules

- A mark never changes the video. It becomes a cut that can be turned off.
- Marks made while recording show up in the [Items panel](../editing/items.md) when the take is opened.
- Right-clicking a mark button sets how far it reaches.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | A mark in the wrong place was stuck there. | New marks can be moved with keys or the mouse. |

## Code

`TakeSession` collects marks. `MarkSettings` is what right-click changes.
