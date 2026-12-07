# Takes and projects

Find, name, sort and trash what you recorded.

## Rules

- A take is renamed by clicking its name above the picture. In the list, double-click it or right-click.
- The name is always visible.
- The video file keeps its own name, so nothing that points to it breaks.
- Trash means the macOS Trash. Put it back works.
- Parts recorded into a take are not takes of their own.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | Parts showed up as separate takes. | They belong to the take they were recorded into. |
| 2026-12-07 | The name in the editor could not be changed, and disappeared in a small window. | Click to rename. It has a line of its own when there is little room. |

## Code

`TakeLibrary` and `TakesList`. A title is saved in the take's edit: see [FORMAT.md](../../FORMAT.md).
