# Layers

Everything laid over a take: zooms, captions, B-roll, pictures, graphics and sounds. Claude adds them, and each stays its own piece, so the person can move, trim, change or delete one without making the video again.

## Rules

- There are six kinds, each with its own row under the timeline and its own color. A row with nothing in it doesn't show. It isn't a free multitrack: no rows to add, name or stack.
- A layer shows in four places: a chip in the words, a bar under the timeline, an outline on the picture, and its panel. Selecting it in one selects it in all, solid in its color.
- Chips never make the words hard to read. When there are many, they are dots, and only the selected one is written out. The words it covers are underlined.
- Dragging a bar moves it, and dragging an end trims it. One drag is one Undo. Trimming the start of B-roll keeps the same moment showing.
- On the picture, drag to move and drag a corner to resize. The shape stays. With a zoom selected, dragging the picture chooses what it's on.
- The panel is beside the words on a vertical take and beside the picture on a horizontal one. It has only what that kind can change.
- What's inside a graphic was made by Claude, and the app says so: to change it, ask Claude, which makes that one clip again.
- A caption has its words beside its clip. Once its words or style are changed, the clip is out of date, and the app writes the words itself in a plain version of the style.
- Layers are listed by who added them, in Items and in the panel. Take back all removes everything one job added, in one Undo. Cuts, and what anyone else added, stay.
- Layers follow the recording, as notes and masks do: a cut hides the part it covers, and moving, copying, inserting and recording over carry them along.
- The preview and the export are drawn by the same code.
- A file that isn't there shows as Missing, with the reason and what to do. Export stops and says which layer it is. It never puts a small preview copy in a video.
- B-roll holds the library clip's id, never a path or a copy.
- B-roll lies over a whole sentence, and the voice goes on underneath. **B-roll**, above the words, opens the library beside them: the same list as the Library, with search, sections and Not used yet, and In this video for what is there already. In a small window it takes the words' place until it's closed.
- The panel says what the next clip will cover before anything is clicked: the words that are selected, the B-roll that is selected (then it's swapped), or the sentence at the playhead. A part that was cut or added can't be covered.
- Dragging a clip onto the words marks the sentence it would cover. Nothing else that is dragged there is taken.
- One sentence has one clip over the same seconds: another takes its place. A clip that is shorter than the sentence covers its first part, and the app says so. It never loops or slows down.
- A clip that was found by its words starts at the moment they were said.
- The panel plays from the small preview when the drive is out. An export wants the original, and names the drive before it starts.
- Laying a clip over a take adds the take to the clip's Used in. When the last one goes, or the take is trashed, it's taken off. If Footage is too old for that, or isn't there, the layer works all the same.
- **Nothing fits? Make one** comes after the person's own footage, never before it. It shows the likely cost before the click, and that the person's KIE credits pay it. It starts a [job](../jobs.md), so it's off until Let Claude work in the background is on. With no KIE key it says where to set one.
- A clip made with AI always says Made by AI, in the panel and in the Library. Make Another makes a new one in the same place, and the old one stays in the Library.

## How to

1. Ask Claude for what you want over your take, for example captions and a few zooms. It needs Let agents edit directly, in Settings, AI, Overlays.
2. Click a chip in the words, or a bar under the timeline. Its settings open in the panel.
3. Drag the bar to move it, or an end to trim it. Pause where it shows to drag it on the picture.
4. Delete removes it. Right-click for Duplicate.
5. To take back everything Claude added, open Items, find the list it added, and click Take back all.
6. To cover a sentence, click B-roll above the words, then drag a clip onto the sentence. Or click a word, then Cover.
7. To put another clip there, select it and click Swap Clip.
8. If nothing fits, click Nothing fits? Make one, say what it should show, and check the cost.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-15 | Claude's overlays came back as one finished video. Moving one caption meant asking again and making all of it again. | Layers: each piece is its own, drawn by the app over the take. |
| 2026-12-15 | It wasn't known if a clip made in HyperFrames could be laid over a take without a dark or bright edge. | Tried first: ProRes 4444 and HEVC with alpha both come out clean in the preview and the export. |
| 2026-12-15 | Older versions of the app drop what they don't know when they save a take. | Layers are also in a file beside the take. If an older version dropped them, they come back. |
| 2026-12-15 | Ten chips in a paragraph made it unreadable. | Dots, with the selected one written out. |
| 2026-12-15 | A caption is a clip, so fixing a word meant making the clip again. | The app writes the words itself once they differ from the clip's. It is plainer than Claude's, and the how to says so. |
| 2026-12-15 | A missing original could have been filled in by the small preview without anyone noticing. | Export opens the originals first, and stops if one is missing. |
| 2026-12-15 | Covering a sentence meant finding the clip in Finder and handing Claude its path. | The library beside the words. The take holds the clip's id, so a clip that is moved is still found. |
| 2026-12-15 | Nobody could see which clips were already in a video. | In this video, Not used yet, and Used in, which Footage keeps in the clip's own note. |
| 2026-12-15 | A made clip could cost money by surprise, or be taken for real footage. | The cost before the click, the job's limit checked by the app and not by Claude, and Made by AI wherever it shows. |

## Not yet

- A part that was inserted or recorded over has no words of its own to drop a clip on.
- A drop covers one sentence. For more, select the words first and click Cover, or drag the clip's end.
- A voice-only export has no sound layers.

## Code

`Layer.swift` and `LayerRuns.swift` in `Document`, `Layers.swift` in `Editing`, `LayerMedia.swift`, `LayerTracks.swift` and `LayerDrawing.swift` in `Render`, `AgentLayers.swift` in `Agents`. In the app: `EditorModel+Layers.swift`, `LayerStrip.swift`, `LayerChips.swift`, `LayerOnPicture.swift`, `LayerPanel.swift` and `LayerLook.swift`.

B-roll: `Cover.swift` in `Editing` is a clip laid over a sentence. In the app, `EditorModel+Broll.swift` decides what it covers, `FootagePanel.swift` is the panel and what a job that makes a clip is asked, and the drop is in `TranscriptView.swift`. `AppModel+Covers.swift` gives layers their files and keeps Used in, and `MadeClips.swift` reads the jobs' clips. Tests: `CoverTests`, `LibraryCoverTests`, `BrollEditorTests`.

Tests of layers: `LayerTests`, `LayerRenderTests`, `LayerEditorTests`, `AgentTests.testLayers`, and `LayerSpeedTests`, which prints numbers when `LAYER_SPEED` is set.
