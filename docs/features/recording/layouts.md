# Layouts

You, a second camera and your screen, together in one picture.

## Rules

- Each picture is a card. The ways to lay them out: one alone, Side by Side, Stacked, Speaker (one fills the picture, the rest are small at the bottom right) and Screen Stage (people in a row on top, the screen below). Screen over me and Me over screen are as they were, on keys 1 to 3.
- Right-click a card for its menu, while filming and while recording. The Take menu has the same under Layout. No new button in the window.
- A person's picture fills its place and is cut to fit, keeping the face. A screen is never cut, unless Fill is on.
- Nothing is drawn over or behind a camera's picture. Where no card is, the frame is plain charcoal.
- Side by Side and Stacked start with two cards. The rest are offered as Show.
- A card whose camera or screen is missing leaves no hole: the others take its place.
- The layout is data. Each camera and screen is still recorded whole, as its own video.
- Where camera 2 has a card, you are always camera 1, and the Angle lane has no say.
- A room (Frame expansion) is only around you alone or with the screen over you. It isn't drawn around cards.
- Parts that were moved or copied keep their layout, as it belongs to the recording's own time.

## How to

1. Choose a second camera in Picture, or add your screen.
2. Right-click the picture and choose Side by Side, Stacked, Speaker or Screen Stage. You can change it while recording.
3. To take one away, right-click it and choose Hide. Right-click any other to show it again.
4. After recording, open the take and click a stretch on the Layout row to pick another layout. Drag an end to change when it starts or stops.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-16 | Two cameras could only take turns, and the screen could only float or fill. Calls and guests need both people in one picture. | Cards and arrangements, made so a guest is one more card. |
| 2026-12-16 | Cutting a wide camera to half the picture could cut off the face. | The face is looked for once, when the layout is picked, and kept with the layout. |
| 2026-12-16 | A room behind cards looked like a mistake. | Plain charcoal between the cards, no room. |

## Code

`Cards.swift` in Document has the cards and the sums for where each goes, used by the preview, the editor, the export and the small drawings. `LayoutChoices` makes the menus. `SceneCompositor` draws. `SceneModel` holds the live one, `EditorModel.lay` changes a recorded one. `Faces` finds the face. Camera 2's live picture is `CaptureEngine.secondDisplay`: copies of its frames, so showing it never touches what is recorded. `--selftest layouts <folder>` draws them all.
