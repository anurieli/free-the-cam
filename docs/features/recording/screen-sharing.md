# Screen sharing

Show your screen while you talk. Everything about the shared screen is here, also what you can change afterwards in the editor.

## Rules

- A screen can be added, changed or removed at any time, also while recording.
- The box takes the shape of what is shared. No black bars.
- The screen is recorded at every pixel it has, as its own video, and a new size gets its own file.
- The X on the picture removes it. Right-click has the rest.
- The layout is data. The Layout row in the editor changes when and how the screen shows, after recording. More ways to lay it out are in [Layouts](layouts.md).

## How to

1. Click Add screen above the picture and pick a screen, window or app. A window or app is best.
2. Press `2` to show it over you, `3` to put you over it, or `1` for just you.
3. Drag the floating rectangle to move it, or a corner to resize it.
4. Click the X on it to remove it. You can do all of this while recording.
5. After recording, open the take and use the Layout row of the timeline to change when and how it shows.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | There was no way to show a screen. | Screen over me, and Me over screen, on keys 1 to 3. |
| 2026-12-07 | A thin window sat in a full-size box with black around it, and was not sharp. | The box takes the window's shape, and the recording has every pixel. Fill covers the whole picture. |
| 2026-12-07 | A screen could not be taken away while recording. | The X, the right-click menu, and Change screen. |
| 2026-12-07 | A window that was resized lost quality. | Each size is a file of its own. |
| 2026-12-07 | A layout picked by mistake could not be fixed. | The Screen row. |
| 2026-12-16 | The row only knew screens, and two cameras could not share the picture. | It became the Layout row. See [Layouts](layouts.md). |

## Code

`ScreenCapture` and `ScreenWriter` record. `SceneModel` holds the layout. `SceneCompositor` draws it. The Layout row is in `EditTimeline`.
