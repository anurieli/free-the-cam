# What Recorder can do

The one list of what the app does today. Updated with every change. Last updated 2026-12-06.

**Status words:** *Tested* means checked by automated tests or a generated test recording. *Built* means the code is in but nobody has confirmed it in real use. The first real take (70 seconds from a phone camera, with pauses and marks) was recorded on this date.

## Record

| What | How | Status |
|---|---|---|
| Record the camera at its own size, never scaled | `R` | Tested with generated 4K video, and used for a real take |
| Stop and save | `Cmd+.` | Used for a real take |
| Pause and resume in one file, with the gap removed | `Space` | Tested |
| Mute the mic, which writes silence so sound stays in sync | `M` | Tested |
| Save the mic as its own 48 kHz, 24-bit WAV | Automatic | Tested |
| Keep a playable file if the app crashes | Automatic | Tested with a forced quit |
| Pick the camera, mic and picture size | Menus at the top | Built |
| Pick the landscape picture when the same size comes both ways up | Format set to Auto | Tested |
| Skip Bluetooth mics unless nothing else is there | Automatic | Built |
| Save as HEVC or ProRes 422 HQ | Settings | HEVC tested, ProRes used for a real take |
| Stop and save if the camera or mic is unplugged | Automatic | Built |
| Finish the take before quitting | Automatic | Built |
| Warn under 10 GB free, stop under 2 GB | Automatic | Built |

## See what is happening

All built: a How to card, tooltips, live preview, picture size and real frame rate, dropped frames, file size, free space, mic level with a clip warning, a red banner while muted, a timeline of pauses, mutes, cuts and stars, and a list of this session's takes.

## Teleprompter

| What | How | Status |
|---|---|---|
| Write or edit a script in the app, keeping your place | `Cmd+N`, `Cmd+E` | Saving tested, window built |
| Reopen a recent script | Script menu | Built |
| Choose where new scripts are saved | Settings | Built |
| Open a `.md` or `.txt` script, with formatting removed | `Cmd+O` | Tested |
| Show it at the side, over the top of the picture, or not at all | `T` | Built |
| Move one line | `Up`, `Down` | Built |
| Jump to a line | Click it | Built |
| Change the text size | `+`, `-` | Built |
| Follow Voice, processed on this Mac | `V`, or the switch above the script | Matching tested, real speech not |

## Mark cuts while recording

Marks are notes saved with the take. They never change the video.

| What | How | Status |
|---|---|---|
| Cut the last sentence | `X` | Tested |
| Cut from here to there | `I`, then `O` | Tested |
| Go back a line and cut the bad try | `B`, or click an earlier line | Tested |
| Star a good moment | `K` | Tested |
| Undo the last mark | `Cmd+Z` | Tested |
| Move a mark | `Option` and an arrow, or drag it on the timeline | Logic tested, controls built |
| Set how far a button reaches | Right-click Scrap, Cut in, Cut out or Back line | Logic tested, controls built |

## How to use it

The same words as the How to card in the app.

### Recording

- **Record** (`R`): Starts a new take.
- **Pause, Resume** (`Space`): Nothing is recorded while paused. Resume continues the same video with no gap.
- **Stop** (`Cmd .`): Ends the take and saves it.
- **Mute** (`M`): The video keeps recording, with silence. It stays muted until you press M again.

### Marking mistakes

These buttons leave notes for the edit. They never cut or delete any video. They work during a take, paused or not.

- **Scrap** (`X`): Press it right after you flub a sentence to mark that sentence to cut. It goes back to your last pause in talking, or 10 seconds if it finds none.
- **Cut in** (`I`): Marks where a bad part starts. Press Cut out where it ends.
- **Cut out** (`O`): Marks where the bad part ends. Press Cut in first.
- **Back line** (`B`): Redo a line of your script. The script goes back one line, and your last try at that line is marked to cut. To go back further, click an earlier line.
- **Star** (`K`): Marks a moment you liked.
- **Undo** (`Cmd Z`): Removes the last mark.
- **Adjust a mark** (`Option Left`, `Option Right`): A new mark has a white outline for 6 seconds. These keys move its start, and adding Shift moves its end. You can also drag marks on the timeline during a take.
- **Change what a button does**: Right-click Scrap, Cut in, Cut out or Back line to set how far it goes.

### Script

- **New Script** (`Cmd N`): Type or paste a script.
- **Edit Script** (`Cmd E`): Change the script on screen. Stop the take first.
- **Open Script** (`Cmd O`): Opens a text or Markdown file. Recent ones are in the Script menu.
- **Script: side, top, off** (`T`): Shows the script beside the picture, over the top of it, or not at all.
- **Move a line** (`Up`, `Down`): Moves without marking a cut. You can also click a line.
- **Text size** (`+`, `-`): Makes the script bigger or smaller.

### Follow Voice

Follow Voice moves the script for you as you read it aloud. It never starts, stops or changes the recording. You need a script open. It listens on this Mac only, in English.

- **Turn it on or off** (`V`): The switch is above the script. It starts off. It only moves forward, and the arrow keys always work too.
- **Before recording**: It follows you, so you can rehearse.
- **While recording**: It follows you and notes when you said each line, so Back line knows what to mark.
- **While paused**: It keeps listening. Reading the script aloud still moves it, so turn Follow Voice off if you don't want that.
- **While muted**: Same as paused: your sound isn't recorded, but Follow Voice still hears you.

## Where a take goes

1. **The Mac, while recording:** `~/Recordings/Recorder/<date>/`. Three files share one name:
   - `REC_<date>_<time>.mov`: picture and sound
   - `REC_<date>_<time>.WAV`: mic only
   - `REC_<date>_<time>.take.json`: script, pauses, mutes, cuts and stars
2. **Footage inbox, after Stop:** Footage is optional. Without it, the take stays in step 1 and the list says "Saved on this Mac". With it, Recorder runs `footage ingest`. Footage copies the movie and WAV to `~/.footage/inbox/` and checks that the movie copy matches the original.
3. **Transcript and description:** Footage transcribes the take on the Mac. It then sends the transcript and a few frames to Claude for a title, summary and tags.
4. **The library drive:** Footage files the take on the library drive, by date and camera, and checks the copy before removing its own inbox copy. If the drive is unplugged, the take waits in the inbox until it is plugged in.
5. **Footage library page:** the take can be searched there like any other clip.

Good to know:

- Recorder and Footage ingest never delete the originals in `~/Recordings/Recorder/`. They stay until you remove them, so they use Mac space.
- There is no cloud backup. Video is not in GitHub.
- If the hand-off fails, the take stays in step 1 and the Takes list shows why. Logs: `~/Library/Logs/Recorder/`.
- The cut marks are stored with the clip in Footage, but the library page does not show them yet.
- A real take has been through the import and was transcribed and described.

## Known limits

- The Osmo Pocket 3 offered only 1080p and 720p over USB on 2026-12-06. Recorder will use 4K if the camera offers it.
- Not built: editing, playback, audio cleanup, more than one camera, screen recording, streaming, cloud upload.
