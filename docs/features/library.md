# Library

Everything you filmed, in one place: all footage, B-roll, finished videos and photos.

## Rules

- Footage copies, describes and keeps the clips. The Library only runs the `footage` command. It never reads Footage's database or settings. What Footage's own page does can be done here too, and that page stays.
- Moving or deleting takes a click and then a click on the question. The question says what happens to which clips, and where they go. No key answers it, and no agent can ask it. Footage refuses both without `--confirmed`.
- Takes are never moved, changed or deleted from here. They open in the editor.
- Everything that is deleted goes to the macOS Trash.
- Every clip Footage lists is in the grid, and the counts are the length of that list.
- A clip plays from its file. If the drive is out, it plays the small preview on this Mac. With neither, its picture shows and says which drive to plug in.
- The line at the bottom says everything still opens from previews only when every clip has something that plays.
- Search looks in titles, tags and what was said. A clip found by its words opens at that moment.
- With no Footage, the Library has your own takes and finished videos. That is not an error. An older Footage shows what it can. If Footage is slow or fails, what was there stays and a line says what happened.
- Pictures are read off the main thread and kept, and only for the cards on screen.
- A card that is plugged in opens the app on the Library, with one line: which card, how many new clips, what is happening. Never while recording: it waits, and shows after the take. A take that is open or a script being written is not replaced: the line shows over it, with Show Library.
- Nothing on a card is imported or deleted from the choosing card until its button is clicked.
- Finished videos are the exports the app already lists on each take. Raw packages are not videos, so they are not there.

## How to

1. Choose Library in the File menu, press `Cmd+L`, or click the film at the top of the window.
2. Click a clip to play it. Click a line of what was said to jump there, and right-click one to correct it.
3. Click the title or summary to change it. Sections, tags, status and idea are beside the picture. `Cmd`-click several clips to change them together.
4. To move, archive or delete, right-click a clip or open Change on its page.
5. Click the drive at the bottom of the list for every drive and card.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-15 | Clips were in Footage's page in a browser, and takes in the app. | The Library, with the same clips, changes and questions as the page (ARI-634). |
| 2026-12-15 | What was said beside the details made the page wider than a small window. | It sits under the picture. |
| 2026-12-15 | Plugging in a card opened the browser. | Footage opens `freethecam://library?plugged=<card>`. Without Free the Cam, the old page still opens. |

## Code

`FootageRoom` (in `Interop`) is every question and change sent to Footage, behind `FootageAsking`, so tests use a made-up one. `LibrarySearch` finds clips and moments. `Sources/App/Rooms/` has the rest: `LibraryModel` is what is shown and done, `Confirming` the only place that makes a `PersonConfirmed`, without which nothing can be moved or deleted. `LibraryRoom` is one room on its own, for a sidebar. `LibraryLayer` is the list of rooms until the sidebar has them.
