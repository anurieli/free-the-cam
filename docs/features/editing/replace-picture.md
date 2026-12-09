# Replace the picture

Record here for the script, the mic and the marks. Let a better camera film it too, then use the camera's own file as the picture.

## Rules

- It is in the take's menu, the Timeline menu, and the right-click menu of Picture.
- Camera files from the time of the take are suggested, from Footage or a plugged-in card. Any other file can be picked.
- It is lined up by sound, so the camera's own sound has to be on. If nothing matches, it says so and changes nothing.
- A take that was paused is lined up one part at a time, because the camera may have kept running. Every part has its own place in the camera's file, and what was filmed during a pause isn't used.
- Each part says Matched, Check this one, or No match. A part with no match keeps the old picture.
- A paused take that an older version lined up as one part says it is out of sync, and Line Up Again fixes it with the file it has.
- Before anything changes, you see both pictures side by side at the same moment, and can move the camera's a frame at a time, for one part or all.
- The camera's picture shows wherever it has one: the first recording, what was added, and what was recorded over. Anywhere else, the old picture shows.
- One file can go with several takes, and one take can have several files.
- The mic recorded here stays the sound, unless the camera's is chosen.
- Cuts, scraps, words, stars and marks keep their times. Blurs do too, but the new picture may be framed differently, so it says to check them.
- The finished video is the size of the camera's picture.
- The camera's file is copied into the project. Undo and Use Original Picture bring the old picture back.

## How to

1. Right-click the take and choose Replace Picture with Camera File.
2. Pick the camera's video. It is lined up with the mic recorded here by sound, part by part if you paused.
3. Each part says Matched, Check this one, or No match. Look at the two pictures side by side, and move the camera's picture a frame at a time if needed.
4. Click Use This Picture. Your cuts stay. Undo, or Use Original Picture, brings the old picture back.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Over USB, a camera sends less than it can record on its card. | The card's file can take the place of the picture. |
| 2026-12-07 | Clocks in cameras are off by seconds or minutes. | Time only suggests a file. Sound lines it up. |
| 2026-12-07 | With pauses in a take, only the part before or after one pause was in sync. | Each part is found by its own sound. |

Two clocks also drift apart, usually by less than a frame in ten minutes. That is not corrected.
| 2026-12-07 | Some cameras send a mirrored picture, and it could not be turned around. | Flip Picture, for the take's camera picture. It's data, so Undo takes it back. Blurs move along. With a screen share they stay where they are, and a message says to check them. |

## Code

`LineUp` finds the match. `LineUpModel` runs the sheet. `LineUp.pieces` does it for each part between pauses. `Timeline.pictures` saves it and `EditMedia.shots` plays it.
