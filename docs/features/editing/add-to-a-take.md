# Add to a take

Three ways to record more. It must be obvious whether something gets replaced.

## Rules

- **Continue recording** (`E`, or the + at the far right) always adds to the end. It never asks.
- **Insert** (`A`) splits the take where you are and adds a part there. It never replaces anything.
- **Record over** (`N`) replaces. The original is kept, and undo brings it back.
- Near the very end, Insert and Record over ask whether you meant to add to the end.
- All three switch fully to the recorder, with the same buttons and keys as a new take.
- A banner says what is happening: "Inserting at 00:40, nothing removed".
- While recording, the take is shown split, with the new part growing inside it.
- Afterwards the editor opens at the start of the new part, with it selected.
- Every part is a block with its own picture and sound. New ones are tagged until you quit.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | Parts were recorded inside the editor, which missed some of the recorder's controls. | The full recorder is used. |
| 2026-12-07 | Adding to the middle asked: add to the end, or record over? | The question is gone. Each button does one thing. |
| 2026-12-07 | Retake did not say whether it replaces anything. | It is called Record over. |
| 2026-12-07 | A new part was a thin blue line. | Full blocks, tagged New. |
| 2026-12-07 | You could not see where the recording was going. | The strip with the growing red block. |

## Code

`AppModel.over` says where the recording goes. `EditorModel.record` saves it. `OverBadge` and `OverStrip` show it.
