# Architecture

How Free the Cam is built, and why. The file format is in [FORMAT.md](FORMAT.md).

## The parts

Each one is a Swift package target, in a folder of `Sources/`. `Package.swift` says what each may use, and the compiler holds it to that.

| Part | Job | Uses |
|---|---|---|
| `Document` | What is saved: projects, takes, the edit and its undo history | Nothing |
| `Editing` | Every way to change an edit: cuts, words, blurs | `Document` |
| `Capture` | Camera, mic and screen, written as files on one timeline, and the marks made meanwhile | `Document` |
| `Transcription` | Speech to words | `Document` |
| `Render` | Turns an edit into something that plays or exports | `Document` |
| `Interop` | Files for other editing programs, and what happens after a take | `Document`, `Editing`, `Render` |
| `App` | Windows, the models behind them, and the prompter | All of them |

Only `App` may use SwiftUI or AppKit. `testNoInterfaceInTheCore` checks.

## Decisions

### 1. Recordings are never changed
Every edit is data about a recording. Nothing rewrites, scales or deletes one. Undoing is always possible, and a bug in the editor cannot cost anyone footage. The price is disk space: every retake is kept.

### 2. One document per take
A take in a project has one JSON file with what was recorded, the edit and the layouts. `TakeStore.update` is the only way to change it: one writer at a time, read, change, replace the file in one step. A crash leaves the old file or the new one, never half of one. Each save is first forced onto the disk in a journal beside it, in case the power goes: `SafeFile` reads that when the file itself is broken or older. While recording it is saved every 5 seconds, and the video is written in fragments that survive a crash.

A file that cannot be read, or was saved by a newer version, is never replaced.

*Instead of:* several small files per take, which is what came before. They could disagree.

### 3. Older takes stay where they are
Takes recorded before projects existed are read from their ordinary folders. They are not moved or converted. Edits to them are saved in the same `.edit.json` beside them as before.

*Instead of:* converting them when the app opens. Moving someone's only copy of their footage is not worth a tidier folder.

### 4. Edits are values, and undo keeps old ones
`Timeline` is a plain value. `EditorModel.change` is the only way to edit it: it adds a named step with the old value to the take's history, saves, and rebuilds the player. The history is saved with the take.

*Instead of:* a command object for each kind of edit, with code to undo it. Timelines are tiny, so keeping whole copies is simpler, and undo cannot be wrong.

### 5. One way to build the video
`EditMedia.build` makes what plays in the editor and what is exported. `SceneCompositor` draws both. What you see is what you get.

### 6. A target for each part
Names other parts may use are marked `package`. Everything else stays inside.

*Instead of:* folders in one target, which is what came before. A test had to guard the borders, and it could only guess.
