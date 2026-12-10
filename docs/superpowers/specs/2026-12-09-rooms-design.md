# Rooms: put the take inside a bigger room

Date: 2026-12-09. Status: approved by Ariel (full go-ahead to build, 2026-12-09). Calls marked **(my call)** were made after the builder check, while he was away.

## Why

Ariel films talking-head takes close up, in one corner of a room. He wants the finished video to look like a wider shot of a bigger, better room, an office with a large desk, with him smaller in the frame, while his own footage stays exactly as filmed.

We tested it on the Dec 8 cyber take. A model fills only the area around his frame with a room. The app places the real video in the exact spot the frame was, and its edges fade into the room. The 20 second test (`~/Downloads/expanded-office-test.mp4`) shows no visible seam.

He films in a few places, and in each one the table height, sitting or standing, and the light change. So a room is something he keeps and reuses: one per place he films, picked for a take before he grades it.

## Goals

- A **room library**: rooms he keeps, one per place he films, with a name. Rename and delete (deleting goes to the Trash).
- **Make a room** from a take: the frame at the playhead, a short description of the room he wants, two results to pick from.
- **Pick a room for a take**, before color. The take then plays and exports inside that room.
- A saved room **fits** a take only when the camera framed the same way. The app checks this. When it doesn't fit, it offers to make the room again for this take, with the saved room as the reference, so it stays the same room.
- The grade colors the room and the camera together, so they always match.
- What plays in the editor is what exports.

## Non-goals (for this version)

- Vertical (tall) rooms for reels. Rooms are 16:9.
- A moving camera, or a camera that was bumped mid-take. One placement per take.
- A room that moves: lamp flicker, a window with things passing. The room is a still image.
- A different room for one part of a take.
- Camera 2 inside a room. Where camera 2 plays, the picture is as it is today.
- Arms that swing past the edge of the original frame. They disappear at that edge. The bigger the room's frame margin, the rarer this is.

## Anti-goals (a failure even if it works)

- **Anything inside the original frame changes.** Only the area outside it is ever generated. The real video always covers the frame.
- **A visible box.** If the frame's edges show as a line, a color jump or walls that don't continue, the room is not good enough to keep.
- The room and the person having different color after grading.
- A drawn hand, arm or body part outside the frame. It would stay still while he moves.
- Sending more than one still frame of the person anywhere, or sending anything without saying so first.
- A new top-level button in the window.

## Hard constraints (from AGENTS.md)

- The recording is never changed, scaled or overwritten. A room is data in the edit.
- Deleting a room goes to the macOS Trash.
- The window stays simple: no new top-level button.
- No em dashes in UI text.
- Tests and builds make no sound and make no network calls.
- Every feature links to its settings and its how-to, and settings link back.

## Approaches considered

1. **The app calls KIE itself (picked).** A KIE key in AI settings, next to the Claude key. The recipe is fixed (build the picture to send, send it, check the result, composite), so nothing needs an AI to make judgments; the check is a measurement the app does itself. It's fast, costs a few cents, and works without Claude Code installed.
2. **The studio starts Claude Code with a skill.** The app already runs Claude Code for Clean up, locked down. A `room` skill would do the same steps with Ariel's connectors. More flexible, but slower, needs Claude Code, and nothing here needs judgment. Kept for open-ended work later (cutting reels, b-roll).
3. **Make rooms in chat and import the file.** The cheapest to build, but not started from the studio.

Ruled out by testing: Higgsfield's outpaint. It has no prompt and no mask, and it redraws the whole picture, the person included, so the real video can't be lined up with it.

## How it works

### Making a room

1. **The frame.** The frame at the playhead, from camera 1, as recorded (no grade). The panel says to pick a moment where he sits still with his arms in.
2. **The picture to send.** A 16:9 canvas, 3840x2160, sent as a JPEG (quality 0.92). The frame goes in at 60% of the canvas height (a setting: Small 50%, Medium 60%, Large 70%), centered left to right, with its top 17% down from the top, so there is more room below for the desk than above for the ceiling. The area around it is filled with the frame's own edges stretched outward and blurred (a Gaussian blur, sigma about 90 at 3840 wide). **Not flat gray**: tested, flat gray gives a visible box and a room in a different light.
3. **The words.** A fixed part that tells the model to replace only the blurry area, keep the photo where it is, continue every line and light across its edges, put a desk whose top starts at the photo's bottom edge, and draw no people or body parts outside the photo. Then the person's own description, which defaults to "a spacious modern home office with a large dark walnut desk, a bookshelf and a plant".
4. **The call.** KIE, model `nano-banana-2-1`, resolution 4K, aspect 16:9, PNG. Two calls at once, so there are two to pick from. Upload with `POST https://kieai.redpandaai.co/api/file-stream-upload`, start with `POST https://api.kie.ai/api/v1/jobs/createTask`, poll `GET https://api.kie.ai/api/v1/jobs/recordInfo?taskId=` every 5 seconds, give up after 5 minutes. A test call took about 70 seconds. Uploaded files are deleted by KIE after 24 hours. Cost: $0.045 each, about $0.09 a room.
5. **Lining it up.** The model doesn't keep the canvas's size: tested at 2K, it returns 2752x1536 for 2560x1440, with the frame shifted up 3 to 6 pixels. At 4K expect about 5504x3072. All tolerances are fractions, so they hold at any size. So the app never assumes where the frame is. It finds it: Apple's Vision image registration (or feature matching) between the canvas and the result, solving for scale and offset. If the frame came back more than 1% off in scale, or rotated, the result is thrown away and that call is made once more. Otherwise the app resizes and shifts the result so the frame lands exactly where it was put, and saves the room at the canvas's coordinates (3840x2160).
6. **The desk line.** The model draws the desk's front edge a little into the bottom of the frame. The app finds the row where the result stops matching the frame near its bottom (in the test: 19 pixels above the frame's bottom at 1440 tall, about 1.3% of the height). Everything below that row, full width, is the **desk layer**. If no clear line is found, there is no desk layer. It is saved but never drawn over the camera's picture (decided 2026-12-10). When the model instead carries the frame on below its bottom edge (a sleeve, a hand) and starts its desk lower, the app finds the desk's top under the frame (the strongest lasting step in the rows' medians, at most 8% of the height down) and stretches the room from there down to fill from the frame's bottom edge down, full width, so the desk's top sits exactly on the frame's bottom edge and arms the camera cut off go behind the desk (decided 2026-12-10).
7. **The light.** The room is color-matched to the reference frame's own edges (the same math as Match camera 2 to camera 1, `GradeTools.matchCube`), so the generated room is not warmer or cooler than the footage. `room.png` keeps this matched room.
8. **Picking.** The two results show side by side, each with the frame in it. He picks one, or tries again. The one he picks is saved. Nothing is saved until he picks.

The panel says before the first call that one still frame is sent to KIE, and that it costs about 9 cents.

### What a room is

A folder in `~/Library/Application Support/Free the Cam/Rooms/<id>/`, where `id` is a UUID made when the room is made **(my call: a stable id, so renaming a room never takes it off the takes that use it)**:

- `room.png`: the room, full size, with the reference frame inside it.
- `desk.png`: the desk layer, with transparency, if there is one.
- `room.json`: `schema` (`freethecam.room/1`), `id`, `name`, `made` (date), `frame` (where the camera goes: `x`, `y`, `width`, `height` as fractions of the room), `desk` (the desk line as a fraction of the height, or missing), `camera` (the camera size it was made from, in pixels), `size` (Small, Medium or Large), `words` (his description), `model`.
- `reference.jpg`: the frame it was made from, for the fit check and for making it again.

Renaming changes only `name` in `room.json`. A name is shown, never used as a path. Two rooms may not share a name: the same name again gets a number (`Office 2`). A room folder is never written over; deleting a room moves its folder to the Trash.

### The fit check

When a room is picked for a take, the app compares the take's frame at the playhead with the room's `reference.jpg`, using only the edges of the picture (the outer 20%, where the room is, not the person). It fits when they line up within 1% in scale and 1% of the width in position.

- **Fits:** it's applied.
- **Doesn't fit:** "This room was made with the camera framed differently." Two choices: **Make it again for this take**, or **Use it anyway**.

**Make it again for this take** **(my call)**: the same steps, with a second image sent beside the canvas: the saved room at 1K, with its old frame area filled the same blurred-edge way, so it shows the room but not the person. Only one still of the person leaves the Mac. The words add: keep the same room as the second image. The result is saved as a new room named "<old name> 2" and applied. The note before sending says two pictures go: this frame and the saved room without you.

### Matching each take's light

**(my call)** The light changes between sessions, so every take gets its own match. When a room is put on a take, the app reads the take's camera-1 frame at the playhead (as recorded, no grade) and saves that time in the take. Whenever the take opens or the room changes, the app matches the room to that frame: `matchCube(reference ring, to: take ring)`, where a ring is the outer part of the picture (the left and right 20% and the top 20%), never the person in the middle. That cube is applied to `room.png` and the desk layer once, before the take's grade. Nothing extra is saved but the time.

### Playing and exporting

- The take's frame is 3840x2160 while a room is on **(my call: a cap, so H.264 MP4 export works and the room stays sharp)**. The camera is scaled to fit its place in the room: a 1920x1440 camera at Medium is 1296 tall, a little smaller than recorded. The recording itself is never changed.
- `SceneCompositor` draws, in this order: the room, graded; the camera, graded, in the room's frame, with its left, right and top edges faded over 16 pixels at 1440 tall (scaled with the frame) and its bottom edge a hard line on the desk's top, no desk layer over it (with no camera, the desk layer is drawn over the room); then the screen and the masks, as today.
- The grade is applied to the room, the camera and the desk layer with the same cube, so they always match. The graded room is made once per grade, never per frame.
- With the screen layouts: in Camera and Overlay, the room shows (in Overlay the screen floats over the camera, inside the camera box). In Background, the screen fills the picture and the camera floats over it without the room.
- **The inner picture (my call).** While a room is on (Camera or Overlay layout), the picture as it would be without a room, at the camera's own shape (camera, the floating screen in Overlay, and the blurs), is made first and placed whole in the room's camera box. So a blur stays over what it covered, the camera's or the screen's, and in the editor blurs are drawn and dragged inside the camera box. A take framed horizontal or vertical before gets the camera's own shape inside the room, so its blurs move as with any frame change, and the app says so. In Background layout the room is not used. Notes are not drawn on the picture and do not change.
- Hold backslash: as today, the picture without color, room included.
- The raw package has the recordings ungraded as today, plus the room folder (`room.png`, `desk.png`, `room.json`), so another program can rebuild it.

### What is saved in the take

`timeline.room`: `id` (the room's id), `name` (its name when it was put on, shown if the room is gone) and `at` (the camera-1 time, in recording seconds, of the frame its light is matched to). Missing: no room. Older versions ignore it and show the picture as before, and drop it when they save. A room whose folder is missing is not applied, and the panel says so.

### Where it is in the window

- The Frame menu (Frame: camera, horizontal, vertical) gets the rooms: **Frame: room** opens the room picker.
- The room picker is a panel on the right, like Color: tiles of the saved rooms, each one showing this take's frame inside it, then **Make a room**. One click applies a room. A selected room shows **Remove room**.
- Make a room: the description box, Small, Medium or Large, the note about what is sent and what it costs, and **Make**. Then the two results to pick from.
- AI settings: a **KIE** key, saved in the keychain (`local.recorder.kie`, account `key`), with Save and Remove, like the Claude key. Without a key, Make a room links to it.
- The Color panel's top line says "Room: <name>" when a room is on, so it's clear the grade covers it.

### Help and docs

A help catalog entry (Rooms), a line in `docs/FEATURES.md`, a page `docs/features/editing/rooms.md` with How to and Decisions, `docs/FORMAT.md` (the room folder and `timeline.room`), `docs/CAPABILITIES.md` through `scripts/sync-help.sh`, and `CHANGELOG.md`.

## Left to the builder

- How the two results are compared on screen, and the tile size in the picker.
- Vision registration or feature matching for lining up and the fit check, as long as the tolerances above hold.
- The exact words of the fixed part of the prompt, within what it must say above.
- Where the code goes, by the parts table in `docs/ARCHITECTURE.md`: the KIE client next to `Claude.swift` in `Assist`, the canvas and line-up math in `Render`, the room file in `Document`, the panels in `App`.

## Checks

- Placement math: canvas, line-up and desk line, with synthetic images (a known frame placed in a known picture, then scaled and shifted like the model does). No network.
- The KIE client against stubbed responses: success, `fail`, a code in a 200 answer (401, 402, 429), and a timeout.
- The compositor: a frame with a room has the camera's pixels unchanged inside the faded edges and down to its last row, the room's right under it, and the graded room matches the graded camera.
- Opening a take whose room folder is gone shows the take as before.
- `swift test`, then `swift run Recorder --selftest synthetic /tmp/x`.
- One real room made by Ariel on a take, checked by eye at full size before release.
