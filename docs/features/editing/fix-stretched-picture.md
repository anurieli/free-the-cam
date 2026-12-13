# Fix Stretched Picture

Another app switched the camera to a different shape while you were recording. The file kept its first size and stretched the new frames to fill it, so faces look too tall. The recording can't change, so the fix is a note about what shape the frames really had.

## Rules

- It is in the right-click menu of the picture, of the Picture row, and of a part on the timeline, never in the take's menu in the list: Fix Stretched Picture, then From Here On: Wide (16:9), From Here On: 4:3, or Remove the Fix. It only shows when the take has a camera's picture.
- "Here" is the playhead for the picture and the Picture row, and the spot that was clicked for a part on the timeline.
- Times are kept in the recording file's own time, not the edited video's time. Cuts, added parts, moved parts and several recordings in one take don't move it.
- It runs from there to the end of that recording's file. Each recording has at most one fix. Picking again at another place replaces it.
- If the camera's frames jump (more than 0.4 seconds with no frame) within 10 seconds of the spot, the fix starts at the first frame after the jump, where the camera switched. Reading when the frames are happens in the background, once for each file, so the editor never waits for it.
- The frames are made the true shape first, before anything else frames the picture. A 4:3 file holding 16:9 frames loses a quarter of its height. After that the picture is a camera of that shape: it fills the frame with no black bars, centered, cut off at the sides or the top if it has to be. Zoom, position, a screen share, color and blurs work on it as on any camera.
- The picture while editing, stills, thumbnails of the finished picture and exports all go through the same drawing, so they agree.
- Frames before the fix are not touched. If nothing else is drawn on the picture, they aren't drawn at all, and play exactly as the file holds them. The change is one undo step.
- Another camera's file, from Replace Picture or Second Camera, is not changed by it. The picture for Color and the small preview of each part on the timeline still show the frame as it was filmed.
- A fix with a shape that isn't above zero is ignored. A shape the same as the file's own changes nothing.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-08 | A camera switched from 4:3 to 16:9 in the middle of a recording, and the file stretched the rest to its first size. | Fix Stretched Picture says what shape the frames had from one moment on, and they are drawn that shape and fill the frame. Times are in the file's own time. |
| 2026-12-13 | In the take's menu it looked like a button that did nothing, and it is a rare repair. | Only on the picture in the editor. |
| 2026-12-08 | Picking the spot by hand is off by a few frames. | It snaps to the first frame after a gap in the frames, if one is within 10 seconds. |

## Code

`Timeline.shapes` and `Timeline.ShapeFix` save it. `EditMedia.build` turns it into `ShapeRun`s, one for each stretch of a file that plays, and `SceneCompositor.unstretched` does the drawing. `EditMedia.frameTimes` reads the frames, and `Timeline.gaps` and `Timeline.snapped` pick the start. `EditorModel+Shape` and `ShapeMenu` are the menu.
