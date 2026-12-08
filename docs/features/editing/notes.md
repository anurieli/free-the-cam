# Notes

Words written on the picture, for whoever edits the video later.

## Rules

- A note is never in an export's picture. Only the raw package and the agents' tools carry it.
- A raw package of a take with notes also has `notes.json` and `shot-list.md`, and the notes are markers in `edit.fcpxml`. A take with none gets no such files.
- Every video export of a take with notes also writes `<name>.notes.json` and `<name>.shot-list.md` beside the video, never over a file that is there. If they can't be written the video still stands, and the problem says so.
- Copy Handoff Prompt for an Agent mentions the notes when there are any.
- Times in those files are in the edited video. A note cut away whole is left out.
- Agents read notes with `get_notes`. `add_note` needs Let agents edit directly, like every other edit, and the person can undo it. See [Agents](agents.md).
