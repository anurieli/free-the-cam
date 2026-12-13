# Edit while paused

Date: 2026-12-11. Status: approved by Ariel, 2026-12-11. Linear ARI-495.

## Why

Ariel tidies a take as he records it: small edits along the way, so the full editor later has less to do. Today he can mark and cut on the recording bar, but he cannot watch back what he said, split, trim, see a scrapped part again or bring it back without ending the take (`E`). He wants all of that on the recording screen, before the take is finished.

## Goals

1. **Scrap keeps going back.** Every press of Scrap, right away or after a wait, makes the same cut one sentence longer (back to the previous pause or full stop), as long as nothing new was said since. No limit, all the way to the start of the take. The bar scrolls so the start of the cut is always in view.
2. **Going back pauses.** Clicking an older part of the recording bar while recording pauses the take, whether or not it was paused already.
3. **A paused mode with its own controls.** While paused, the recording screen is a small editor:
   - `Space` and a Play button play and stop playback of the take, from the playhead. They no longer resume recording.
   - A **Continue recording** button (and key) goes back to recording at the end of the take, as one video, with the bar back on live.
   - A **Stop** button ends and saves the take, exactly as Stop does today.
   - Clicking the bar moves the playhead. Playback shows the picture large where the camera preview is, with sound.
4. **Edit on the bar while paused:** cut (`Delete` on a picked part, `I`/`O`), split at the playhead (`S`), trim by dragging the edges of a cut, and bring a cut back by clicking it and choosing Don't cut.
5. **Show cuts, hide cuts.** A Show cuts switch on the bar, same name as the editor's. Off: cut parts close up and the bar shows only what is kept, and playback skips them. On: cut parts show in place, red, so you can see what is being removed. The cuts still exist either way.

## Non-goals

- No moving parts around, no color, sound tab, angles or anything else from the full editor. `E` still opens the full editor.
- No playback while the camera is rolling. The mic would record it.
- Scrap while recording does not pause. It is for flubs mid-flow.

## Anti-goals (a failure even if it works)

- Playback that gets recorded, or any sound from a test.
- Pressing `Space` to watch something and accidentally recording, or the other way round. Play and Continue recording must never be confusable.
- An edit made while paused that is lost, or that changes the recording file. Everything is marks and splits in the take's timeline, as now.
- A cluttered recording screen. The paused controls show only while paused.

## Constraints

- Hard rules from `AGENTS.md`: never overwrite or delete a recording, cut marks are metadata only, no em dashes in UI text, keep the window simple.
- The movie is written in 2-second pieces (`movieFragmentInterval` 2 s in `TakeWriter`), so it can be read while still open. Playback reads that file; the last second or two before the pause may not be in it yet, and that is fine.
- Undo (`Cmd+Z`) covers every edit made while paused, one press each, like marks today.
- The editor keeps splits (`timeline.splits`), but the take saved while recording has only marks, and the editor builds its timeline from them (`Timeline(marks:)`). A split made while paused must be saved with the take and carried into the editor's splits: a small saved-file change, written up in `FORMAT.md`.

## Approaches

- **A. The recording bar becomes a small editor while paused (picked).** Stay on the recording screen; the camera never stops, so Continue recording is instant and the take stays one video. Cost: split, trim and playback are built a second time, kept simpler than the editor's.
- **B. Pausing opens the real editor in a compact layout** (`E` made smaller). Every tool works at once, but each pause closes the recording and carrying on restarts the camera (a second or two, a new part), and the full editor coming out is what Ariel does not want mid-recording.

Ariel picked A, with: going back pauses, Play and Continue recording are separate, Show cuts on the bar, Scrap without limit.

## Decided

- Scrap fix: the "same cut, one more sentence" rule no longer times out. It holds until something new is said (a new word heard, or speech in the levels when there are no words), not room noise or a wait.
- Paused mode: `Space` plays, Continue recording and Stop are buttons. Clicking back on the bar pauses.
- Show cuts on the bar, hiding closes up cut parts and playback skips them.

## Calls I made (Ariel can change these)

- **What "clicking back" means:** a click or drag on an older part of the bar pauses. Scrolling or zooming the bar only looks, so it does not pause; you can still check the take while rolling.
- **Continue recording key:** `Return`, shown on the button. `Space` while paused is play and stop.
- **Stop stays Stop:** same button, same `Cmd+.`, saves and stays on the recording screen as today. `E` is still the way to finish and open the editor.
- **What pauses:** clicking an older sentence or dragging over a part pauses. Dragging the edge of a cut that is already there, or clicking inside the last sentence or the Scrap that is still growing, does not, so fixing a Scrap with the mouse keeps rolling.
- **Show cuts only while paused.** While rolling, cuts always show, so what Scrap will cut is always on the bar (the marks rule). It is its own setting, not the editor's, starts on, and is remembered.
- **Nothing removed is thrown away** (Ariel, 2026-12-12: "keep them"). Don't cut takes a cut off the bar, and Remove split takes a split away, but both stay in the take's document, switched off, the way the editor keeps a cut it turned off. `Cmd+Z` brings them back during the take; in the editor, a cut removed while recording shows as a cut that is off and can be turned on again.
- **Recording into an earlier take** (record more, insert) keeps today's behavior in this first version. Paused mode is for new takes.
- **Show cuts starts on**, so scraps are visible by default; it is remembered.
- **Playback position:** starts at the playhead; with nothing clicked, at the start of the last sentence.
- **Trim:** dragging a cut's edges, which already works on the bar, also works while paused, now with the picture following the edge.

## Left to the builder

- Where splits are kept in the saved take and how the editor reads them.
- How the paused picture is drawn over the camera preview, and how the player follows a file that is still growing.
- Keeping `Space`'s old meaning (pause, resume) while recording, and only changing it in paused mode.
- Updating `docs/features/recording/marks.md` and `basics.md` (rules, How to, Decisions), `FEATURES.md`, `CAPABILITIES.md` via `scripts/sync-help.sh`, `HelpCatalog`, `CHANGELOG.md`.
- Tests: the Scrap rule (presses with waits and room noise keep extending; a new word starts a new cut), paused mode state (Space never resumes recording), Show cuts closing up, splits saved. No sound in any test.
