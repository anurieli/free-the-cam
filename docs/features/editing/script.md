# Script

Write a script, or fix it as you go. To read one, see [Reading a script](../recording/teleprompter.md).

## Rules

- It is edited right where it is read. There is no pop-up.
- Double-click a line and type, also while recording. The recording goes on unless Settings says to pause.
- Clicking away saves. `Esc` goes back to how it was.
- Follow Voice waits until you are done.

## How to

1. Press `Cmd+N` for a new script, or `Cmd+O` to open a text or Markdown file.
2. Press `Cmd+E`, or double-click a line, to change it. Click away or press `Cmd+Return` to save.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | A script opened in a pop-up window, and not while recording. | It is edited in the panel. |

## Code

`ScriptEditing.swift` and `ScriptFile.swift`.
