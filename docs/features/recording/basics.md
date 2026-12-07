# Basic controls

Record, pause, stop, mute, throw away.

## Rules

- One key for each thing, and it works without clicking anywhere first.
- The picture is recorded at the camera's own size. Nothing is scaled.
- Auto uses the biggest picture that works. It goes to a smaller one only when nothing arrives, and says so.
- A pause leaves no gap: one take is one video.
- Mute writes silence, so sound and picture stay together.
- Restart and Cancel sit right above the record button, and only show while recording. What they throw away goes to the Trash and can be put back.
- Nobody waits for a take to be copied before recording the next one.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-06 | Keys the app does not use made a beep. | They are silent. |
| 2026-12-07 | A bad start had to be stopped, found in the list and trashed. | Restart and Cancel recording. |
| 2026-12-07 | Recording and trashing waited for the last take to be copied. | Copying happens in the background. Trashing a take stops it. |
| 2026-12-07 | With an Osmo Pocket 3, Auto picked 4K at 60, which gave no picture. It sends that as H.264, and macOS dropped every frame. | 4K above 30 is left out for it, so Auto is 4K at 30. |
| 2026-12-07 | A black picture gave no clue whether frames arrived. | A message, Copy Camera Details and `camera.log`. |
| 2026-12-07 | Only the size could be picked, and a missing picture gave no way on. | Camera settings with size, speed and type, Reconnect, and Auto goes down a size when nothing arrives. Every combination can be picked by hand, also ones Auto avoids. |

## Code

`Capture` records. `AppModel` decides what the keys do. The buttons are `ControlBar` in `ContentView.swift`.
