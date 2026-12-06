# Recorder

You sit down, you turn on the camera, you mess up the second sentence. So you want to pause, scrap it and say it again. That's it. That's the whole job.

Somehow that became a monthly subscription. Paid recording platforms charge you every month to press a red button, and expensive editing studios charge you again to fix what you said. For start, pause, resume, scrap a mess-up and undo it.

The basics of getting a good video out should be free and available to everybody. Simple software should be free. So here it is.

Download it. Change it. Make it yours. It's still being built (you'll find rough edges) and it will keep getting better.

## What it does

| Key | Does |
|---|---|
| `R` | Record at your camera's own size |
| `Space` | Pause and resume, all in one video |
| `Cmd+.` | Stop and save |
| `M` | Mute the mic |
| `X` | Scrap: mark the sentence you just flubbed |
| `I`, `O` | Mark a longer bad part, start and end |
| `K` | Star a good moment |
| `B` | Go back a line in your script and mark the bad try |
| `Cmd+Z` | Undo the last mark |
| `Option+Left`, `Option+Right` | Move the mark you just made (add `Shift` for its end) |
| `Cmd+N`, `Cmd+E`, `Cmd+O` | Write, edit or open a script |
| `T` | Teleprompter at the side, on top, or off |
| `Up`, `Down` | Move the script a line |
| `+`, `-` | Teleprompter text size |
| `V` | Follow Voice: the script scrolls as you read, on your Mac only |

Marks are notes for your edit. They never delete or change your video.

Click the question mark at the top left for what every button does. The full list is in [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## What you need

- A Mac with Apple Silicon, on macOS 14 or newer
- Xcode, to build it
- Any webcam or USB camera, and a mic

## Install

```bash
git clone https://github.com/anurieli/recording-studio.git
cd recording-studio
scripts/bundle.sh
open ~/Applications/Recorder.app
```

Say yes when macOS asks for the camera and mic. It may ask again after you rebuild.

## Where your videos go

`~/Recordings/Recorder/<date>/`. Each take is a video, a separate WAV of your mic, and a small file with your marks.

If you have a command named `footage` installed, Recorder also runs `footage ingest` on each take to file it in a library. You don't need it. Without it, takes stay in that folder.

## Help build it

Found a bug? Open an issue. Fixed it? Send a pull request. `swift test` runs the tests.

[MIT license](LICENSE).
