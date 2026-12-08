# Notes

Write on the picture for whoever edits the video later.

## Rules

- Double-click the picture, click Note at the bottom, or press `W`. Playback waits while you type. Enter keeps the note and playback goes on if it was playing. Esc or no words drops a new note. Option or Shift Enter starts a new line.
- While you type, the words wrap at the box's width, in the same font, width and padding as the finished note, and the box grows taller so every word and the caret show. It stays inside the picture. The finished note keeps that height. The text size follows the picture, not the box, so the words never move when you press Enter. Typing is one undo step.
- It shows on the picture for its time, and lasts until the take ends unless it is ended. Drag it to move it, drag a corner to resize it.
- X on the note, or Delete, ends it at the playhead and keeps it. Right after it starts, X removes it instead, since it was a mistake. Right-click it, on the picture or on its bar, for one menu: End Here, Edit Text, Duplicate, the tags and Delete Note.
- End Here stops the note at the playhead and keeps it, in one undo step. It shows only while the playhead is inside the note and not at its very start, so no note of no length is made.
- Duplicate makes a copy from the playhead, a little to the side and inside the picture, with the same words, tag, size and length. A note with no end has none. If the playhead is at the end of the take the copy starts early enough to show. The copy is selected, and it is one undo step.
- Tags: Photo, Screenshot, Logo, Graphic, Headline, Text, B-roll, Sound and Zoom, or None. Each has its own color, and a plain sentence as a tooltip (also in the menu item, since a menu may not show one). While a note is selected or being typed, a row of chips under it sets the tag with a real hover tooltip. A tag is set the moment the mouse goes down, so typing goes on. None is a plain note: it still comes with the export, and whoever edits decides.
- X and dragging work while playing. Only typing pauses.
- Two or more notes on show give a Clear screen button, which ends them all in one step.
- Notes have their own row under the timeline. Drag its edges to change when it shows. A bar shows its words on one line, inside the bar, cut with an ellipsis, in white on the tag's color. A bar too narrow has no words, and when zoomed in the words stay at the left edge of what is shown. Hovering a bar shows a white card with all the words and the tag, after a moment. It never takes a click, and goes away on leaving, dragging, scrolling or playing.
- One click on the picture plays or pauses right away, also when it turns out to be the first of two.
- It is never in the exported picture.
- A raw package of a take with notes also has `notes.json` and `shot-list.md`, and the notes are markers in `edit.fcpxml`. A take with none gets no such files.
- Every video export of a take with notes also writes `<name>.notes.json` and `<name>.shot-list.md` beside the video, never over a file that is there. If they can't be written the video still stands, and the problem says so.
- Copy Raw Files for Claude mentions the notes when there are any. Copy Finished Video for Claude has them as `notes.md` and `notes.json`, with times in the finished video.
- Times in those files are in the edited video. A note cut away whole is left out.
- Agents read notes with `get_notes`. `add_note` needs Let agents edit directly, like every other edit, and the person can undo it. See [Agents](agents.md).

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-08 | Nowhere to leave a written instruction on the picture. | Notes, with a tag and their own row. |
| 2026-12-08 | A note being typed ran out of its box on one line, so the start or end was hidden. | It wraps like the finished note and the box grows. Option or Shift Enter makes a new line. |
| 2026-12-08 | A bar's words spilled over the next bars in black on dark. | Words are clipped inside the bar on one line, white on the tag's color, and a white card shows the full text on hover. |
| 2026-12-08 | The tags had no explanation, and Screenshot, Graphic, Sound and Zoom were missing. | Four new tags, a tooltip on each, and chips on the selected note. Tags the app doesn't know decode as no tag. The four new ones are saved under `newTag`, since version 1.28 fails on an unknown `tag`. |
| 2026-12-08 | No quick way to end a note where you are, or to repeat one. | End Here and Duplicate in one menu on the picture and on the bar. |

## Code

`NoteView.swift`, the notes part of `EditorModel`, and the Notes row in `EditTimeline`.
