# What Free the Cam can do

The one list of what the app does today. Updated with every change. Last updated 2026-12-07.

**Status words:** *Tested* means checked by automated tests or a generated test recording. *Built* means the code is in but nobody has confirmed it in real use. The first real take (70 seconds from a phone camera, with pauses and marks) was recorded on 2026-12-06.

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
| Pick size, frames a second and type, reconnect, see the USB speed | Camera settings | Choosing tested, panel and reconnecting built |
| Go down a size when nothing arrives | Automatic, in Auto | Which size is tested, the rest built |
| Camera and mic off when not recording | Automatic, click the picture to turn on | When they go off is tested, with a real camera built |
| Mirror a camera for new takes | Picture panel | Built |
| Say when no picture arrives, and copy the camera details | Message, Help menu | Built |

## See what is happening

Everything fits in the window at any size down to 800 by 600. Tested at six sizes, without a camera.

All built: a How to card, tooltips on everything, `?` to read more about what the mouse is on, live preview, picture size and real frame rate, dropped frames, file size, free space, mic level with a clip warning, a red banner while muted, a timeline of pauses, mutes, cuts and stars, and a list of saved takes.

## Teleprompter

| What | How | Status |
|---|---|---|
| Write or edit a script right in the panel, also while recording, keeping your place | `Cmd+N`, `Cmd+E`, or double-click a line | Tested without a camera |
| Reopen a recent script | Script menu | Built |
| Choose where new scripts are saved | Settings | Built |
| Open a `.md` or `.txt` script, with formatting removed | `Cmd+O` | Tested |
| Show it at the side, over the top of the picture, or not at all | `T` | Built |
| Move one line | `Up`, `Down` | Built |
| Jump to a line | Click it | Built |
| Change the script's text size | Buttons above the script, or `+`, `-` | Sizes tested, buttons built |
| Follow Voice, processed on this Mac | `V`, or the switch above the script | Matching tested, real speech not |

## Mark cuts while recording

Marks are notes saved with the take. They never change the video.

| What | How | Status |
|---|---|---|
| Cut the last sentence, and again for the one before | `X` | Tested |
| See what Scrap would cut | Red dashes on the recording bar | Logic tested, view built |
| See your words as you talk (macOS 26) | On the recording bar | Tested with a recording, not with a live mic |
| Cut from here to there | `I`, then `O` | Tested |
| Go back a line and cut the bad try | `B`, or click an earlier line | Tested |
| Star a good moment | `K` | Tested |
| Undo and redo marks | `Cmd+Z`, `Shift+Cmd+Z` | Tested |
| Look back on the recording bar: scroll, zoom, whole take | Scroll, pinch, `Cmd +`, `Cmd -`, `Cmd 0` | Logic tested, controls built |
| Cut an older part while recording | Click a sentence, then `Delete` | Logic tested, controls built |
| Move a mark | `Option` and an arrow, or drag it on the timeline | Logic tested, controls built |
| Set how far a button reaches | Right-click Scrap, Cut in, Cut out or Back line | Logic tested, controls built |

## Screen and frame

The camera and the screen are saved as separate videos at full size (`<take>.mov` and `<take>.screen.mov`). Layout changes are saved with the edits. Export puts them together.

| What | How | Status |
|---|---|---|
| Pick a screen, window or app to record while you talk | Add screen | Saving tested, picking and capturing built |
| Just you, screen over you, or you over the screen, switched while recording | `1`, `2`, `3` | Playback and export tested with generated video, keys built |
| The screen's box takes the window's own shape, also when you resize it | Add screen | Shape tested, live windows not |
| Let the screen cover the whole picture behind you | Fill | Tested |
| Record every screen at its own size, also after switching or resizing a window | Automatic | Files and export tested, not with a live screen |
| Remove the screen, or right-click it for more | The X on it | Built |
| Change when and how the screen shows, after recording | Screen row in the editor | Changes and export tested, dragging built |
| Move and resize the floating rectangle while recording | Drag it, or a corner | Built |
| Switch from any app | `Control+Option+1`, `2`, `3`, and `Space` to pause | Built |
| Horizontal, vertical or camera-shaped video | Frame menu | Export tested, menu built |

The recorder's own window shows up if you record the whole screen it is on. Pick one window or app instead, or use a second screen.

## Edit a take

Edits are saved in a small file, apart from the recording. The recording itself is never changed.

| What | How | Status |
|---|---|---|
| Open a take | Click it in the list | Tested with a copy of a real take, click built |
| Play with the cuts skipped | `Space` | Tested |
| Cut, split, undo, show the original | `I` and `O`, `S`, `Delete`, `Cmd+Z`, `C` | Cut, split and put back tested, the rest built |
| Adjust a cut | Drag its red edges, or turn it off in the Items panel | Logic tested, dragging built |
| Record over from any point, and switch back to the original | `N` | Saving, playing and exporting tested, recording it in the app built |
| Go back and edit in the middle of recording | `E` | Built |
| See the new part grow inside the take while you record it | On the editor's timeline | Where it goes is tested, the view is built |
| Continue recording, as one video | `E` in the editor, or the + at the end of the timeline | Saving, playing and exporting tested, recording it in the app built |
| Add a new part, and drag it to move it | `A` | Saving, playing and exporting tested, recording and dragging built |
| Move a part to the start, the end or between two others | Drag it, or right-click | Logic, playing and raw package tested, not tried by hand with a mouse |
| Duplicate a part | `Cmd+D`, or right-click | Logic and playing tested, menu built |
| Make a part shorter or longer | Drag its edges | Logic tested, not tried by hand with a mouse |
| Show or hide the cuts | `H`, or Show cuts | Timeline tested, switch built |
| Zoom, and change the timeline's height | `Cmd +`, `Cmd -`, `Cmd 0`, pinch, slider, the handle above | Built |
| Silence the voice and keep the picture | `M` | Tested |
| See the picture and sound of every part, also added ones | Editor timeline | Tested with generated video |
| Turn picture or voice off, set the volume | Beside the timeline | Built |
| Clean the voice | Clean, beside the timeline | Tested with generated sound, not a real voice |
| List cuts, words, fillers, pauses, blurs, stars or added parts, and change several at once | Items panel | Selecting and changing tested, panel built |
| Suggest cuts from the transcript, or what you ask for, with Apple's AI on this Mac | Items panel, under Suggested | Tested |
| The same with Claude, with your own API key | Settings, then Items panel under Suggested | Tested without calling Claude |
| The same with ChatGPT and your ChatGPT plan, or a model in Ollama | Settings, then Items panel under Suggested or Fillers | Tested with both, on a few made-up sentences |
| Let an AI program on this Mac read transcripts, cut, put back, star and rename | Connect, in Settings | Tested without an AI program. Changing settings files tested, the buttons built |
| Find sentences said more than once, and suggest which to cut | Items panel, under Repeats | Tested |
| Cut long pauses | Items panel, under Pauses | Finding pauses tested, button built |
| Export H.264 video, HEVC video or just the voice | Export | Tested with generated 4K video and a copy of a real take |
| Go back to recording | `R` | Built |
| Make a transcript on the Mac | Transcript tab, needs macOS 15 and an Apple chip, or macOS 26 | Tested with one real take. Downloading the model from inside the app built |
| Cut, put back and find words in it | Select words, `Delete` | Tested with made-up words, selecting built |
| Make its text smaller or larger | Buttons beside Search | Tested |
| Find fillers by what is around them, and ums in the sound | Items, under Fillers | Tested, and counted on one real 17-minute take with Claude. Cutting them by ear not checked yet |
| Undo and redo everything, 10 steps or as many as you set, after quitting too | `Cmd+Z`, `Shift+Cmd+Z` | Tested with a copy of a real take |
| Delete a part outright | `Delete` | Tested |
| Move unused parts to the Trash | Clean up unused parts | Finding them tested, button built |
| Export a raw package for an editor | Export | Files tested, not yet opened in other editing programs |
| Blur part of the picture: box, rounded box, oval or drawn, still or moving | `B`, or Blur | Export tested with generated video, drawing on the picture built |
| Drag a blur and see it change in the picture | Drag it, or a dot | Tested with generated video |
| Duplicate or delete a blur | Right-click it | Duplicating tested, menu built |
| Show which edges can be dragged, and the time while dragging | Mouse over a cut's edge or a blur | Built |

Exports are saved in the project's `exports` folder (beside the take, for older ones) as `<take>_edit_v1`, `_v2` and so on. They never replace an older one.

Record over, Insert and Continue recording stay in the editor, with a 3-2-1 countdown that plays the 2 seconds before. Record over and Insert ask first. `Esc` cancels, and moves what was recorded to the Trash. Parts recorded into a take are not listed as takes of their own. All of this is built, not yet tried with a live camera.

**Check by hand: no beeps.** Press every letter, number and arrow, and Delete, Return and Esc, in the recorder and in the editor. None may beep. Then type in the script panel and a rename box: typing must work.

## Projects and takes

| What | How | Status |
|---|---|---|
| Sort takes into projects, each one a folder | Menu and plus button above the list | Tested |
| See length, size and folder | Takes list | Size tested, the rest built |
| Rename a take | Click its name in the editor, or double-click it in the list | Saving tested, typing built |
| Move takes and their parts to another project, and back | Right-click, or the three dots | Tested, menu and Move back built |
| Show, save, send or trash takes and projects from a menu | Right-click, or the three dots | Built |
| Put a whole project in the Trash, and back | The project's three dots. Asks first | Built |
| Put a take and its parts in the Trash, and back | The trash can on it, or `Delete`. Asks first | Files and text tested, dialog built |
| Trash Footage's copies of takes too, and put them back | Delete Everywhere, when Footage has copies | Talking to Footage tested with a stand-in, question built. Needs a Footage with `footage trash` |
| Select several takes and trash them together | `Cmd`-click, `Shift`-click, `Cmd+A` | Selecting tested, clicks built |
| Cancel a recording, or start it over, with the script back at the top | `Cmd+Delete`, `Cmd+R` | Built |
| Record or trash while takes are still being copied or sent | `R`, or the trash can | Stopping a copy tested, the rest built |

## Storage

| What | How | Status |
|---|---|---|
| Choose the recordings folder | Settings | Built |
| Copy each take to a second folder or drive, checked against the original | Settings, After each take | Tested, switch built |
| Send takes or a project to Footage, when asked | Send to Footage above the picture, or right-click | Sending each take used for real, the new button built |
| Send every take to Footage by itself | Settings. Off by default | Built |
| Import videos from a card, a folder or Footage | Import above the takes, or drag them in | Copying tested, with one real camera file. The buttons are built |
| Flip the picture left to right | Right-click a take, Flip Picture | Tested with generated video |
| Save a small reference picture when the camera films on its own card | Automatic | Tested with generated video |
| Use a camera's own file as the picture, lined up by sound | Right-click a take, Replace Picture | Tested with generated video, and the sound of one real take with nine pauses |
| Record while the camera films on its own card, then attach its file | Camera menu, Camera records to its own card | Choosing the clip and the black picture tested, recording it in the app built |
| Save the finished video in any folder | Right-click, Save to Media | Opening it tested, the rest built |
| Ask before an export leaves out most of a take | Any export | Finding it tested, dialog built |
| Copy a prompt for an agent that will edit the take | Export menu | Text tested, button built |
| Run your own command on each take | Settings, After each take | Tested, switch built |

## How to use it

The same words as the How to card in the app.

### Start here

Recording and editing should be simple.

- **1. Record**: Pick your camera and mic at the top. Press R to start, Space to pause and Cmd . to stop.
- **2. Go back and fix it** (`E`): Messed up? Press E while recording or paused. Cut a part, record over it, add something you forgot, or clean up your voice. Press E again to keep recording.
- **3. Send it off**: Export the final video and post it, or export a raw package for your editor.
- **4. Not sure what something does?** (`?`): Rest the mouse on it to find out. Then press ? to read more about it here.
- **What it isn't**: This is recording software, not video editing software. It gets you the best raw footage, without the fidgeting.

#### What's new

The last few versions. The full list is in the changelog on GitHub.

- **Version 1.18**: Transcripts are better. They keep your ums and repeats, so you can cut them, and a 17-minute take takes seconds. For an older take, click Make it again above its transcript.
- **Version 1.17**: When you delete a take that Footage has too, you pick whether it goes only from Free the Cam or everywhere.
- **Version 1.16**: Clean up and Find fillers can use your ChatGPT plan, with no key, or your own models in Ollama. Pick one in Settings.
- **Version 1.15**: Find fillers now understands what you said, instead of using a list of words. Clean up and fillers can use your Claude plan, with no key. And Settings can connect Claude with one click.
- **Version 1.14**: The camera and mic go off when you're not recording. Click the picture to turn them on, or press R. And if your picture is the wrong way around, use Flip Picture.
- **Version 1.13**: Let Claude on your Mac read your transcripts and suggest cuts. Set it up in Settings, under Agents.
- **Version 1.12**: Clean up reads your transcript and suggests what to cut. Find repeats spots what you said twice. Both are in Items.
- **Version 1.9**: While recording or paused, scroll back on the recording bar, zoom, or click Whole take to see everything. Click an older sentence and cut it.
- **Version 1.8**: Filming on your camera's own card? Pick Camera records to its own card in the camera menu. Your takes wait for the camera's file, and Free the Cam offers to attach it when it turns up.
- **Version 1.7**: Import videos from a camera card, Footage or anywhere else. Or put your camera's own video in place of the picture recorded here, lined up by sound.
- **Version 1.6**: Right-click a take or project to show, save, send, move or trash it. Takes go to Footage only when you send them. Export warns you before it leaves out most of a take.
- **Version 1.5**: Record over and Insert stay in the editor. They ask first, then you watch the new part grow on the timeline. Stop, and it's in.
- **Version 1.4**: Your words show on the recording bar as you talk, and Scrap shows which ones it will cut before you press it. Press it again to go back another sentence.
- **Version 1.3**: Drag parts of your take into another order, or duplicate them. Drag a part's edges to make it shorter. Hide your cuts with H, and zoom with the slider beside the timeline.
- **Version 1.2**: Everything fits in the window, whatever its size. Click a take's name to rename it. The panel at the right is now Items: pick a type and change one or many at once.
- **Version 1.1.4**: Continue recording always adds to the end. Insert adds a part without removing anything. Record over replaces one, and used to be called Retake. You see the new part grow while you record it.
- **Version 1.1.3**: Switch screens or resize a window while recording, and each one stays sharp.
- **Version 1.1**: Restart and cancel a recording, edit your script while you record, add or remove a shared screen at any time, and blurs that follow the mouse.

### Recording

#### Basic controls

- **Record** (`R`): Starts a new take. You don't have to wait for the last one to be copied or sent.
- **Pause, Resume** (`Space`): Nothing is recorded while paused. Resume continues the same video with no gap.
- **Stop** (`Cmd .`): Ends the take and saves it.
- **Restart** (`Cmd R`): Throws away what you're recording and starts again right away, from the top of your script. The old try goes to the Trash.
- **Cancel recording** (`Cmd Delete`): Stops and doesn't keep it. Your script goes back to the top. The recording goes to the Trash, and you can click Put it back.
- **Mute** (`M`): The video keeps recording, with silence. It stays muted until you press M again.
- **Camera, mic and format**: The menus at the top pick your camera and mic. The picture is never scaled. You can't change them during a take.
- **Camera settings**: Click Picture, beside the mic menu, to pick the size, frames a second and type. Only what your camera offers is listed. Auto uses the best picture, and tries a smaller one if nothing arrives. A green dot means the picture is arriving. Reconnect camera starts it again.
- **Camera on and off**: To save battery, the camera and mic are only on while you record, or after you turn them on. Click the black picture to see yourself before a take, or just press R: it starts as soon as the camera is ready. They go off after a take, when you edit, when the window is hidden, and after 2 minutes without a click or key.
- **Mirror**: In the Picture panel. Flips what this camera shows left to right, for new takes. The recording isn't changed, so Flip Picture takes it back.
- **No picture**: Click Reconnect. If that doesn't help, turn the camera off, unplug it, wait 10 seconds, plug it in and turn it on. On an Osmo, tap Webcam on its screen. Copy Camera Details, in the Help menu, copies what the camera was asked for and what it sends.
- **Levels**: The bar at the bottom right is how loud you are. If it says CLIP, you're too loud: turn the mic down or move back. Drops are frames the Mac couldn't keep up with. There should be none.
- **Frame**: Makes the video horizontal, vertical, or the camera's own shape. Pick it before recording, or change it later in the editor.

#### Screen sharing

Record your screen while you talk. There are two ways to show it, and you can switch at any time, even while recording.

- **Add screen**: Click it above the picture and pick a screen, window or app. A window or app is best: a whole screen can show Free the Cam too. The box takes the window's shape. The size it's recorded at is at the right.
- **Screen over me** (`2`): You fill the picture, and your screen floats over you in a rounded rectangle.
- **Me over screen** (`3`): Your screen fills the picture, and you move down to the bottom.
- **Fill**: With you over the screen: your screen covers the whole picture, and its edges may be cut off. Off shows all of it.
- **Just me** (`1`): Hides the screen. Press 2 or 3 to bring it back.
- **Remove screen**: The X on your screen, or right-click it for more. You can add, change or remove a screen while recording, and the video goes on.
- **Move it**: Drag the floating rectangle to move it, or a corner to resize it. Moves you make while recording are in the video.
- **From another app** (`Control Option 1`, `2`, `3`): Switches while you're in the app you're showing. Control Option Space pauses.
- **Change it later**: Open the take. On the Screen row of the timeline, drag the ends of a bar to change when your screen shows, or right-click for the layout.
- **What gets saved**: Two separate videos, you and your screen. Export puts them together.

#### Reading a script

Show your script while you record. To write or change one, see Script.

- **Open Script** (`Cmd O`): Opens a text or Markdown file. Recent ones are in the Script menu.
- **Script: side, top, off** (`T`): Shows the script beside the picture, over the top of it, or not at all.
- **Move a line** (`Up`, `Down`): Moves without marking a cut. You can also click a line.
- **Text size** (`+`, `-`): Makes the script larger or smaller. The two letter buttons above the script do the same.

#### Follow Voice

Follow Voice moves the script for you as you read it aloud. It never starts, stops or changes the recording. You need a script open. It listens on this Mac only, in English.

- **Turn it on or off** (`V`): The switch is above the script. It starts off. It only moves forward, and the arrow keys always work too.
- **Before recording**: It follows you, so you can rehearse.
- **While recording**: It follows you and notes when you said each line, so Back line knows what to mark.
- **While paused**: It keeps listening. Reading the script aloud still moves it, so turn Follow Voice off if you don't want that.
- **While muted**: Same as paused: your sound isn't recorded, but Follow Voice still hears you.

#### Marking mistakes

These buttons leave notes for the edit. They never cut or delete any video. They work during a take, paused or not.

- **Scrap** (`X`): Press it right after you flub a sentence to mark that sentence to cut. Press it again right away to go back another sentence. The red dashes on the recording bar show what it cuts. If it can't find where the sentence starts, it cuts 10 seconds.
- **The recording bar**: Your video as you record it. Each blue block is a sentence, with your words in it. Red is cut, gray is muted, a yellow line is where you paused. The thin bar below is the whole take. Words need macOS 26. Without them you see your sound.
- **See the whole take** (`Cmd 0`, `Cmd +`, `Cmd -`): While recording or paused, scroll on the recording bar to look back, or drag the thin bar below it. Pinch or use the slider to zoom. Whole take shows everything so far. Back to live follows what you're recording again.
- **Cut an older part** (`Delete`): Click a sentence on the recording bar, or drag over any part of it. Its words show below. Click Cut this, or press Delete. Cmd Z puts it back. Scrap still cuts the last thing you said.
- **Cut in** (`I`): Marks where a bad part starts. Press Cut out where it ends.
- **Cut out** (`O`): Marks where the bad part ends. Press Cut in first.
- **Back line** (`B`): Redo a line of your script. The script goes back one line, and your last try at that line is marked to cut. To go back further, click an earlier line.
- **Star** (`K`): Marks a moment you liked.
- **Undo** (`Cmd Z`): Takes back your last mark or layout change. Shift Cmd Z does it again.
- **Adjust a mark** (`Option Left`, `Option Right`): A new mark has a white outline for 6 seconds. These keys move its start, and adding Shift moves its end. You can also drag marks on the timeline during a take.
- **Change what a button does**: Right-click Scrap, Cut in, Cut out or Back line to set how far it goes.

### Editing

#### Editing basics

Edits are saved by themselves. Your recording is never changed.

- **Back to recording** (`R`): Goes back to the camera. Press it again to start a new take.
- **Play, Pause** (`Space`): Plays the take with the cuts taken out.
- **Show original** (`C`): Plays everything you recorded, cuts included.
- **Cut in and Cut out** (`I`, `O`): Cuts from one point to another. Drag the red edges to adjust a cut, or turn it off in the Items panel.
- **Split** (`S`): Splits the take where you are, so you can select one side.
- **Delete or Put back** (`Delete`): Deletes the part you clicked. If you clicked a red cut, puts it back.
- **Undo an edit** (`Cmd Z`): Takes back your last change, even one you recorded over, and even after you quit. Shift Cmd Z does it again. You get 10 steps, or more in Settings.
- **Silence** (`M`): Silences the voice and keeps the picture, for the part you clicked or from Cut in to here.
- **Picture and Voice**: The switches beside the timeline turn each one off, here and in the export. The slider is how loud your voice is.
- **Clean**: Takes out rumble and room noise and evens out your voice. Turn it off to compare.
- **Move around** (`Left`, `Right`): One frame at a time. Add Shift for a second. Or drag the numbers above the timeline, or the white line.
- **Zoom** (`Cmd +`, `Cmd -`, `Cmd 0`): Zoom in for small cuts, or out to see more. You can also pinch, or use the slider beside the timeline. Cmd 0 shows the whole take. Drag the handle above the timeline to change its height.

#### Arrange

Split a take with S first. Then each part can go anywhere. Undo takes it back.

- **Move a part**: Drag it on the timeline. The yellow line shows where it lands. Or right-click it and choose Move to Start or Move to End.
- **Duplicate a part** (`Cmd D`): Click a part and press Cmd D, or right-click it. The copy goes right after it.
- **Shorten a part**: Drag its left or right edge. Drag it back out to get the rest again.
- **Show or hide cuts** (`H`): Hides the red cuts, so the timeline shows only what's in the video. Press H again to show them.

#### Add to a take

Open a take, or press E while recording, and move to the spot you want.

- **Record over** (`N`): Replaces the take from where you are, for as long as you record. It asks first. You stay in the editor, hear the last 2 seconds, and see the new part grow on the timeline. Press Cmd . when done, or Esc to cancel. The original is kept, so you can undo.
- **Insert** (`A`): Splits the take where you are and adds a new part there, right on the timeline. It asks first, and nothing is removed.
- **Delete a part** (`Delete`): Click a part and press Delete. It's gone from the video. For a part you recorded over, click it: the Items panel can go back to the original, or delete the original and keep the new one.
- **Clean up unused parts**: Moves recordings you deleted or undid to the Trash, to free up space. The button shows up once undo can't bring them back.
- **Continue recording** (`E`): Carries on from the end of this take, as one video, after a short countdown. Or click the + at the end of the timeline.

#### Items

Everything you did to a take is listed at the right: cuts, blurs, stars and more. Click something on the timeline and it's selected here too.

- **Pick a type**: Click Cuts, Fillers, Blurs or another one at the top. You see one type at a time, with its own buttons and settings.
- **Pick one or many** (`Cmd click`, `Shift click`): Click one to go there. Tick more boxes, or Select all, to change several at once. Then turn them off, put them back or delete them. Undo takes it back.
- **Turn one off**: The switch beside a cut plays that part again without losing the cut. Turn it on to cut it again.
- **Change several blurs**: Under Blurs, select the ones you want. How strong they are, the soft edge and squares change for all of them.
- **Clean up**: Under Suggested. Reads your transcript and suggests what to cut, like things you said twice and slips. Each one says why, and nothing is cut until you say so. Reading a long take on this Mac takes a minute or more.
- **Tell it what to cut**: Under Suggested. Write it in your own words before you click Clean up, like “cut everything about my dog” or “keep only the part about sleep”. Leave it empty for a normal clean up.
- **Pick who cleans up**: In Settings, for Clean up and Find fillers. Claude and ChatGPT are best. They get the transcript's text but not your video or sound. They use the plan you already pay for, through Claude Code or Codex on your Mac, and need no key. Ollama and Apple's AI are free and nothing leaves this Mac, but they miss more.
- **Find repeats**: Under Repeats. Finds sentences you said more than once, also when you stopped halfway and started over. It suggests cutting the earlier tries and keeping the last whole one. The gear sets how close together and how alike they have to be.
- **Check a suggestion**: Suggestions are dashed here and on the timeline, and nothing is cut yet. Play it, then click Cut it or Keep it. Cut all suggested does the whole list at once, and one Undo takes it back.
- **Find fillers**: Under Fillers. Finds ums, stammers, restarts and words like "you know", but only where they mean nothing. It also listens for ums the transcript left out. Play each one, then cut it or keep it.
- **How tight**: Light finds only what anyone would cut. Normal adds filler words. Tight adds small ones, like a So that opens a sentence. Click Find fillers again after you change it.
- **Keep breaths**: On, the pause after a filler stays, which sounds natural. Off, it's cut too.
- **Edited by Claude**: What Claude cut by itself, with its reasons. It shows up once there is some. Turn one off to play it again, or click Undo all of these.
- **Cut long pauses**: Under Pauses. Finds every silence as long as you pick, and cuts it.

#### Transcript

Cut your video by deleting words. Open a take and click Transcript at the top right. It's made on this Mac, in English, and needs macOS 15 and an Apple chip.

- **Make transcript**: Turns what you said into text. The first time, it downloads Bark, a free speech model that keeps your ums and repeats. It's 420 MB. Parts you add or record over are included.
- **Make it again**: Listens to this take again and replaces the transcript. Your cuts stay. Use it for takes you made a transcript of before version 1.18.
- **Pick who listens**: In Settings, Transcripts use. Bark is best for cutting ums. Apple's is built into macOS 26, and leaves most of them out. With both, nothing you say leaves this Mac.
- **Go to a word**: Click it. The word being said is green.
- **Cut words** (`Delete`, `X`): Drag over the words first. Cut words are crossed out.
- **Put words back**: Click a crossed-out word, or select several and press Delete.
- **Transcript text size**: The two letter buttons beside Search make the words smaller or larger. Your size is kept.
- **Search**: Type in the box and press Return for the next match. Esc goes back.

#### Blur

Hide a face, a name or anything else in the picture. It's hidden in the videos you export. Your recording still shows it, so don't share that one.

- **Blur** (`B`): Press B and drag over what to hide. For an oval or your own shape, use the Blur menu at the top.
- **Draw it**: Draw around the thing, or click its corners and double-click to finish.
- **Move and resize**: Drag the blur on the picture. Drag its dots to change its shape. The picture changes as you drag.
- **When it shows**: It starts where you are and lasts 5 seconds. Drag the ends of its purple bar to change that.
- **How it looks**: Click the blur, or choose Blur Settings in the Blur menu. At the right you can set how strong it is, how soft its edge is, or squares instead.
- **It moves**: Turn it on, go to another moment, and drag the blur to where the thing is now. The blur glides between the two.
- **Duplicate a blur**: Right-click the blur, on the picture or on its purple bar, and choose Duplicate.
- **Unblur** (`Delete`): Removes the blur you clicked. Or right-click it and choose Delete.

#### Script

Write it here and fix it as you go, even while recording.

- **New Script** (`Cmd N`): An empty script, ready to type or paste into. It saves itself when you click away.
- **Edit Script** (`Cmd E`): Double-click a line and type. You can do it while recording too. Click away or press Cmd Return to save, or Esc to go back to how it was. Follow Voice waits until you're done.
- **Name a script**: Click its name, above the script. Files you keep in other folders can't be renamed here.

#### Agents

Let an AI program on your Mac, like Claude, help you edit. It can read your transcripts, cut, star and rename. It never touches your recordings.

- **Connect Claude**: In Settings, click Connect beside Claude Code or the Claude app. It adds Free the Cam to Claude's settings and changes nothing else. Then start a new Claude Code session, or quit the Claude app and open it again. Disconnect takes it out.
- **Ask Claude**: Make a transcript of your take first. Then ask Claude something like “read my newest take in Free the Cam and cut the fillers”. The transcript goes to Claude. Your video and sound don't.
- **Check what Claude suggests**: It shows up by itself in Items, under Suggested, with a reason. Nothing is cut until you click Cut it. If Free the Cam is closed, the suggestions wait until you open it.
- **Let agents edit directly**: In Settings. On, Claude can cut by itself when you ask. Everything it cuts is in Items, under Edited by Claude, and Undo takes it back. Off, it can only suggest.

### Saving

#### Takes and projects

- **What a take is**: One recording, with its edits. The video file is never changed, so you can always go back.
- **What a project is**: A folder for takes that belong together. In Finder its name ends in .ftc. It has your recordings in media and your exports in exports.
- **Unsorted**: Where takes go when no project is picked. In Finder, it's the folder called Inbox.ftc.
- **The exports folder**: Finished videos and raw packages go here, inside each project. A new export never replaces an older one.
- **Projects**: Pick a project above the takes. New takes are saved in it. Each project is a folder.
- **Project menu**: Click the three dots beside the project's name, or right-click it. Show it in Finder, save or move all its takes, or move the project to the Trash.
- **Open a take**: Click it to play and edit it. Each one shows its length, size and folder.
- **Rename a take**: Click its name above the picture, or double-click it in the list. Return saves it.
- **Trash a take** (`Delete`): Click the trash can on it, or select takes and press Delete. You're asked first. The take, its parts, exports and edits go to the Mac's Trash, and the space is free once you empty it. You can put it back. Copies on another drive stay. So do copies in Footage, unless you pick Delete Everywhere.
- **Delete everywhere**: If Footage has copies of what you delete, you can pick Only from Free the Cam, or Delete Everywhere. Everywhere also moves Footage's copies to the Trash, on its drive or this Mac. You see what goes, and Put it back brings back both. Nothing on a camera's card is touched.
- **Select several takes** (`Cmd A`): Cmd-click takes to select them, or Shift-click to select everything in between. Cmd A selects all of them, and Esc none. Then delete them together.
- **Take menu**: Right-click a take, or click its three dots. Show it in Finder, save the video, send it to Footage, move it to another project or put it in the Trash. With several takes selected, it does it to all of them.
- **Move to a project**: Right-click a take and choose Move to Project. Its parts, edits and exports go with it. Click Move back to undo it.
- **Save to Media**: Saves the finished video, with your cuts, in a folder you pick. It starts in Movies, then remembers the last one you used.
- **Send to Footage**: If you have Footage, sends it a copy of the take. Takes it has are marked In Footage. Settings can send every take by itself.

#### Import

Filmed something with another camera? Bring it in. It's copied, and the original stays where it is.

- **Import a video**: Plug in the camera's card, click Import above your takes, choose Import Video and pick the files. Or drag them into the window. Each one becomes a take you can edit like any other.
- **Import from Footage**: If you have Footage, click Import and choose Import from Footage. Pick clips and click Import. If a drive isn't plugged in, it says which one.
- **Camera records to its own card**: In the camera menu at the top, choose Camera records to its own card. Press record on your camera, then press R here. Film and mark mistakes as usual, then stop both. To see yourself here, click Picture and choose a reference picture.
- **Reference picture**: What the Mac's camera sees while your real camera films. It lets you see yourself, edit before the camera's file is attached, and have something if the camera fails. It's saved small, at 720p or less. Choose Off in the Picture panel to save only sound.
- **Attach the camera file**: Takes filmed that way say Waiting for camera file. Put the card in your Mac, or import the clip. When Free the Cam offers to attach it, click Attach, check that the two pictures match, and click Use This Picture.
- **Flip the picture**: Is your picture the wrong way around? Right-click the take and choose Flip Picture. In the editor, it's in the Picture menu. Screen shares aren't flipped, and Undo takes it back. A raw package keeps the picture as it was recorded.
- **Replace the picture**: Recorded here while another camera filmed you too? Right-click the take, choose Replace Picture with Camera File and pick its video. It's lined up by sound, part by part if you paused. Your cuts stay, and Undo brings the old picture back.

#### Export

- **Export**: Final video saves your edit. Raw package saves everything you recorded, for an editor. Both go in the project's exports folder. For older takes, they're next to the recording.
- **Copy handoff prompt**: Copies a message you can paste to an AI agent. It says where the take, the raw files, your cuts and the transcript are. If there's no up to date raw package, it makes one first.
- **Most of it left out**: If more than half of what you recorded wouldn't be in an export, you're asked first and shown what's missing.
- **Raw package**: One folder with every video and mic recording, the transcript, and your cuts in files that Final Cut Pro, DaVinci Resolve and Premiere Pro open. Blurs aren't in it.

#### Settings

Click the gear at the top, or press Cmd comma.

- **Where takes go**: The folder your recordings are saved in. Takes you already have stay where they are.
- **After each take**: Copy every take to a second drive, run your own command, or do nothing.
- **Video codec**: How the video is saved. HEVC is right for nearly everyone. ProRes files are about ten times larger, 2 GB a minute or more.
- **Undo steps**: How many changes you can take back in each take. They're kept after you quit.
- **Scripts**: The folder new scripts go in, and whether recording pauses while you edit one.

## Where a take goes

1. **The Mac, while recording:** `~/Recordings/Recorder/<project>.ftc/`, or `Inbox.ftc` with no project. You can pick another folder in Settings. The videos and sound are in `media`, edits in `takes`, and finished videos in `exports`. See [FORMAT.md](FORMAT.md). Takes made before this stay in the folders they were in.
2. **After Stop:** by default the take stays in step 1 and the list says "Saved on this Mac". Settings can copy it to another folder, run a command, or send it to Footage. Steps 3 to 5 are only for Footage. With it, Free the Cam runs `footage ingest`. Footage copies the movie and WAV to `~/.footage/inbox/` and checks that the movie copy matches the original.
3. **Transcript and description:** Footage transcribes the take on the Mac. It then sends the transcript and a few frames to Claude for a title, summary and tags.
4. **The library drive:** Footage files the take on the library drive, by date and camera, and checks the copy before removing its own inbox copy. If the drive is unplugged, the take waits in the inbox until it is plugged in.
5. **Footage library page:** the take can be searched there like any other clip.

Good to know:

- Free the Cam and Footage ingest never delete the originals in `~/Recordings/Recorder/` by themselves. They stay until you remove them or put them in the Trash, so they use Mac space.
- There is no built-in cloud backup, but After each take can copy to a synced folder. Video is not in GitHub.
- If the hand-off fails, the take stays in step 1 and the Takes list shows why. Logs: `~/Library/Logs/Recorder/`.
- The cut marks are stored with the clip in Footage, but the library page does not show them yet.
- A real take has been through the import and was transcribed and described.

## Known limits

- Recording over a part needs the same picture size as the take. The new part is a file of its own, and is needed.
- The Osmo Pocket 3 offers 4K at up to 30 fps over USB as MJPEG. It also lists 48 to 60, but macOS drops all of those frames, so Auto leaves them out. 4K at 30 is not yet confirmed with a live camera.
- Clean loads the whole voice file, so very long takes use a lot of memory.
- The camera and voice share one mic, so there is one sound track to edit.
- Going back to edit ends that recording file, so one video can be made of several files. Each goes to Footage separately.
- Silence can't be used on a part that was moved or copied. Silence it first, then move it.
- A silence or blur shows on every copy of the part it is in.
- A blur stays at its place in the frame. If you change the frame or the layout, check it still covers things.
- A blur over a part added from another recording covers that whole part, if it covers the spot where the part was added.
- Not built: titles and effects, joining old takes, more than one camera, streaming, cloud upload.
