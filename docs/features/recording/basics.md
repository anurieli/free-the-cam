# Basic controls

Record, pause, stop, mute, throw away.

## Rules

- One key for each thing, and it works without clicking anywhere first.
- The picture is recorded at the camera's own size. Nothing is scaled.
- Auto uses the biggest picture that works. It goes to a smaller one only when nothing arrives, and says so.
- The camera and mic are on during a take, or after someone turns them on. Otherwise they are off. They go off after a take, in the editor, when the window is hidden, when the Mac sleeps, and after 2 minutes without a click or key. Follow Voice stops only the last of these.
- Pressing Record with the camera off turns it on, and starts when picture and sound arrive.
- Mirror flips a camera's picture for new takes. It only says so in the take's edit.
- A pause leaves no gap: one take is one video.
- Mute writes silence, so sound and picture stay together.
- Restart and Cancel sit right above the record button, and only show while recording. What they throw away goes to the Trash and can be put back.
- Nobody waits for a take to be copied before recording the next one.
- Second camera: in Picture, choose another camera than the first. None is the default, it is remembered, and the same camera can't be both. It films at its own best size, with no sound, and is only for takes, not when the camera records to its own card. Both cameras go off when the first one does.
- Its file is saved beside the take and added as camera 2. Nothing switches by itself: see [Two camera angles](../editing/angles.md). It works for new takes, for continued parts and for parts recorded over.
- A small live picture of it shows in the corner while you record. It isn't recorded.
- If the second camera fails (unplugged, no picture, no room), a short message says so, the take goes on, and what it filmed is kept.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | Keys the app does not use made a beep. | They are silent. |
| 2026-12-07 | A bad start had to be stopped, found in the list and trashed. | Restart and Cancel recording. |
| 2026-12-07 | Recording and trashing waited for the last take to be copied. | Copying happens in the background. Trashing a take stops it. |
| 2026-12-07 | With an Osmo Pocket 3, Auto picked 4K at 60, which gave no picture. It sends that as H.264, and macOS dropped every frame. | 4K above 30 is left out for it, so Auto is 4K at 30. |
| 2026-12-07 | A black picture gave no clue whether frames arrived. | A message, Copy Camera Details and `camera.log`. |
| 2026-12-07 | Only the size could be picked, and a missing picture gave no way on. | Camera settings with size, speed and type, Reconnect, and Auto goes down a size when nothing arrives. Every combination can be picked by hand, also ones Auto avoids. |
| 2026-12-07 | The camera and mic ran the whole time the app was open, also while editing, and used battery. | They are off unless you record or turn them on. |
| 2026-12-08 | Two cameras filmed one take, and the second one's file had to be lined up by sound afterwards. | A second camera can record at the same time, on the same clock, so its place is known exactly. With None, recording is as before. |
| 2026-12-07 | ProRes made a 17 minute take 35 GB, and nothing said the setting was why. | Someone on ProRes is asked once whether to switch to HEVC. The setting never changes by itself. |

## Code

`Capture` records. `AppModel` decides what the keys do. The buttons are `ControlBar` in `ContentView.swift`.
