# Rooms

Put your take in a bigger room made by AI. Only the area around your frame is made new, and your recording is never changed.

## Rules

- Frame: room, in the Frame menu, opens the Room tab at the right. There is no new button in the window.
- The tab starts with one button, Expand the Room. One click makes a new room around the frame at the playhead and puts the take in it, with the room words and size under Options (closed at first: the description, empty for the default room, and Small, Medium or Large). Under the button one line says that one still frame of your camera and the room's words go to KIE, and that it costs about 9 cents, up to 18 if a picture has to be made again. Below it, small: pick a moment where you sit still with your arms in.
- Nothing is sent without a click on Expand the Room, Try again, or a setting that has to be made again, and each says what it costs. Other version sends nothing. While a room is being made or saved, every other click that could send is ignored, so one click never sends twice.
- There is no picking step. When KIE answers, the first room is saved and put on the take at once; a new room is called Room, with a number if that is taken. If KIE made two, Other version puts the take in the second (saving it then), and back again. Try again makes it again the same way. Rename a room from its right-click menu.
- The rooms you kept are the settings, the tiles under Settings, each with this take's own frame in it. A click on a setting: in use already, nothing; fits this take's framing, put on at once, free; doesn't fit, made again for this take right away, at its size and with its words, and put on. The tile's tooltip says which, and the cost. Remove room takes it off, and so does another Frame.
- The frame that goes to KIE has the take's blurs at that moment drawn on it, where they cover your camera, for any frame shape or layout. A blur over the screen only does not touch it. The room's own files keep the real frame, since they stay on this Mac.
- Only the area outside your frame is ever made. KIE gets a mask that keeps your frame, so the AI never redraws it. The real video always covers the frame, and there is no box, line or jump where it ends. The room has no hands, arms or people outside the frame.
- Your frame is lined up where it was put, by measuring, never by trusting the AI. A room that came back off by more than 1% or turned is thrown away and made once more.
- Your frame is never covered. The desk's top edge sits on the bottom of your frame, so your arms and hands go behind it. The other edges fade into the room.
- A mic or anything else in front of the desk carries on below your frame down to its arm or stand on the desk, straight on from your real picture at the edge.
- The room's light is matched to this take, and the grade covers the room and you together, so you never look like two pictures.
- Near your frame, the room takes on your frame's own light at its top and sides, side by side, and goes back to the room's over about a fifth of its height. The camera's darker corners or a lamp falling off never leave a box. Only plain stretches of the edge count, where the room and the frame show the same kind of thing, and the room is lightened, darkened or warmed a little, never tinted.
- While a room is on, the picture is 3840 by 2160, and your camera is scaled down to fit its place in the room. The recording is never changed.
- Camera and Overlay show the room. In Overlay the screen floats over the camera, inside the camera box. In Background the screen fills the picture, and the room is not used.
- Where camera 2 plays, the picture is as without a room: camera 2 fills the 3840 by 2160 frame, with its own color, and blurs there cover the whole picture.
- Where your camera does not cover its place in the room (a camera of another shape than the one the room was made with), the room fills it. A person from the session the room was made in never shows. Under your camera the room keeps the frame it was made around, so your edges fade into matching pixels. The tiles show the same.
- What plays in the editor is what exports. Hold `\` to see the picture without color, the room included.
- A room is kept on this Mac, with a name. Rename it, or delete it to the macOS Trash from its right-click menu. A room is never written over. The same name again gets a number.
- A take whose room is gone, or whose room picture can't be read, plays as before, and the tab says so.
- Export and Save to media wait for the room to be made ready, so a video started the moment a room goes on has it.
- A setting made with the camera framed differently does not fit, and is always made again for this take: this frame and the setting's desk go, so the desk, its wood and what is on it stay the same, and the walls carry on from this take's own picture. The room made again keeps the setting's name and is saved with `from`, the setting's id, so it never shows as a tile; the setting's tile shows as in use. Clicking that setting again on a take it fits puts the room made again on, free, before anything is sent. A room is always made again from the original setting. Deleting a setting leaves the rooms made from it, so the takes that use them keep them.
- A take with Fix Stretched Picture is made and shown in its true shape.
- Blurs stay over what they covered. A take framed horizontal or vertical before gets the camera's own shape inside the room, so its blurs move as with any frame change. The app says "New frame. Check that your blurs still cover things." when a room goes on or comes off and the take has blurs.
- The KIE key is in Settings, AI, kept in the keychain. Without one, Expand the Room is a link there, and the settings link back.
- Everything is saved with the edit and can be undone. The raw package has the recordings as they are, and a `room` folder. Its edit files have the camera's frame size, as without a room.

## How to

1. Open a take. In the Frame menu, choose Frame: room. The Room tab opens at the right.
2. If you have not added a KIE key, click Add your KIE key in Settings, AI, paste it and save it. You only do this once.
3. Move to a moment where you sit still with your arms in, and click Expand the Room. It takes about a minute, and your take is in the room. To say what the room looks like, or pick Small, Medium or Large, open Options first.
4. Click Other version for the second room KIE made, or Try again for a new one.
5. On another take, open Frame: room and click the room under Settings. If that take is framed differently, it is made again for it, with the same desk; the tooltip says when that costs about 9 cents. Right-click a room to rename it or move it to the Trash.
6. To take it off, click Remove room, or pick another Frame.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-09 | Wanted the video to look like a wider shot of a bigger room, with his footage exactly as filmed. | Only the area around the frame is made. The real video covers the frame, and a desk strip goes over its bottom edge. |
| 2026-12-09 | A flat gray border gave a visible box and a room in different light. | The area around the frame is the frame's own edges, stretched out and blurred, so the room keeps the same light. (Undone 2026-12-10: with a mask, gray works.) |
| 2026-12-09 | The AI returns the picture at another size, with the frame moved a few pixels. | The app finds the frame by measuring, and puts it back exactly. A bad one is thrown away and made once more. |
| 2026-12-09 | Rooms could be called by name. | Each room has its own id, so renaming it never takes it off the takes that use it. |
| 2026-12-09 | A room made in another session has different light. | Each take matches the room to its own frame, using only the edges, never the person. The time of that frame is saved in the take. |
| 2026-12-09 | A saved room might not fit a take framed differently. | The app checks the edges of the picture. If it does not fit, it offers to make it again for this take, or to use it anyway. |
| 2026-12-09 | Making it again would send the saved room with the person in it. | The saved room is sent without the person, so only one still of you leaves the Mac. The tab says two pictures go. |
| 2026-12-09 | A 1920 by 1440 camera and a room need one picture size. | The picture is 3840 by 2160 while a room is on, so the MP4 export works and the room stays sharp. The camera is a little smaller than recorded. |
| 2026-12-09 | Blurs did not stay over what they covered inside a room. | The picture is made first, as it would be without a room, then placed whole in the room. Blurs follow where the camera really sits, and are drawn and dragged inside it. |
| 2026-12-09 | A take framed horizontal or vertical has blurs that move when it gets the camera's own shape. | That is accepted, and the app says so, as it does for any frame change. |
| 2026-12-09 | Both rooms from one Make needed the same picture. | One upload is shared by both calls, so less leaves the Mac. |
| 2026-12-09 | Pressing Make again, or Make it again, while a room was being made could change it. | Nothing in the tab can be changed while a room is being made. |
| 2026-12-10 | Putting a room on or taking it off could move blurs without a word. | The app says "New frame. Check that your blurs still cover things." when the take has blurs. |
| 2026-12-10 | Choosing Frame: room while another tab was open showed nothing. | Frame: room always opens Room. |
| 2026-12-10 | A room tile could show the picture in the wrong shape. | Tiles use the picture's own fit, so what you see is what the take gets. |
| 2026-12-10 | A room needed to leave with the take for another editor. | The raw package has a `room` folder with `room.png`, `desk.png` and `room.json`. A take with no room, or whose room is gone, has none, and that is no error. |
| 2026-12-10 | Ariel saw the desk layer cut his hand and the mic along a line at the bottom of the frame. | The desk layer is no longer drawn over the real picture, and every edge fades instead. `desk.png` is still saved and in the raw package. |
| 2026-12-10 | Another branch already took 1.37. | Rooms is 1.38. |
| 2026-12-10 | On a real take a box showed: by the frame's top right edge the room was up to 58 levels brighter than the frame beside it. One light match for the whole room can't follow the camera's vignette or a lamp falling off. | Along each side, the room just outside is compared with the frame just inside, color by color, and the room near the frame is evened out to it, fading back over 22% of the height. Lines already ran on across the edge; only the light was off. |
| 2026-12-10 | Where a red and blue poster in the frame met a white door and a plant the AI drew outside, the evening out spread a pink glow over the room by the left edge. | Only plain stretches of the edge are trusted, and the rest takes its light from plain stretches nearby, or none. The room's brightness can change, but each color by at most 8% more than the others, so it never takes on a tint. |
| 2026-12-10 | A frame cooler than the room beside it, (87,101,114) against (103,105,104), was only half corrected, so a faint box showed. | Each color may now move up to 15% more than the others. Busy stretches are still left out, so a poster or a plant still can't tint the room. |
| 2026-12-10 | Make it again sent the two pictures right away, before the note on what goes could be read. | It only sets up the Make section, with its note. Nothing is sent until Make is clicked. |
| 2026-12-10 | The frame sent to KIE showed what a blur hid. | The blurs at that moment are drawn on the copy that is sent, and the answer is lined up with that copy. The room's own files keep the real frame, since they stay on this Mac. |
| 2026-12-10 | A take with Fix Stretched Picture sent its frame stretched. | The frame goes through the take's shape fix first, as it plays, for Make and for the tiles. |
| 2026-12-10 | "About 9 cents" left out a picture made again, and the notes did not say the description goes too. | The tab says about 9 cents (up to 18), and Settings, the how-to and this page say the description goes with the picture. |
| 2026-12-10 | A camera of another shape left the old session's frame showing above and below it. | The camera box in the room is filled from the room around it before the light is matched, for the picture and the tiles. |
| 2026-12-10 | Camera 2 was drawn in camera 1's place in the room, with the room graded as camera 1. | Where camera 2 plays the picture is as without a room, with camera 2's own grade. The frame stays 3840 by 2160. |
| 2026-12-10 | The raw package's edit files said 3840 by 2160 with a room on, while the files in it are the camera's. | They have the camera's frame size, as without a room. The room folder beside them is what rebuilds the picture. |
| 2026-12-10 | A room whose picture could not be read played without it and nothing was said. | It counts as gone: the tab says so. |
| 2026-12-10 | An export started right after a room went on could leave it out, and opening the media again (a cleaned voice, a part found) could drop it. | Export, Save to media and the finished package wait for the room, and the media is always replaced with the room kept. |
| 2026-12-10 | A room just made took its light from wherever the playhead had moved while it was made, and closing the take did not stop a make. | It is lit from the moment it was made from. Closing the take stops the make before any room is asked of KIE. |
| 2026-12-10 | Checking what a batch save leaves out made every take's 4K room ready first, and the KIE key was deleted before the new one was saved. | The check reads only the timing. The key is changed in place, so a failed save keeps the old one. `--room-check` refuses a folder with an earlier run's choices. |
| 2026-12-10 | Filling the whole camera box left a light, soft band along every faded edge of the camera, worst at the bottom, since the edges faded into a fill with no person. | Only the strips the camera doesn't cover are filled. Under the camera the room keeps the frame it was made around; with the same shape nothing is filled at all. With no camera picture, the whole box is filled. |
| 2026-12-10 | Before a room was on, blurs were drawn on the frame sent to KIE as if the camera filled the picture, so on a take framed vertical or horizontal, or in Background, they missed what they hid. | Each blur is moved onto the camera as the layout places it at that moment, and cut off where it leaves the camera. With a room on, in Camera or Overlay, they are already on the camera's own picture. |
| 2026-12-10 | Ariel saw his sleeve fade into a fake arm and a fake hand under his frame: the AI carried his arms on below the frame before its desk started. | The desk is pulled up to the frame's bottom edge, full width, which is now a hard line, so whatever the camera cut off is cut off by the desk. The room is not evened toward the frame along the bottom. |
| 2026-12-10 | Ariel saw the mic cut at the desk edge: below the frame it jumped sideways and its knob was cut. | KIE is now told the desk's far edge is the frame's bottom edge and the mic continues to its arm on the desk. The part right below the frame is lined up with the real picture at the edge, easing back to the AI's own picture lower down. |
| 2026-12-10 | The mic still jogged at the desk edge: the AI (`nano-banana-2-1`, no mask) redrew the frame, and its mic below followed its own redraw. Ariel's first prototype, made with Nano Banana 3 and a mask, never touched his frame, and the mic ran straight onto its arm. | Rooms are made with Nano Banana 3 and a mask on KIE, so your frame is never redrawn and the mic carries on onto the desk, as in the first prototype. The border around the frame is flat gray again: with the mask it worked, and the blurred edges made the AI draw a fake arm in one test. A real call kept the frame within about 1 level, with the desk starting right at its bottom edge. |
| 2026-12-11 | Ariel wanted a laptop, a notebook and a pen on the desk, and the same room for every take, whatever the angle. Making it again from the whole saved room, KIE pasted the old room's walls and daylight around a take shot elsewhere at night: walls missed the real ones and a box showed round the frame. A fresh room for that take had no box. | The default room has an open laptop, a notebook and a pen on the desk. Make it again sends only the saved room's desk (everything below the frame), so the desk, its wood and what is on it stay the same, and the walls carry on from the take's own picture and light. Tested on the 8 Dec and 10 Dec takes: same desk and things in the same spots, no box. |
| 2026-12-11 | Ariel: every room should be expanded with one button, Expand the Room, and a saved room (the setting) should be used as the reference and matched to his framing, automatically. Making a room took words, size, Make, Use this one, a name and Save, and a misfit room asked in an alert. | One button, Expand the Room, makes the room and puts it on: the first version is saved at once, Other version gives the second. Words and size moved under Options. Saved rooms are Settings: a click puts one on free if it fits, or makes it again for this take from its desk with no alert ("Use it anyway" is gone). A room made again is saved with `from` and kept off the tiles, and is reused, free, the next time that setting is clicked on a take it fits. |

## Known limits

- A room costs about 9 cents, up to 18 if a picture has to be made again.
- One still of you, with your blurs on it, and the room's words go to KIE. When a setting is made again for a take, two pictures go: this frame and the setting's desk.
- The picture is 3840 by 2160 while a room is on.
- Blurs on a take framed horizontal or vertical move, and the app says so.
- The room is a still picture. Rooms are 16:9, with one camera and no part of a take with another room.
- Camera 2 plays without the room.
- In a stretch with Fix Stretched Picture, blurs may sit slightly off inside a room, since the camera there has its true shape.
- Arms that swing past the edge of your frame disappear at that edge.
- Lining up under the frame only fixes an AI redraw of your frame that drifted a few pixels. When the AI keeps your frame exactly but draws the mic below it in another place, it is not moved.

## Code

- `Sources/Document/Room.swift`: the room and the take's room.
- `Render`: `RoomCanvas.swift` (the picture sent and its mask, lining up, the desk line, pulling the desk up to the frame, the light, healing the edge), `Rooms.swift` (the saved rooms), `RoomLook.swift` (the room made ready for a take), and the room path in `SceneCompositor`.
- `Assist`: `KIE.swift`, the KIE client.
- `App`: `RoomMaker.swift`, `EditorModel+Room.swift` and `RoomPanel.swift`, and `RoomCheck.swift`, `--room-check`, which makes a real room from a take (see `docs/ARCHITECTURE.md`).
- `Interop`: `RawPackage.swift` copies the room folder.
