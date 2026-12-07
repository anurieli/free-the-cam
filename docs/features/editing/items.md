# Items

The panel at the right. Everything done to a take, one type at a time.

## Rules

- The types are at the top with how many there are: Cuts, Words, Fillers, Pauses, Repeats, Blurs, Stars, Added parts.
- One type shows at a time. Each has its own buttons and settings, and nobody else's.
- One or many can be selected: click, `Cmd` click, `Shift` click, the boxes, or Select all. Changes go to all of them, as one undo.
- Selecting something on the timeline or the picture selects it here, and the other way around.
- The box at the left selects. The switch at the right turns it on or off.
- It remembers the type you looked at last.
- Repeats are suggested from the transcript, imported videos included. A try counts if enough of its words are the same and it comes soon enough: 70% and 60 seconds, which the gear changes. A try that was broken off counts if it starts the same.
- The last whole try stays. Earlier ones, and one broken off after it, are suggested to be cut. Keep this one instead swaps them.
- A suggestion is dashed here and on the timeline, and changes nothing until it's accepted. Finding, accepting and dismissing can all be undone. Looking again replaces suggestions that weren't accepted.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | The panel was called Cuts, but also listed blurs and stars, all at once and with settings mixed in. | It is called Items, with a filter by type. Cut long pauses moved to Pauses, filler words to Fillers, and blur settings to Blurs. |
| 2026-12-07 | Things could only be changed one by one. | Select many. |
| 2026-12-07 | Retakes had to be found by ear. | Find repeats suggests them. A suggestion is a cut that is off, so nothing else had to learn about it. |

## Code

`Items.swift` has the types and the panel. What is selected is in `EditorModel`, under Items.
