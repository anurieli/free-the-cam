# Screen sharing

Show your screen while you talk. Everything about the shared screen is here, also what you can change afterwards in the editor.

## Rules

- A screen can be added, changed or removed at any time, also while recording.
- In a horizontal or camera-shaped frame the floating box takes the shape of what is shared.
- In a vertical frame the camera and screen each fill a full-width panel. The screen starts at the shared window’s aspect ratio, within the range of the divider. Resize crops the image to fill the new panel without stretching it. Double-click either panel to drag its contents, keeping the panel filled.
- The screen is recorded at every pixel it has, as its own video, and a new size gets its own file.
- The X on the picture removes it. Right-click has the rest.
- The layout is data. The Screen row in the editor changes when and how the screen shows, after recording.

## How to

1. Hover over the picture and click Add screen. When a screen is selected, the Screen menu holds the layout, change, remove and Fill controls. Frame stays at the right of the shared hover bar.
2. Press `2` to show it over you, `3` to put you over it, or `1` for just you.
3. In a vertical frame, choose Screen above me or Me above screen. Drag the shared edge up or down to resize both panels. Drag either panel across the divider to swap their positions. Double-click either panel, then drag its contents to choose what shows. Click outside the panel to finish. Right-click and choose Reset Size to return to the starting sizes and centers. In other frames, drag the floating rectangle to move it, or a corner to resize it.
4. Click the X on it to remove it. You can do all of this while recording.
5. After recording, open the take and use the Screen row of the timeline to change when and how it shows.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-17 | The separate camera and screen rows reduced the picture area. | Screen and Frame live in the single camera hover bar. |
| 2026-12-06 | There was no way to show a screen. | Screen over me, and Me over screen, on keys 1 to 3. |
| 2026-12-07 | A thin window sat in a full-size box with black around it, and was not sharp. | The box takes the window's shape, and the recording has every pixel. Fill covers the whole picture. |
| 2026-12-07 | A screen could not be taken away while recording. | The X, the right-click menu, and Change screen. |
| 2026-12-07 | A window that was resized lost quality. | Each size is a file of its own. |
| 2026-12-07 | A layout picked by mistake could not be fixed. | The Screen row. |
| 2026-12-17 | Ariel wanted vertical screen sharing to fill the edges, with the full desktop above or below his face, a draggable divider and a way to choose the center of a crop. | New vertical layouts use two edge-to-edge panels. Drag the divider to resize, either panel to swap, or double-click a panel to reframe its contents. The original recordings are kept and existing saved layouts still play as before. |

## Code

`ScreenCapture` and `ScreenWriter` record. `SceneModel` holds the layout. `SceneCompositor` draws it. The Screen row is in `EditTimeline`.
