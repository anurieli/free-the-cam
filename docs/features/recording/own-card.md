# Camera records to its own card

Use the script, the mic and the marks here, while the picture is recorded by a camera that isn't plugged in.

## Rules

- It is off until it is picked, at the bottom of the camera menu. Picking a camera turns it off.
- Recording, Record over, Insert and all marks work as always. A one-line reminder says to press record on the camera first. Nothing makes a sound.
- The picture here is for reference only, and says so. It is the Mac's own camera, another one, or none. With none, the take has a black picture.
- Each take made this way says Waiting for camera file until its whole length has the camera's picture. A part recorded into a take counts too.
- When a clip from the time of a waiting take turns up, imported, in Footage or on a card, a message offers to attach it. It opens [Replace the picture](../editing/replace-picture.md), which lines it up by sound and asks before anything changes.
- One clip can go with several takes. One take can need several clips, because cameras split long files.
- Stop Waiting, in the take's menu, keeps the picture it has.
- Exporting before the camera's file is attached asks first.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Recording needed a camera plugged in, also when its card has the better picture. | This mode. |
| 2026-12-07 | Nothing said which takes still needed the camera's file. | A label on the take, and an offer when the file turns up. |

## Code

`CaptureEngine.ownCard` and `StandIn` record. `Edit.waiting` and `Edit.missing` say what is needed. `AppModel.offer` picks the clip.
