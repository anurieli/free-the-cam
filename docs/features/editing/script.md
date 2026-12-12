# Script

Write a script, or fix it as you go. To read one, see [Reading a script](../recording/teleprompter.md).

## Rules

- It is edited right where it is read. There is no pop-up.
- Double-click a line and type, also while recording. The recording goes on unless Settings says to pause.
- Clicking away saves. `Esc` goes back to how it was.
- Follow Voice waits until you are done.
- Generate Script never opens or runs during a take. It says "Stop the take first". Starting a take stops any script being written, and nothing is left behind.
- One script is written at a time. Asking for another says "Still writing a script".
- A generated script is always a new file. The open script is never replaced.
- Only what you typed, the text of pages you linked, a reel's words and your content library's text are sent to Claude. No take, transcript or file path. Claude has no tools and no web access: the app fetches the links.
- It uses your Claude plan through Claude Code, or your key when Settings, AI says key.
- The content library folder is read each time and never copied. The app writes two things there: `_Playbook/script-feedback.md` (your ratings) and, when you save a style, a file in `_Playbook/script-styles/`. With no folder set, ratings go in the app's own folder and the built-in types (Educational, Story, News take) are used.
- If the feedback file is there but cannot be read, a rating is not saved and the file is left alone.
- Picking Add to Style rewrites that saved style, with this reel's style folded in.
- Getting a reel from a link needs `yt-dlp` on this Mac. Without it, drop the video file in.
- Lengths: 30, 60 and 90 seconds are short form. 2, 3, 5, 8 and 10 minutes are long form, in headed parts that each stand alone.

## How to

1. Press `Cmd+N` for a new script, or `Cmd+O` to open a text or Markdown file.
2. Press `Cmd+E`, or double-click a line, to change it. Click away or press `Cmd+Return` to save.

To have one written for you:

1. Press `Cmd+Shift+N`, or choose Generate Script in the script menu or the File menu.
2. In About, say what it is about, or paste a link on its own line.
3. Pick a Type, a Style and a Length. For a style from a reel, pick Style, From a link or video, and paste the link or drop the video in. Save This Style keeps it.
4. Click Generate. The script opens in the panel, ready to read. Cancel stops it.
5. Click Good or Bad above it and say why. The next script takes it into account.
6. To point it at your content library, choose the folder in Settings, AI, Scripts.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | A script opened in a pop-up window, and not while recording. | It is edited in the panel. |
| 2026-12-11 | A script was written in another program and pasted in. | Generate Script writes it here from your content library, learns from Good and Bad, and can copy a reel's style. |

## Code

`ScriptEditing.swift` and `ScriptFile.swift`. Generating: `GenerateScriptSheet.swift`, `ScriptRatingBar.swift`, `ScriptMaker.swift` and `ReelWords.swift` in `Prompter`, and `ScriptWriter.swift` and `ScriptFeedback.swift` in `Assist`.
