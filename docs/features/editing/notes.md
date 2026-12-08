# Notes

Write on the picture for whoever edits the video later.

## Rules

- Double-click the picture, click Note at the bottom, or press `W`. Playback waits while you type. Enter keeps the note and playback goes on if it was playing. Esc or no words drops a new note.
- It shows on the picture for its time, and lasts until the take ends unless it is ended. Drag it to move it, drag a corner to resize it.
- X on the note, or Delete, ends it at the playhead and keeps it. Right after it starts, X removes it instead, since it was a mistake. Right-click it to delete it or pick a tag.
- X and dragging work while playing. Only typing pauses.
- Two or more notes on show give a Clear screen button, which ends them all in one step.
- Notes have their own row under the timeline. Drag its edges to change when it shows.
- One click on the picture plays or pauses right away, also when it turns out to be the first of two.
- It is never in the exported picture.
- A raw package of a take with notes also has `notes.json` and `shot-list.md`, and the notes are markers in `edit.fcpxml`. A take with none gets no such files.
- Every video export of a take with notes also writes `<name>.notes.json` and `<name>.shot-list.md` beside the video, never over a file that is there. If they can't be written the video still stands, and the problem says so.
- Copy Handoff Prompt for an Agent mentions the notes when there are any.
- Times in those files are in the edited video. A note cut away whole is left out.
- Agents read notes with `get_notes`. `add_note` needs Let agents edit directly, like every other edit, and the person can undo it. See [Agents](agents.md).

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-08 | Nowhere to leave a written instruction on the picture. | Notes, with a tag and their own row. |

## Code

`NoteView.swift`, the notes part of `EditorModel`, and the Notes row in `EditTimeline`.
