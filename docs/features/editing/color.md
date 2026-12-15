# Color

Change how the picture looks. Only the picture changes: while it plays and in every export, never the recording.

## Rules

- The Color tab is on the words panel, next to Transcript and Items. It has no button on the bottom bar. It never covers the picture, at any window size down to 800 by 600.
- The simple path is one click: Color, then a palette. Nothing else is needed.
- Palettes come in a grid, two to a row. Each tile is the person's own frame with that palette on, five swatches under it, and its name. First is None, then the eight built in palettes, then the person's saved, imported and photo palettes, and last "From a photo".
- Clicking a tile applies it at once. Hovering changes nothing. A palette starts at full strength.
- Strength shows when a palette is on. Fix light and color sets the basics from the frame on show. With two cameras, Match camera 2 to camera 1 gives camera 2 the look camera 1 has at the playhead.
- A photo palette: drop a photo on "From a photo", paste one from the tile's right-click menu, or click it to choose one. The photo's colors are kept as a palette. Only a small thumbnail of the photo is kept in memory.
- Everything else is under Advanced, closed at first and remembered: the seven sliders, import and export of a LUT, Save as palette, Whole take or This part, and Reset color.
- Sliders go from -100 to 100. Double-click one to put it back. Moving one changes the picture at once, also while it plays, with no stall and no jump. One drag is one undo step.
- The tiles are made apart from the window, at a small size, kept, and made again only when the playhead has rested. They are left alone while it plays.
- With two cameras, a Camera 1 and Camera 2 pick follows the camera at the playhead, and each camera has its own color.
- A selected part can have its own color, in Advanced under This part. The top of the panel always says what it is for. Its color follows the recording and its time, like angles do, so a moved or copied part keeps it. Choosing a range again replaces what overlaps it. "Own color" shows, with "Use the take's color" to take it off.
- A palette from a file or a photo holds everything set, so picking one starts the sliders again and nothing is applied twice.
- Hold backslash to see the picture without color, let go to see it with. It is never saved. Letting the window lose focus, or the key go up where nobody hears, ends it.
- Everything is saved with the edit and can be undone. Nothing is done when there is no picture.
- Nothing is sent anywhere. Palettes, photos and frames stay on this Mac.

- The order is LUT, then palette, then sliders. Strength is for the LUT and the palette. A LUT that is missing or broken is not used.
- Color is done the way a colorist does it, on the light in the picture and not on the screen's values (only Highlights turned down is done on those, before the rest): balance and exposure first, then contrast around the middle grey on brightness alone, so colors keep their hue, and on the way back the brightest parts roll off softly instead of clipping.
- Highlights turned down brings everything near white down by the same step, so a blown-out lamp or window gets dimmer and stays one soft glow, with no grey patch and no ring. What the camera clipped has no detail in it, and no slider brings that back.
- A palette is a look, like a film stock: how much contrast, which colors get richer and which lean another way, a little cool in the shadows or warm in the lights. Its five swatches show its mood. It is not a tint over the picture.
- Color is only color. No grain, glow, vignette or blur, and it stays one cube per grade, so playing and exporting cost the same as before.
- The camera records 8 bits, so every palette stays gentle enough not to show bands.
- Only the camera is colored, before the layout and the masks. The screen is never colored.
- Imported and saved palettes are copied in and never written over. Faces are changed less than the rest.
- The raw package has ungraded recordings, with `color.json` and a `.cube` for each camera that has color.
- Agents read color with `get_color`. `set_color` needs Let agents edit directly.

## How to

1. Open a take and click Color at the bottom.
2. Click a palette. Use Strength to set how much of it shows.
3. To make a palette from a picture, drop a photo on From a photo.
4. Click Fix light and color for the basics. Open Advanced for sliders and LUT files.
5. Hold `\` to see the picture without color.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-08 | No way to change how the picture looks. | Color, in the right panel. |
| 2026-12-08 | A panel of sliders asks people to know what they want. | Pick by palette, one click. Sliders and files are under Advanced. |
| 2026-12-08 | A dragged slider rebuilding the player would stall or jump. | Only the video composition is replaced, at most 20 times a second, and the drag is kept apart from the edit until it ends. |
| 2026-12-08 | A part's own color must survive moves and copies. | Kept per recording, in that recording's time. |
| 2026-12-08 | Videos that went through the compositor came out a little bright in the middle tones. | It writes frames back in the color space they came in. |
| 2026-12-09 | Palettes pulled the picture toward five colors, so they looked like a flat tint, and contrast was set on each channel apart, which shifted colors. | The engine works like a colorist's: in light, contrast on brightness, skin kept, each palette a film-like look, a soft roll-off in the highlights. Same palettes, same saved files, tried first on a real take. Grain and other texture were left out on purpose: color is only color. |
| 2026-12-11 | The owner shared a reference look to aim for, a cool, quiet room, and Moody blue did not match it. | Moody blue was retuned to it: cool everywhere, the brights too, so white walls go blue-grey; quiet colors; deep blacks; gentle contrast; skin kept warm. Chosen over adding a ninth palette, to keep the panel small. Takes already on Moody blue show the new look. |
| 2026-12-13 | The Color button at the bottom did what the tab at the top already does, and took room from the editing buttons. | The button is gone. Color opens from its tab. |
| 2026-12-15 | A blown-out lamp could not be turned down. Highlights at -100 took pure white from 255 to 244, but the lamp's middle, recorded at 247, to 212: a grey patch in a white rim. Moody blue has Highlights in it, so it drew a yellow-green ring with no slider touched. | Highlights turned down now works on the screen's values, before the rest, where those levels sit close together: 255 goes to 200 and 247 to 192. A first try pressed the lights harder, and the lamp went flat and darker than the wall beside it. Moody blue has a little less Highlights, and near white loses its own color there, so the lamp's yellow edge is gone. Takes already using either look a little different in the brightest parts. Highlights turned up and the other palettes are as before. |

## Code

`EditorModel+Color.swift` has the logic, `ColorPanel.swift` the views. `applyColor` in `EditorModel` swaps the video composition. `Grade` and `Timeline.color` in `Sources/Document` save it. The engine, `GradeTools` and `LUTs`, is in `Render`: `run` is the chain for one color, and each palette's recipe is there too.
