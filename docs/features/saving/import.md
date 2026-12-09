# Import

Bring in videos filmed somewhere else, and edit them like any take.

## Rules

- Import Video is in the File menu, in the Import menu above the takes, and in the project's menu. Dragging videos or folders into the window does the same.
- With a camera card plugged in, the file picker opens on the card.
- Videos are copied into the project on screen. The originals are only read: never moved, changed or deleted.
- Nothing is encoded again. A MOV is copied as it is, and an MP4 is put in a MOV with the same picture and sound.
- Half a copy is never shown. It becomes a take once it is whole and its size and length have been checked.
- The take gets the file's name and the time it was filmed. With one video, it opens in the editor.
- Import from Footage lists what Footage has, newest first. Footage's files and index are only read. If a drive isn't plugged in, it says which.
- Nothing asks you to import. A clip from a take that's waiting for one is offered for that take instead.

## How to

1. Click Import above your takes and choose Import Video, or drag the files into the window. A camera card is offered first.
2. Each file becomes a take. The original stays where it is.
3. To use a real camera's video in place of the picture you recorded here, right-click the take, choose Replace Picture with Camera File, and pick the video. See [Replace the picture](../editing/replace-picture.md).

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Videos recorded on the camera's own card could not be opened here. | Import, from a card, Footage or anywhere else. |

## Code

`Importer` makes the take. `FootageLibrary` reads Footage's index. `Importing.swift` and `ImportViews.swift` are the rest.
