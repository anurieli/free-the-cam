# The window

Everything fits, at any size.

## Rules

- Nothing is cut off, and no control is hidden, at any size down to 800 by 600. The window can't be made smaller.
- When there is less room, in this order: text, buttons and panels shrink, then rows of controls go onto more lines. The picture gives up its room first.
- Only lists and long texts scroll.
- Every control has a tooltip, and `?` explains what the mouse is on.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | In a window of 1180 points, the side panels were cut off, and the take's name disappeared. | `Fit` and `Flow`, and a test of the whole window at six sizes. |
| 2026-12-07 | An old version was open, and nothing showed that. | The title bar shows the version. |

## Code

`Fit.swift`. Views read `fit` from the environment: 1 in a big window, 0.6 in the smallest. `testShots` checks the sizes.
