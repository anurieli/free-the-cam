# Captions

The one page for everything about captions: what each part does, how to use it, and where it is in the code. It is written so each section can be lifted, as it is, into a guided tour or first-run tutorial. Every item has a **What it is**, a **How to** in steps, and **Good to know**. The full rules and the reasons are in [Layers](layers.md), which has the Decisions.

A caption is a layer like any other: its own piece over the take, which can be moved, trimmed, changed or deleted without making the video again. Nothing here ever changes a recording.

## Add captions

**What it is:** captions for the whole video, one word at a time or in rows of one word each, five at most.

**How to:**
1. Open the Overlays tab.
2. Pick Show, Size, Style and Place.
3. Click Add Captions. To give them all another look, pick again and click Change All.

**Good to know:** a word shows when it is said, from the transcript, also after cuts. Without a transcript the words share the time by their length. Claude can add them too, if you ask.

## Style and size

**What it is:** five styles (Editorial, Magazine, Soft pill, Warm serif, Fun) in three sizes (Small, Medium, Large). Sizes are shares of the picture's shorter side, so they look alike in a wide and a tall video.

**How to:** pick one in the Overlays tab for all of them, or click a caption and change it in its panel for one.

**Good to know:** a word that is too wide gets smaller and is never broken. A caption from before 1.91 in an older style stays as it was.

## Words that matter

**What it is:** the larger words in the style's accent: starred ones, numbers, and a short list of power words.

**How to:** click a caption and put stars around a word, like `*this*`.

## Colors

**What it is:** your own two colors for any style: most words, and the words that matter.

**How to:** click the box beside Most words or Words that matter, in the Overlays tab for all captions or in a caption's panel for one. Reset to Style Colors goes back.

**Good to know:** a picked color stays when the style changes. On a pill, the second color is the pill's.

## Place

**What it is:** where captions sit. Smart is first: it keeps them off your face, under the lowest chin, or beside the head, and off smaller pictures, clips and graphics.

**How to:**
1. Pick another Place and click Change All, or
2. Drag one caption on the picture. Right-click it and click Put All Captions Here to give every caption that place. Place, in the same menu, moves only that one.

**Good to know:** a caption stays in one place for as long as it shows. Where a clip or picture covers the person, or no face is found, captions go to the bottom.

## Split a caption

**What it is:** cut one caption into two, so each part can be moved, trimmed, ordered or deleted alone.

**How to:**
1. Right-click the caption, on the picture, its bar or its chip. Or open Split in its panel.
2. Pick Split at Playhead to cut where you paused, between two words. Or pick Split Before and then the word, to cut before it.
3. Each part is a caption of its own. Right-click a part and click Delete to remove it.

**Good to know:** the parts keep the look, the place and who added it. The second part comes in at once, as a continuation. A starred word that is cut stays starred in both parts. A caption shorter than 0.2 seconds is not split. Undo joins them again.

## Delete a word

**What it is:** take one wrong or unwanted word out of a caption and keep the rest.

**How to:** right-click the caption, pick Delete Word, then the word. Or open Split in its panel.

**Good to know:** the time never changes. The last word of a caption can't be taken out this way: delete the caption instead.

## Put a picture over or under a caption

**What it is:** B-roll, pictures, graphics and captions share one stack. Order decides which is on top.

**How to:**
1. Right-click the picture, or open Order in its panel.
2. Pick Bring Forward or Send Backward to pass the next layer that shows at the same time. Pick Bring to Front or Send to Back to go all the way.
3. To put a caption over a picture, do the same on the caption.

**Good to know:** the preview and the export draw them the same way. Zooms stay under everything and a transition over everything. A layer that was never ordered goes by its kind: B-roll, picture, graphic, caption. New B-roll and pictures go under the captions.

## Take it back

Undo (Cmd Z) takes back a split, a deleted word, a color or an order change. Items, Take back all removes everything Claude added. No recording is ever touched.

## In the code

- Split and delete word: `CaptionSplit.swift` in `Document`, `CaptionTimes.swift` in `Render`, `EditorModel+Order.swift` and the menus in `LayerOnPicture.swift`, `LayerChips.swift` and `LayerPanel.swift`.
- Order: `Layer.z` and `LayerDepth.swift` in `Document`, `LayerOrder.swift` in `Editing`, `LayerTracks.swift` in `Render`.
- Place: `CaptionPlace.swift`, `FaceFinder.swift`, `CaptionMaker.swift`.
- Tests: `CaptionSplitTests`, `LayerOrderTests`, `CaptionPlaceTests`, `CaptionMakerTests`.
- In the app: the How to card has Split a caption and Order layers (`HelpCatalog.swift`).
