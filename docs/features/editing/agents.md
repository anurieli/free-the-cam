# Agents

An AI program on this Mac can read transcripts and suggest cuts. The person decides.

## Rules

- `free-the-cam-mcp` is inside the app. It speaks MCP over standard input and output, opens no port, and ends with the program that started it.
- Its tools are `list_projects`, `list_takes`, `get_transcript`, `suggest_cuts` and `apply_cuts`. It never gives out or changes video or sound.
- It never changes a take. It leaves a note in `~/Library/Application Support/Free the Cam/Agents`, and the app takes it in within a few seconds, whether the take is open or not. While recording, or when the app is closed, notes wait. After a week, a note for a take that can't be found is thrown away.
- Suggestions are dashed and off, like those of Clean up, and say who they are from. One Undo takes back one note.
- `apply_cuts` works only with Let agents apply cuts directly on in Settings. It is off at first. The app checks again when it takes the note in, and turns the cuts into suggestions if it was turned off meanwhile.
- A program can point at transcript lines instead of times. Lines keep their numbers when something is cut.
- What was recorded into a take in place of something else isn't in the transcript it gets.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Cleaning up with Claude needed an API key, or copying text back and forth. | The program above. |
| 2026-12-07 | Two programs saving the same take could lose an edit, because the editor saves what it has in memory. | Only the app saves takes. The other program leaves notes. |

## Code

`AgentServer` in `Agents` has the tools, `AgentLibrary` reads the takes, and `AgentNote` is a note. `AppModel.takeNotes` takes them in. `AgentSettings.swift` is the part in Settings.
