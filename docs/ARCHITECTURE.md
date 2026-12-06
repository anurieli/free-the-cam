# Architecture

How Free the Cam is built, and why. The file format is in [FORMAT.md](FORMAT.md).

## The parts

| Folder | Job | Knows about the interface? |
|---|---|---|
| `Capture/` | Camera, mic and writing files on one timeline | No |
| `Screen/` | Screen capture, layouts, drawing camera and screen into one picture | Only `SceneModel` |
| `Take/` | Marks made while recording, and what happens after a take | No |
| `Store/` | Projects and take documents on disk | No |
| `Editor/Edit.swift` | The edit itself, as plain values, and every rule about cuts | No |
| `Editor/EditMedia.swift` | Turns an edit into something that plays or exports | No |
| `Editor/Blur.swift` | What a blur is, and drawing it | No |
| `Interop/` | Files for other editing programs | No |
| `Transcript/` | Speech to words, and cutting by word | Only `TranscriptView` |
| `Editor/`, `Library/`, `Prompter/`, `UI/` | Windows, and the models behind them | Yes |

`testNoInterfaceInTheCore` fails if a part marked No starts using the interface.

## Decisions

### 1. Recordings are never changed
Every edit is data about a recording. Nothing rewrites, scales or deletes one. Undoing is always possible, and a bug in the editor cannot cost anyone footage. The price is disk space: every retake is kept.

### 2. One document per take
A take in a project has one JSON file with what was recorded, the edit and the layouts. `TakeStore.update` is the only way to change it: one writer at a time, read, change, replace the file in one step. A crash leaves the old file or the new one, never half of one. While recording it is saved every 5 seconds, and the video is written in fragments that survive a crash, so there is no separate journal.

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

### 6. One build target, with checked borders
The parts are folders in one Swift target, and a test checks the border between core and interface.

*Instead of:* a Swift package target for each part. That means marking nearly everything `public`, for an app nobody links against. Split a part out when something else needs to use it.
