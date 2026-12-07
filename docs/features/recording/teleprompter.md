# Reading a script and Follow Voice

Read while you record. To write or change the words, see [Script](../editing/script.md).

## Rules

- The script is beside the picture, over it, or off: `T` goes through them.
- Its text can be 12 to 96 points, with the buttons above it or `+` and `-`.
- Moving through the script never marks a cut. Only Back line does.
- Follow Voice never starts, stops or changes a recording. It listens on the Mac only.
- Restart and Cancel recording take the script back to the top.
- It only moves forward. The arrow keys always win.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | A switch called Voice did not say what it did. | It is called Follow Voice, and sits above the script. |
| 2026-12-07 | The text was very big. Only keys changed its size, and not below 20 points. | Buttons above the script, down to 12 points. |
| 2026-12-07 | After Restart or Cancel, the script was not at the top: it stayed, or went back to where the take began. | It always goes to the top. |

## Code

`PrompterModel`, `PrompterView`, `VoiceFollower` and `LineMatcher` in `Sources/App/Prompter`.
