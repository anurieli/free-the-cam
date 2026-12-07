# Replace the picture

Record here for the script, the mic and the marks. Let a better camera film it too, then use the camera's own file as the picture.

## Rules

- It is in the take's menu, the Timeline menu, and the right-click menu of Picture.
- Camera files from the time of the take are suggested, from Footage or a plugged-in card. Any other file can be picked.
- It is lined up by sound, so the camera's own sound has to be on. If nothing matches, it says so and changes nothing.
- Before anything changes, you see both pictures side by side at the same moment, and can move the camera's a frame at a time.
- The camera's picture shows wherever it has one: the first recording, what was added, and what was recorded over. Anywhere else, the old picture shows.
- One file can go with several takes, and one take can have several files.
- The mic recorded here stays the sound, unless the camera's is chosen.
- Cuts, scraps, words, stars and marks keep their times. Blurs do too, but the new picture may be framed differently, so it says to check them.
- The finished video is the size of the camera's picture.
- The camera's file is copied into the project. Undo and Use Original Picture bring the old picture back.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Over USB, a camera sends less than it can record on its card. | The card's file can take the place of the picture. |
| 2026-12-07 | Clocks in cameras are off by seconds or minutes. | Time only suggests a file. Sound lines it up. |

Two clocks also drift apart, usually by less than a frame in ten minutes. That is not corrected.

## Code

`LineUp` finds the match. `LineUpModel` runs the sheet. `Timeline.pictures` saves it and `EditMedia.shots` plays it.
