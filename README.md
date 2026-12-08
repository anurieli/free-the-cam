<img src="Resources/Icon/AppIcon-1024.png" width="128" alt="">

# Free the Cam

**Recording and editing should be simple.**

Why on earth do we have to spend so much money to record ourselves?

Free the Cam is a free recording studio for anyone. Plug in your camera of choice and your microphone of choice. Record and edit, all inside your own computer. That's it.

You have an iPhone and a mic. You want to record yourself. It makes no sense that you need to pay a recording platform every month to do that. The basics of getting a good video out should be free and available to everybody. It's very simple software, and simple software should be free.

So here it is. Download it, change it up, do whatever you want with it. I'm going to keep working on it.

![Editing a take](docs/images/editor.png)

## What it does

**Record**

- Records your camera at its own size, with your mic in a separate file. Pause and continue, all in one video.
- Flub a sentence? Press `X`, say it again, and the bad one is marked to cut. Or go back and fix it right there.
- Share your screen, over you or behind you, and switch while you record.
- Read from a teleprompter that can follow your voice.
- Filming on a real camera? Bring in its file, and it's lined up with your take by sound.

![On macOS 26, your words show up as you talk. The red part is cut.](docs/images/recording-bar.png)

**Edit**

- Cut, move, silence and blur. Record over a part, or add one you forgot.
- Your take becomes text: delete the words, and they're cut from the video.
- Change the color with one click. Pick a palette, or make one from a photo.
- Cut long pauses and things you said twice, and clean up your voice.
- Record a second camera at the same time, or add its video later, lined up by sound. Switch between the two with `1` and `2`.
- Write notes on the picture for whoever edits it. They come with the export, and never show in the video.
- Undo anything, even after you quit. Your recording is never changed.

**Let AI help, if you want**

- It finds ums, slips and rambles, and tells you why. You say yes or no to each cut.
- Use the Claude or ChatGPT plan you already pay for, with no API key. Or a free model on your Mac, with Ollama or Apple's AI.
- Connect Claude, and ask it to read your takes, edit them, and import videos. It can start a recording too, if you turn that on. It works over MCP.
- Transcripts are made on your Mac.

![Who helps you, all in one place](docs/images/ai.png)

**Send it off**

- Export a finished video or just the voice.
- Or a raw package, with everything you recorded and your cuts, for Final Cut Pro, DaVinci Resolve and Premiere Pro.
- Or copy the finished video, with your notes and what is said, for Claude to add graphics, b-roll and captions.

## This is not video editing software

Not in the slightest bit. It's recording software.

Here's how I use it. I record in here and get it to the most ideal raw footage for my editor. Then I send it out to them, and they handle it. It just makes recording a breeze, without having to fidget.

## The keys

| Key | Does |
|---|---|
| `R` | Record at your camera's own size |
| `Space` | Pause and resume, all in one video |
| `Cmd+.` | Stop and save |
| `Cmd+R` | Restart: throw this try away and go again |
| `Cmd+Delete` | Cancel: stop and don't keep it |
| `E` | Go back and edit, right now |
| `1`, `2`, `3` | Just you, your screen over you, or you over your screen. Add or remove a screen at any time, even while recording |
| `M` | Mute the mic |
| `X` | Scrap: mark the sentence you just flubbed (again for the one before) |
| `I`, `O` | Mark a longer bad part, start and end |
| `K` | Star a good moment |
| `B` | Go back a line in your script and mark the bad try |
| `Cmd+Z` | Undo the last mark |
| `Option+Left`, `Option+Right` | Move the mark you just made (add `Shift` for its end) |
| `Cmd+N`, `Cmd+E`, `Cmd+O` | Write, edit or open a script. Double-click a line to edit it, even while recording |
| `T` | Teleprompter at the side, in a box over the picture that you can move and resize, or off |
| `Up`, `Down` | Move the script a line |
| `+`, `-` | Teleprompter text size |
| `V` | Follow Voice: the script scrolls as you read, on your Mac only |

Click a saved take to edit it:

| Key | Does |
|---|---|
| `Space` | Play and pause, with the cuts skipped |
| `I`, `O` | Cut from here to there |
| `S`, `Delete` | Split, then delete the part you clicked |
| Drag a part | Move it. Drag its edges to make it shorter |
| `Cmd+D` | Duplicate the part you clicked |
| `H` | Hide or show the cuts |
| `Cmd++`, `Cmd+-`, `Cmd+0` | Zoom in, zoom out, show the whole take |
| `Cmd+Z`, `Shift+Cmd+Z` | Undo and redo |
| `?` | Explain what the mouse is on |
| `M` | Silence the voice and keep the picture |
| `N` | Record over it from where you are |
| `A` | Insert: split the take where you are and add a new part. Nothing is removed |
| `B` | Blur part of the picture |
| `W` | Write a note on the picture |
| `C` | Show the original |
| `E` | Continue recording from the end of this take, or click the + at the end of the timeline |
| `R` | Back to the camera, for a new take |

Click a take's name to rename it. The Items panel at the right lists your cuts, blurs, stars and more, one type at a time, and you can change several at once.

Marks are notes for your edit. Marks and edits never change your recording.

Click the question mark at the top left for what every button does. The full list is in [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## What you need

- A Mac with Apple Silicon, on macOS 14 or newer (15 for transcripts)
- An iPhone, webcam or USB camera, and a mic

## Install

1. Download the zip from the [latest release](https://github.com/anurieli/free-the-cam/releases/latest) and open it.
2. Drag Free the Cam into your Applications folder.
3. Open it. macOS says it can't check the app, because it isn't signed with a paid Apple account. Click Done.
4. Open System Settings, then Privacy & Security. Scroll down and click Open Anyway. You only do this once for each version.

Say yes when macOS asks for the camera and mic.

### Or build it yourself

You need Xcode.

```bash
git clone https://github.com/anurieli/free-the-cam.git
cd free-the-cam
scripts/bundle.sh
open ~/Applications/"Free the Cam.app"
```

macOS may ask for the camera and mic again after you rebuild.

## Where your videos go

`~/Recordings/Recorder/`, one folder for each project ([what's in it](docs/FORMAT.md)). Each take is a video, a separate WAV of your mic, and a small file with your marks and edits.

Pick a different folder in Settings. You can also choose what happens after each take:

- **Nothing:** it stays in that folder.
- **Copy to a folder:** a second drive, or a Dropbox, iCloud or Google Drive folder.
- **Run a command:** for your own storage system.

## Help build it

Found a bug? Open an issue. Fixed it? Send a pull request. `swift test` runs the tests.

- [How it's built, and why](docs/ARCHITECTURE.md)
- [How every feature works, and why it works that way](docs/features/README.md)
- [What gets saved on your Mac](docs/FORMAT.md)
- [Everything it can do](docs/CAPABILITIES.md)
- [What changed](CHANGELOG.md)

## Thanks

- [Underdog Bark 3.0](https://huggingface.co/FluidInference/bark-3.0-coreml) by Conway Research makes the transcripts. It's a model the app downloads, under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- [FluidAudio](https://github.com/FluidInference/FluidAudio) runs it on your Mac (Apache 2.0).

## License

[MIT](LICENSE). Download it, change it, do whatever you want with it.
