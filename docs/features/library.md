# Library

Everything you filmed, in one place: all footage, B-roll, finished videos and photos.

## Rules

- Footage copies, describes and keeps the clips. The Library only runs the `footage` command. It never reads Footage's database or settings. What Footage's own page does can be done here too, and that page stays.
- Moving or deleting takes a click and then a click on the question. The question says what happens to which clips, and where they go. No key answers it, and no agent can ask it. Footage refuses both without `--confirmed`.
- Takes are never moved, changed or deleted from here. They open in the editor.
- Everything that is deleted goes to the macOS Trash.
- The title and the description look like boxes to type in. Return, or a click somewhere else, saves.
- Describe Again asks Claude for one clip at a time, and other changes can go on. What was typed by hand stays. If Claude doesn't answer, the old words stay and a line says so.
- What the AI does with footage by itself is set in Settings, AI, Footage. See [AI instructions](editing/ai-instructions.md).
- Every clip Footage lists is in the grid, and the counts are the length of that list.
- A clip plays from its file. If the drive is out, it plays the small preview on this Mac. With neither, its picture shows and says which drive to plug in.
- The Library is rooms in the sidebar: All footage, B-roll, Finished videos and Photos, each with its count. B-roll and Photos come from Footage, so without it they have no row.
- Opening a take, starting a recording or importing leaves the Library, and what played there stops. The camera rests while you are in it, and only a click or `R` brings it back.
- The drive line at the bottom of the sidebar says everything still opens from previews only when every clip has something that plays.
- Search looks in titles, tags and what was said. A clip found by its words opens at that moment.
- With no Footage, the Library has your own takes and finished videos. That is not an error. An older Footage shows what it can. If Footage is slow or fails, what was there stays and a line says what happened.
- Pictures are read off the main thread and kept, and only for the cards on screen.
- A card that is plugged in opens the app on the Library, with one line: which card, how many new clips, what is happening. Never while recording: it waits, and shows after the take. A take that is open or a script being written is not replaced: the line shows over it, with Show Library.
- Nothing on a card is imported or deleted from the choosing card until its button is clicked.
- A clip Claude made with AI is in B-roll with the rest, marked Made by AI, with the words it was made from and its job. It belongs to the job, so it can't be edited, moved or deleted from here.
- Used in is kept by Footage, in the clip's own note. The app only says which take uses a clip and when it stops. Nothing else in the note changes.
- The [Cutting room's panel](editing/layers.md) shows this same list. There is no second one.
- Finished videos are the exports the app already lists on each take. Raw packages are not videos, so they are not there.

## How to

1. Choose Library in the File menu, press `Cmd+L`, or click All footage on the left.
2. Click a clip to play it. Click a line of what was said to jump there, and right-click one to correct it.
3. Type in Title or Description to change it. The round arrow has Claude write them again, and the gear opens what Claude is told. Sections, tags, status and idea are beside the picture. `Cmd`-click several clips to change them together.
4. To move, archive or delete, right-click a clip or open Change on its page.
5. Click the drive at the bottom of the sidebar for every drive and card.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-15 | Clips were in Footage's page in a browser, and takes in the app. | The Library, with the same clips, changes and questions as the page (ARI-634). |
| 2026-12-15 | What was said beside the details made the page wider than a small window. | It sits under the picture. |
| 2026-12-15 | Plugging in a card opened the browser. | Footage opens `freethecam://library?plugged=<card>`. Without OpenCam, the old page still opens. |
| 2026-12-15 | The Library had its own list of rooms over the window, opened with a film button. The new look has a sidebar for that. | Its rooms are rows in the sidebar, with the drive line at the bottom. The film button and the second list are gone. |
| 2026-12-15 | Used in was always empty, so Not used yet showed everything. | The editor tells Footage, with `footage used`. |
| 2026-12-15 | Ariel: "make it so I can edit the title, the text of the description". They could be edited, but were plain text with no sign of it. | Each is a box with its name above it, and Edit Title and Description is in the right-click menu (ARI-653). |
| 2026-12-15 | New instructions only counted for new clips, so there was no way to try them. | Describe Again with Claude, for a clip or several (ARI-653). |
| 2026-12-16 | Ariel: "The whole point is that they have access to footage". The app was public and Footage was not, so nobody else had a Library of their camera's clips. | Footage is in this repository, in `Footage/`, and the setup script installs it. When it is missing, Settings, AI, Footage links to how to get it. |
| 2026-12-16 | Footage always deleted a clip from the card once its copy checked out. That suits someone who asked for it, not someone trying it for the first time. | `clear_cards` in Footage's settings, off at first. |

## Code

`FootageRoom` (in `Interop`) is every question and change sent to Footage, behind `FootageAsking`, so tests use a made-up one. `LibrarySearch` finds clips and moments. `Sources/App/Rooms/` has the rest: `LibraryModel` is what is shown and done, `Confirming` the only place that makes a `PersonConfirmed`, without which nothing can be moved or deleted. `LibraryRoom` is the room on screen. The rooms are cases of `AppRoom` in `Sidebar.swift`, and `AppModel.room` tells `LibraryModel` which one is open, or that it was left. `AppModel+Covers.swift` and `MadeClips.swift`: what the editor needs from it, and the clips jobs made.
