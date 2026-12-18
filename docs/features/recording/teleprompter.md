# Reading a script and Follow Voice

Read while you record. To write or change the words, see [Script](../editing/script.md).

## Rules

- The script is beside the picture, in a box over it, or off: `T` goes through them.
- The box can be dragged anywhere on the picture, and resized both ways by its corners and edges. The text wraps to the box and keeps its size.
- The box is always all inside the picture and big enough to grab, at any window size. It stays where it was put, also after a restart. Double-clicking its top bar puts it back.
- The box is never in the recording.
- Its text can be 12 to 96 points, with the buttons above it or `+` and `-`.
- Moving through the script never marks a cut. Only Back line does.
- Follow Voice never starts, stops or changes a recording. It listens on the Mac only. It listens while paused too, but not while the paused take plays back, so playback never moves the script.
- Restart and Cancel recording take the script back to the top.
- It only moves forward. The arrow keys always win.

## How to

In Jobs, choose Follow Voice to review and rate a session.

1. Write or open a script (`Cmd+N`, `Cmd+O`), or see [Script](../editing/script.md).
2. Press `T` to show it beside the picture, in a box over it, or off.
3. Drag the box anywhere. Drag a corner or an edge to resize it.
4. Press `V` for Follow Voice, and read aloud. The script scrolls as you go.
5. Use `+` and `-` for the text size, and `Up` and `Down` to move a line.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | A switch called Voice did not say what it did. | It is called Follow Voice, and sits above the script. |
| 2026-12-12 | Playing back a paused take, Follow Voice heard the line you meant to redo and moved the script past it. | Follow Voice stops listening only while the paused take plays back, and starts fresh when it stops. Paused and not playing, it still listens, so you can read ahead. |
| 2026-12-07 | The text was very big. Only keys changed its size, and not below 20 points. | Buttons above the script, down to 12 points. |
| 2026-12-07 | After Restart or Cancel, the script was not at the top: it stayed, or went back to where the take began. | It always goes to the top. |
| 2026-12-08 | Over the picture, the script was stuck across the top third. | It's a box to drag and resize, kept as parts of the picture so that it fits any window. |
| 2026-12-17 | Recognition requests restart during a reading. | Keep one job per session. |

## Code

`PrompterModel`, `PrompterView`, `ScriptBox`, `VoiceFollower` and `LineMatcher` in `Sources/App/Prompter`.
