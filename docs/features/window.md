# The window

Everything fits, at any size.

## Rules

- Nothing is cut off, and no control is hidden, at any size down to 800 by 600. The window can't be made smaller.
- When there is less room, in this order: text, buttons and panels shrink, then rows of controls go onto more lines. The picture gives up its room first.
- Only lists and long texts scroll. So do the AI and Notes tabs of Settings.
- Anything that changes many times a second (levels, clocks, the playhead) must not make the window measure itself again: put it in `apart()` or `SteadyText`. Hidden views get no updates.
- Every control has a tooltip, and `?` explains what the mouse is on.
- A newer app in `~/Library/Application Support/Free the Cam/Update` is an update. It must have the same bundle id, a higher version and a whole signature. A Restart now button switches to it, and so does quitting. The old one stays in `Update/Old`. Nothing is downloaded, and nobody is asked: someone has to put it there.
- Everything about AI is in one tab of Settings. Every place that uses AI has a button to it. It shows whether Claude Code, Codex and Ollama are ready, by asking each program and keeping only yes or no.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-08 | An update waited for the app to be closed, with nothing to show for it, and then gave up. Opening the app again brought back the old version. | The app switches by itself, and shows a button. |
| 2026-12-07 | Help had grown to seventeen lists, and AI was spread over several of them. The AI settings were in between the others. | The How to card has five steps, then Recording, Editing, AI and Saving. Settings has an AI tab. |
| 2026-12-07 | In a window of 1180 points, the side panels were cut off, and the take's name disappeared. | `Fit` and `Flow`, and a test of the whole window at six sizes. |
| 2026-12-07 | An old version was open, and nothing showed that. | The title bar shows the version. |
| 2026-12-07 | The window lagged while a take played: the sound level of the hidden recorder made the whole window measure itself 20 times a second. | The level only updates where it shows, and changing parts are set apart. Drawing the window went from 34% of a processor core to 11% while playing, and from 32% to 0% standing still. `SpeedTests` measures it. |

## Code

`Fit.swift`. Views read `fit` from the environment: 1 in a big window, 0.6 in the smallest. `testShots` checks the sizes. `apart()` and `SteadyText` are in `MetersView.swift`. `Updater.swift` switches versions. `AISettings.swift` has the AI tab and `AISettingsButton`.
