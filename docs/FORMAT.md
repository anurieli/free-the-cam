# File format

Everything is plain files: JSON, QuickTime video and WAV sound. Other programs are welcome to read them.

## A project

```
Course.ftc/
  project.json            the project's id and name
  media/                  recordings, never changed
    REC_20261206_171430.mov          camera
    REC_20261206_171430.WAV          mic, 48 kHz, 24-bit
    REC_20261206_171430.screen.mov   screen, if there was one
    REC_20261206_171430.2.screen.mov a screen of another size, in the same take
  takes/
    REC_20261206_171430.json         the take's document
  exports/                finished videos, numbered, never replaced
  cache/                  safe to delete
```

Takes with no project are in `Inbox.ftc`, which the app shows as Unsorted. A project is an ordinary folder that you can copy or back up.

## project.json

`schema` is `freethecam.project/1`. Also `id`, `name` and `created_at`.

## The take document

`schema` is `freethecam.take/1`. All times are seconds from the start of the recording, with pauses left out.

| Key | What it is |
|---|---|
| `id` | The name of the take |
| `media` | Each file: `role` (camera, mic or screen), `file`, `bytes`, `fingerprint` |
| `recording` | What happened while recording, as it was. `schema` is `recorder.take/1` |
| `edit` | What was changed later. `schema` is `recorder.edit/1` |
| `scene` | Frame shape and layout changes. `schema` is `recorder.scene/1` |

Any of them can be missing.

**fingerprint** is the SHA-256, in hex, of three things in a row: the file's size in bytes as text, its first megabyte (1,048,576 bytes) and its last. A file smaller than a megabyte counts twice.

**recording**: `started_at`, `duration_s`, `video`, `audio`, `camera`, `script`, `segments`, `mutes`, `line_times`, and `marks`. A mark is `{"type": "cut", "start", "end", "reason"}` or `{"type": "keeper", "at"}`.

**edit**: `title`, `timeline` and `more`.
- `timeline.cuts`: each has `id`, `start`, `end`, `why` and `on`. If `fill` is there, `fill.parts` of the recording named `fill.file` plays in place of the cut. When `start` equals `end`, the fill is added there. Fills added at the same point play in the order they are listed. When `fill.file` is `.`, it is part of this same take, moved or copied, and its times are this take's. `fill.whole` is the stretch it was made from.
- `timeline.quiet` is where the voice is silenced. `splits` and `stars` are points.
- `voiceOn`, `pictureOn`, `volume`, `clean` and `frame` apply to the whole take.
- A cut with a `hint` was suggested. While its `on` is false, it is only a suggestion. A hint has a `reason`, and for something said several times `keep` (the stretch that stays) and `group` (shared by its tries). Since 1.13, `by` is the program outside the app that suggested it. Since 1.15, `done` is true if that program made the cut itself. New in 1.11. Older versions show it as a cut that is off.
- A cut with `gone` was deleted: it isn't shown any more. With `settled`, what the fill replaced was deleted.
- `timeline.blurs`: each has `id`, `start`, `end`, `shape` (`box`, `round`, `oval` or `drawn`), `points` (a drawn shape's corners, as fractions of its box), `strength` and `feather` (0 to 1), `pixels` (squares instead of blur), `moves`, and `keys`. A key has a time, `at`, and a `box`: `x`, `y`, `width` and `height` as fractions of the frame from the top left. Between keys the box moves in a straight line.
- `timeline.notes`: words written on the picture for whoever edits it later. Each has `id`, `text`, `start` and `end` (seconds in the recording, like blurs: no `end` means until the take ends), `x`, `y`, `width` and `height` (fractions of the frame from the top left), and a `tag` that can be missing: `photo`, `logo`, `headline`, `text` or `broll`. They are never in an export's picture. New in 1.26. Older versions leave them out when they save.
- `timeline.flipped`: true when the camera's picture is flipped left to right. Screen shares aren't. New in 1.14.
- `timeline.pictures`: another camera's picture in place of the recorded one. For each recording's file name, a list of `file` (a video in `media/`), `offset` (seconds: the same moment in that video is the recording's time plus this) `sound` (its sound plays too), and since 1.8 `length` (seconds) and `from` (the file's name before it was copied). Since 1.10, `start` and `end` limit it to a part of the recording, in seconds. Versions 1.7 to 1.9 ignore them and show the wrong moment. The last one that covers a moment is used. Versions before 1.7 ignore this.
- `timeline.angles`: a second camera's files, in the same form as `pictures`, for each recording's file name. They play only where `angleRanges` says, and never bring their own sound: the voice stays the take's own mic. New in 1.27. Older versions ignore it and show camera 1.
- A camera 2 recorded live is `<take>_cam2.mov` beside the take, with a take document of its own and `partOf` set to the take. It has no sound file. `offset` is worked out from the first frames of both cameras on the same clock. New in 1.28.
- `timeline.angleRanges`: for each recording's file name, a list of `start` and `end`, in that recording's own seconds, where camera 2 plays. Everywhere else camera 1 plays: the recording, or the file in `pictures`. A part that was moved or copied follows the recording it was made from. Camera 2's files count as used, for deleting and finding unused parts. New in 1.27.
- `timeline.scenes`: layouts changed after recording. For each video's file name, a list of `changes` like those in **scene**, used in place of them.
- `history`: `past` and `future`, the steps that can be undone and redone. Each has a `name` and the `state` (`timeline` and `more`) on the other side of it.
- `waiting`: recordings, as `file` and `length`, whose real picture is on a camera's own card. They need it until `timeline.pictures` covers them. New in 1.8.
- `partOf`: the name of the take this was recorded into.
- `more`: recordings that carry on after this one, as `file` and `length`.
- With no `timeline`, the cuts and stars are the marks in `recording`.

**scene**: `frame` is `native`, `wide` or `tall`. Each of `changes` has `at` and a `scene`: a `mode` (`camera`, `overlay` or `background`) and a `box`, the center and width of what floats, as fractions of the frame from the top left. If `crop` is there (`[[x, y], [width, height]]`), only that part of the screen's video is shown, as fractions from its top left. `source` says which screen file it is: 0, or missing, is `.screen.mov`, 1 is `.2.screen.mov`, and so on. With `fill` true, a screen behind the camera covers the frame and its edges are cut off.

## Journals

A `.journal` file beside a take's document or `.edit.json` is a save that did not finish. If it is whole, and the file itself is broken or older, it is used instead. The next save removes it.

## A move that did not finish

`.moving.json`, beside the projects, lists the files of a move that was cut off. The next start puts them back and removes it.

## A raw package

A folder named `<take>_raw_v1`, then `_v2` and so on: `Video/`, `Screen/`, `Audio/`, `edit.fcpxml`, `edit-premiere.xml`, `edit.edl`, `transcript.txt`, `README.txt`, and `cuts.json`. When the take has notes there are two more files, and with none they are not written: `notes.json` and `shot-list.md`. Its `schema` is `freethecam.cuts/1`. Each of `parts` is one stretch of the edited video: the files, `start` and `end` in them, `at` in the edited video, and where the voice is `heard`. With another camera's picture, `videoShift` and `audioShift` are seconds to add to `start`, `end` and `heard` to get times in the video and sound files.

`notes.json` has `schema` (`freethecam.notes/1`), `take` and `notes`. Each note is `text`, `tag` (can be missing), `start` and `end` in seconds in the edited video, and `x`, `y`, `w` and `h` as fractions of the frame from the top left. A note cut away whole is left out. In `edit.fcpxml` each note is a marker, named with its tag and text, in the clip where it starts. `shot-list.md` has a row for each note: time, tag and text. Every exported video of a take with notes has the same two beside it, named `<video name>.notes.json` and `<video name>.shot-list.md`. An existing file is never replaced.

## Versions

The number at the end of `schema` goes up only when older versions could misread the file. New keys that can be missing don't need a new number. A program that finds a number it doesn't know should not write the file.

## Older takes

Before projects, each take was files side by side in an ordinary folder: `.mov`, `.WAV`, `.take.json` (recording), `.edit.json`, `.scene.json` and `.screen.mov`. The folder was the project, or the date. Free the Cam still reads and edits them there.
