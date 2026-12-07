# Agents

An AI program on this Mac can read transcripts and edit. The person can take all of it back.

## Rules

- `free-the-cam-mcp` is inside the app. It speaks MCP over standard input and output, opens no port, and ends with the program that started it.
- Its tools are `list_projects`, `list_takes`, `get_transcript`, `suggest_cuts`, `apply_cuts`, `restore`, `add_stars` and `rename_take`. It never gives out or changes video or sound.
- It never changes a take. It leaves a note in `~/Library/Application Support/Free the Cam/Agents`, and the app takes it in within a few seconds, whether the take is open or not. While recording, or when the app is closed, notes wait. After a week, a note for a take that can't be found is thrown away.
- Suggestions are dashed and off, like those of Clean up, and say who they are from. One Undo takes back one note.
- `apply_cuts`, `restore`, `add_stars` and `rename_take` work only with Let agents edit directly on in Settings. It is on at first, but nothing can use it until the person clicks Connect. What was cut that way is in Items, under Edited by Claude, with reasons and one button to put all of it back. The app checks again when it takes the note in, and turns the cuts into suggestions if it was turned off meanwhile.
- Connect adds one entry to a program's settings, only when it's clicked. For the Claude app, the file is copied first and everything else in it stays. If it can't be read, it isn't touched. Claude Code changes its own file.
- A program can point at transcript lines or words instead of times. Lines keep their numbers when something is cut.
- What was recorded into a take in place of something else isn't in the transcript it gets.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Cleaning up with Claude needed an API key, or copying text back and forth. | The program above. |
| 2026-12-07 | Two programs saving the same take could lose an edit, because the editor saves what it has in memory. | Only the app saves takes. The other program leaves notes. |
| 2026-12-07 | Setting it up meant pasting a command or editing a file. | Connect and Disconnect. |
| 2026-12-07 | Every cut had to be accepted by hand, also when the person had asked for it. | Agents edit directly unless that is turned off. |

## Code

`AgentServer` in `Agents` has the tools, `AgentLibrary` reads the takes, and `AgentNote` is a note. `AppModel.takeNotes` takes them in. `AgentClient.swift` connects, and `AgentSettings.swift` is the part in Settings.
