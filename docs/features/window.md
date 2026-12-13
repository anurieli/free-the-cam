# The window

Everything fits, at any size.

## Rules

- Nothing is cut off, and no control is hidden, at any size down to 800 by 600. The window can't be made smaller.
- On the editor's bottom bar, Record and Play are the big ones. Every other button, from Cut in to Export, is the same size, with its icon over its name and key. A new button goes in that row (`ButtonRow`) and shares the space by itself. In a small window the row becomes two lines, still all one size.
- The bottom bar holds no button for something that has a tab at the top right.
- When there is less room, in this order: text, buttons and panels shrink, then rows of controls go onto more lines. The picture gives up its room first.
- Only lists and long texts scroll. So do the AI and Notes tabs of Settings.
- Anything that changes many times a second (levels, clocks, the playhead) must not make the window measure itself again: put it in `apart()` or `SteadyText`. Hidden views get no updates.
- Every control has a tooltip, and `?` explains what the mouse is on.
- A newer app in `~/Library/Application Support/Free the Cam/Update` is an update. It must have the same bundle id, a higher version and a whole signature. A Restart now button switches to it, and so does quitting. The old one stays in `Update/Old`. Nothing is downloaded, and nobody is asked: someone has to put it there.
- A first-run tour walks over the window: it dims it, lights the real part and shows a small card with a title, a sentence or two, Back, Next, Skip, "3 of 9" (the number of stops the part of the window on show has) and Learn more. Parts are marked with `.tourStop(area)`, never with fixed positions, and a stop whose part is not on screen is skipped. It is drawn over the window like the How to card, so the hotkeys keep working. While it is open the arrow keys, Return and Esc drive it and no other key reaches the recording commands.
- The recording tour shows once by itself, and the editor tour shows once, the first time a take is opened. People who update get each once too. Skip and finishing count the same, and each tour remembers on its own. It comes before the How to card, never on top of it. It never turns the camera on, starts a recording or changes a take, and it closes if a recording starts. Show Tour and Show Notes Tour are in the Help menu, and Show Tour is on the How to card.
- The words of every stop are in `HelpCatalog.tourStops`, with the entry Learn more opens. They are written for the new Items panel: what is left to check at the top of each kind, Already cut below it, and My cuts next to Show cuts.
- The How to card starts with What you can do: every feature by area, each row a link to its section. It has a search field over names, text and keys. Typing in it never fires a hotkey, and Esc clears it before it closes the card. Settings, General has a How to button.
- Everything about AI is in one tab of Settings, with a list on the left: Connections, About you, Clean up, Fillers and repeats, Scripts, Transcripts, Frame expansion, Overlays, Learning. Every place that uses AI has a button to its own page. Connections is the only place to connect an AI, and shows whether Claude Code, Codex, Ollama and the keys are ready, asked once for the whole app (`AIConnections`), keeping only yes or no. Pickers elsewhere list only what is connected. Each page scrolls on its own.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-13 | On the editor's bottom bar the editing buttons were squeezed to "Cu..." and "Rec...", since all seven got the room of one. Color and Sound repeated the tabs above. | Color and Sound are gone from the bar, and the rest are one size, bigger, in a standard row. |
| 2026-12-10 | The Sound stop opened Items for a take with no voice, since the Sound tab is offered only for one with a voice. | The Sound stop is skipped for a take with no voice of its own. |
| 2026-12-10 | Sound was new and the editor tour did not mention it. | The editor tour has a Sound stop after Color, which opens the Sound tab. The editor tour is now up to 9 stops. |
| 2026-12-08 | Nothing showed a new person what the areas of the window were for, and the How to card only listed keys. | A tour of the recording screen and one of the editor, a short one for notes, a What you can do list and a search in the How to card. |
| 2026-12-08 | An update waited for the app to be closed, with nothing to show for it, and then gave up. Opening the app again brought back the old version. | The app switches by itself, and shows a button. |
| 2026-12-07 | Help had grown to seventeen lists, and AI was spread over several of them. The AI settings were in between the others. | The How to card has five steps, then Recording, Editing, AI and Saving. Settings has an AI tab. |
| 2026-12-07 | In a window of 1180 points, the side panels were cut off, and the take's name disappeared. | `Fit` and `Flow`, and a test of the whole window at six sizes. |
| 2026-12-07 | An old version was open, and nothing showed that. | The title bar shows the version. |
| 2026-12-07 | The window lagged while a take played: the sound level of the hidden recorder made the whole window measure itself 20 times a second. | The level only updates where it shows, and changing parts are set apart. Drawing the window went from 34% of a processor core to 11% while playing, and from 32% to 0% standing still. `SpeedTests` measures it. |
| 2026-12-13 | Ariel: connect Claude, ChatGPT or Ollama in one place at the top, see what is connected, and a list on the left for each AI feature. | The AI tab has a list on the left and a page each. Connections first, and every gear opens its own page. |
| 2026-12-13 | Claude edit in the AI list. | Overlays, with the Claude connection and how Claude makes overlays. |

## Code

`Fit.swift`, with `ButtonRow`. Views read `fit` from the environment: 1 in a big window, 0.6 in the smallest. `testShots` checks the sizes. `apart()` and `SteadyText` are in `MetersView.swift`. `Updater.swift` switches versions. `Tour.swift` has the tour and `.tourStop`. `AISettings.swift` has the AI tab and `AISettingsButton`.
