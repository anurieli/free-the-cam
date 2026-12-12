# Edit While Paused Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Scrap that keeps going back without limit, and a paused mode on the recording screen where the take can be played back, split, trimmed, cut and un-cut, with Show cuts on the bar.

**Architecture:** Everything stays marks in `TakeSession` (plus a new list of split points), saved in the take's JSON and read by the editor. Paused mode is a state of `AppModel` while `state == .paused` and `over == nil`: it reroutes keys, shows a player over the camera preview, and adds controls. The player reads the movie that is still being written (fragmented every 2 s). The bar learns to close up cuts through a small pure time-mapping type.

**Tech Stack:** Swift, SwiftUI, AVFoundation (`AVPlayer`, `AVURLAsset`), XCTest.

**Spec:** `docs/superpowers/specs/2026-12-11-edit-while-paused-design.md` (Linear ARI-495, branch `ariel/ari-495-edit-while-paused`).

## Global Constraints

- Never overwrite or delete a recording. Cut marks are metadata only. Mute writes silence.
- Tests and builds make no sound: no `say`, tones, beeps or playback through speakers. Any `AVPlayer` in a test is never played, or has `isMuted = true` and `volume = 0`.
- No em dashes in UI text. Plain words in UI text and docs (see `AGENTS.md`).
- No new top-level button unless essential; paused controls show only while paused.
- Paused mode applies only when `over == nil` (a new take). Recording into an earlier take keeps today's behavior.
- Every edit made while paused is one `Cmd+Z` step, like marks today.
- Check after each task: `swift test`, then `swift run Recorder --selftest synthetic /tmp/x`.
- Never attribute a commit to Claude. Each commit message ends with `(ARI-495)`.

## Review Focus

1. **Playback while the camera rolls.** Continue recording (or `Space` while recording) must stop the player first; playback can only start in paused mode. Pinned in Task 5 (`testPlayOnlyWhilePaused`).
2. **Pausing in the first seconds of a take,** before a 2-second fragment is in the file. Play shows nothing and nothing breaks. Pinned in Task 3 (`testTooShortToReadIsNil`).
3. **Everything cut, Show cuts off.** The bar has nothing to show and must not divide by zero. Pinned in Task 4 (`testAllCut`).
4. **Undo across paused edits.** Split, Don't cut and a cut made while paused each come back with one `Cmd+Z`, in order. Pinned in Task 2 (`testUndoSplitAndRemove`).
5. **Recording into an earlier take.** `Space` still pauses and resumes there, and `Return` does nothing new. Pinned in Task 5 (`testOverKeepsOldKeys`).

---

### Task 1: Scrap keeps going back

**Files:**
- Modify: `Sources/Capture/TakeSession.swift:171-189` (`scrapSpan`, `scrap`)
- Modify: `Sources/App/UI/TimelineStrip.swift` (`BarPlace`)
- Modify: `Sources/App/UI/AppModel.swift:1392` (`scrap()`)
- Test: `Tests/RecorderTests/LiveWordsTests.swift`, `Tests/RecorderTests/BarTests.swift`
- Docs: `docs/features/recording/marks.md` (Rules line on Scrap again, Decisions line)

**Interfaces:**
- Produces: `BarPlace.reach(back t: Double, _ length: Double)`.

- [ ] **Step 1: Write the failing tests** in `LiveWordsTests` (reuse its `session(_:quiet:)` and `add` helpers):

```swift
func testScrapAgainAfterAWait() {
    let s = session(60, quiet: [10...11, 20...21, 30...31, 40...41, 50...51])
    s.scrap(at: 60)
    s.scrap(at: 60)                       // paused: the clock did not move
    let words = [Word(text: "end.", start: 59, end: 59.5)]
    add(s, 60, 70, [60...70])             // ten seconds of quiet, and room noise below -45 dB
    s.scrap(at: 70, words: words)
    XCTAssertEqual(s.marks.count, 1, "a wait does not start a new cut")
    guard case let .cut(start, end, .scrap, _) = s.marks[0] else { return XCTFail() }
    XCTAssertEqual(start, 31, accuracy: 0.06)
    XCTAssertEqual(end, 70)
}

func testScrapAfterNewWordsIsANewCut() {
    let s = session(30, quiet: [10...11, 20...21])
    s.scrap(at: 30)
    add(s, 30, 33, [])
    let words = [Word(text: "again", start: 31, end: 32)]
    s.scrap(at: 33, words: words)
    XCTAssertEqual(s.marks.count, 2)
}

func testScrapGoesBackToTheStart() {
    let quiet = stride(from: 3.0, to: 120, by: 4).map { $0...($0 + 0.8) }
    let s = session(120, quiet: quiet)
    for _ in 0..<40 { s.scrap(at: 120) }
    guard case let .cut(start, _, _, _) = s.marks.last else { return XCTFail() }
    XCTAssertEqual(start, 0)
    XCTAssertEqual(s.marks.count, 1)
}
```

And in `BarTests`:

```swift
func testReachBackStaysLive() {
    var p = BarPlace()
    p.width = 404                          // 10 seconds at the usual scale
    p.reach(back: 70, 100)
    XCTAssertTrue(p.following)
    XCTAssertLessThanOrEqual(p.start(100), 70)
    p.reach(back: 95, 100)                 // already in view: nothing changes
    XCTAssertEqual(p.start(100), 90, accuracy: 0.5)
}
```

- [ ] **Step 2: Run them to see them fail**

Run: `swift test --filter "LiveWordsTests|BarTests"`
Expected: `testScrapAgainAfterAWait`, `testScrapAfterNewWordsIsANewCut` and `testReachBackStaysLive` fail. `testScrapGoesBackToTheStart` may already pass; keep it as a guard.

- [ ] **Step 3: Change the "again" rule in `scrapSpan`**

The last mark is a scrap ending at `end <= now`, and nothing new was said since: with `words` not empty, no word has `start >= end - 0.05`; with no words, `sound(from: end, to: now) < 0.5`. No time limit. Keep the existing `testScrapAgainGoesBackAnotherSentence` passing (its second scrap after 4 seconds of sound, with no words, is still a new cut).

- [ ] **Step 4: Add `BarPlace.reach(back:_:)`**

If `t` is before `start(length)`, zoom out (lower `scale`, never below `least(length)`; at that point `showAll()`) so the view covers `t - 2` to the live end, and keep `left == nil`. Otherwise change nothing. Call it from `AppModel.scrap()` with the start of the cut after each press.

- [ ] **Step 5: Run the tests**

Run: `swift test --filter "LiveWordsTests|BarTests|TakeSessionTests"`
Expected: PASS

- [ ] **Step 6: Update `marks.md`.** Rule: "Scrap pressed again, any time before you say something new, makes the same cut longer by a sentence, as far back as the start." Decisions: "2026-12-11 | Pressing Scrap again after a moment started a new cut over the same sentence, so it seemed to stop. | It keeps going back until you say something new, and the bar zooms out to show where it starts."

- [ ] **Step 7: Commit**

```bash
git add Sources/Capture/TakeSession.swift Sources/App/UI/TimelineStrip.swift Sources/App/UI/AppModel.swift Tests/RecorderTests/LiveWordsTests.swift Tests/RecorderTests/BarTests.swift docs/features/recording/marks.md
git commit -m "Scrap keeps going back until you say something new (ARI-495)"
```

---

### Task 2: Splits and Don't cut in the take being recorded

**Files:**
- Modify: `Sources/Capture/TakeSession.swift` (splits, `remove`, `Marks`, `take(at:)`)
- Modify: `Sources/Document/Take.swift` (`splits`, coding)
- Modify: `Sources/Document/Timeline.swift:212` (`init(marks:)`)
- Modify: every caller of `Timeline(marks:)` that has the `Take` (list: `grep -rn "Timeline(marks:" Sources`)
- Test: `Tests/RecorderTests/TakeSessionTests.swift`
- Docs: `docs/FORMAT.md` (take JSON: `splits`)

**Interfaces:**
- Produces: `TakeSession.split(at t: Double) -> Bool` (false within 0.1 s of another split, or at 0 or `now`), `TakeSession.splits: [Double]` (sorted), `TakeSession.remove(_ ref: MarkRef) -> Bool`, `TakeSession.removeSplit(near t: Double) -> Bool` (the split within 0.15 s of `t`; false when none), `TakeSession.removed: [Mark]` and `TakeSession.removedSplits: [Double]` (what was taken away, switched off, never thrown away), `Take.splits`, `Take.removed`, `Take.removedSplits` (new last `init` parameters, default `[]`), `Timeline.init(marks: [Mark], splits: [Double] = [], removed: [Mark] = [])`.
- `TakeSession.Marks` gains `splits`, `removed` and `removedSplits`, so `saved` and undo cover them.
- Nothing removed is thrown away (Ariel, 2026-12-12): `remove(.mark(i))` moves the mark into `removed`, `removeSplit` moves the split into `removedSplits`. `remove(.open)` only cancels an open In (nothing was made yet). `Timeline(marks:splits:removed:)` turns each removed cut into a timeline cut with `on` false and no `hint`, so the editor shows it as a cut that is off and it can be turned back on. Removed keepers and removed splits stay only in the take's document.

- [ ] **Step 1: Write the failing tests** in `TakeSessionTests`:

```swift
func testSplitIsSavedAndReadByTheEditor() throws {
    let s = session()                      // the file's existing helpers: session(), feed(_:to:quiet:)
    XCTAssertTrue(s.split(at: 5))
    XCTAssertFalse(s.split(at: 5.05))
    let take = s.take(at: 10)
    XCTAssertEqual(take.splits, [5])
    let back = try JSONDecoder().decode(Take.self, from: take.jsonData())
    XCTAssertEqual(back.splits, [5])
    XCTAssertEqual(Timeline(marks: back.marks, splits: back.splits).splits, [5])
}

func testOldTakeWithoutSplitsReads() throws {
    let s = session()
    var json = try JSONSerialization.jsonObject(with: s.take(at: 10).jsonData()) as! [String: Any]
    json["splits"] = nil
    let back = try JSONDecoder().decode(Take.self, from: JSONSerialization.data(withJSONObject: json))
    XCTAssertEqual(back.splits, [])
}

func testUndoSplitAndRemove() {
    let s = session()
    feed(s, to: 10, quiet: [3...4])
    s.scrap(at: 8)
    let a = s.saved
    XCTAssertTrue(s.split(at: 4))
    let b = s.saved
    XCTAssertTrue(s.remove(.mark(0)))
    XCTAssertTrue(s.marks.isEmpty)
    XCTAssertEqual(s.removed.count, 1, "a cut taken away is kept, switched off")
    s.saved = b
    XCTAssertEqual(s.marks.count, 1)
    XCTAssertTrue(s.removed.isEmpty)
    s.saved = a
    XCTAssertEqual(s.splits, [])
}

func testRemovedIsKeptAndTheEditorShowsItOff() throws {
    let s = session()
    feed(s, to: 10, quiet: [3...4])
    s.scrap(at: 8)
    XCTAssertTrue(s.split(at: 6))
    XCTAssertTrue(s.remove(.mark(0)))
    XCTAssertTrue(s.removeSplit(near: 6.1))
    XCTAssertFalse(s.removeSplit(near: 6.1), "nothing left there")
    XCTAssertEqual(s.splits, [])
    let back = try JSONDecoder().decode(Take.self, from: s.take(at: 10).jsonData())
    XCTAssertEqual(back.removed.count, 1)
    XCTAssertEqual(back.removedSplits, [6])
    let timeline = Timeline(marks: back.marks, splits: back.splits, removed: back.removed)
    XCTAssertEqual(timeline.cuts.count, 1)
    XCTAssertEqual(timeline.cuts.first?.on, false)
    XCTAssertEqual(timeline.splits, [])
}
```

- [ ] **Step 2: Run to see them fail**

Run: `swift test --filter TakeSessionTests`
Expected: FAIL, `split`, `remove`, `removeSplit`, `removed` and `splits` not defined.

- [ ] **Step 3: Implement.** `Take.splits`, `Take.removed` and `Take.removedSplits` are encoded under `"splits"`, `"removed_marks"` and `"removed_splits"` only when not empty, and read with `decodeIfPresent` (older takes and older versions are fine; removed marks use the same form as `marks`). `take(at:)` rounds them like other times. Callers of `Timeline(marks:)` that have the take pass `take.splits` and `take.removed`.

- [ ] **Step 4: Run all tests**

Run: `swift test`
Expected: PASS

- [ ] **Step 5: `FORMAT.md`:** in the **recording** paragraph, "`splits`, optional, new in 1.39: points where the take was split while recording, in seconds. The editor starts its `timeline.splits` from them. `removed_marks` and `removed_splits`, optional, new in 1.39: marks and splits taken away while recording, kept so nothing is lost. A removed cut opens in the editor as a cut that is off. Files without them are fine."

- [ ] **Step 6: Commit**

```bash
git add Sources/Capture/TakeSession.swift Sources/Document Sources/App Sources/Capture Tests/RecorderTests docs/FORMAT.md
git commit -m "Splits and Don't cut in the take being recorded (ARI-495)"
```

---

### Task 3: Play the take that is still being recorded

**Files:**
- Create: `Sources/App/UI/PausedPlayback.swift`
- Test: `Tests/RecorderTests/PausedPlaybackTests.swift` (copy `dir` setup and teardown, `at`, `frame` and `finish(_ main:)` from `SecondCameraTests`; nothing is played)

**Interfaces:**
- Produces: `@MainActor final class PausedPlayback: ObservableObject` with `@Published private(set) var isPlaying: Bool`, `@Published private(set) var time: Double`, `let player: AVPlayer`, `var skipping: [ClosedRange<Double>]` (cuts to jump over while playing), `func load(_ movie: URL) async -> Bool` (false when the file has nothing to show yet), `func seek(to t: Double)`, `func play()`, `func stop()`.
- Produces: `static func skip(_ t: Double, _ cuts: [ClosedRange<Double>]) -> Double?` (the end of the cut `t` is inside, following touching cuts; nil when not in a cut).

- [ ] **Step 1: Write the failing tests**

```swift
func testSkip() {
    XCTAssertNil(PausedPlayback.skip(1, [2...3]))
    XCTAssertEqual(PausedPlayback.skip(2.5, [2...3, 3...4, 6...7]), 4)
}

func testReadsTheMovieWhileItIsOpen() async throws {
    let files = try CaptureEngine.newFiles(root: dir, date: Date())
    let writer = TakeWriter(files: files, codec: .hevc, fps: 30, channels: 1)
    for i in 0..<240 { writer.appendVideo(frame(Double(i) / 30)); usleep(6000) }
    writer.pause(at: at(8))
    let asset = AVURLAsset(url: files.movie)
    let duration = try await asset.load(.duration).seconds
    XCTAssertGreaterThan(duration, 4, "fragments up to the pause can be read")
    _ = await finish(writer)
}

func testTooShortToReadIsNil() async throws {
    let files = try CaptureEngine.newFiles(root: dir, date: Date())
    let writer = TakeWriter(files: files, codec: .hevc, fps: 30, channels: 1)
    writer.appendVideo(frame(0))
    let playback = await PausedPlayback()
    let loaded = await playback.load(files.movie)
    XCTAssertFalse(loaded)
    _ = await finish(writer)
}
```

- [ ] **Step 2: Run to see them fail**

Run: `swift test --filter PausedPlaybackTests`
Expected: FAIL, `PausedPlayback` not defined. If `testReadsTheMovieWhileItIsOpen` fails after Step 3 because the open file cannot be read, stop and report: the spec's playback approach needs rethinking.

- [ ] **Step 3: Implement `PausedPlayback`.** `load` makes a new `AVPlayerItem` from a fresh `AVURLAsset` each time (the file grows between pauses) and returns false when its duration is under 0.1 s or loading throws. A periodic time observer (1/30 s) updates `time`, jumps with `skip` when playing into a cut, and stops at the end. Initialise the player's `volume = 1`; tests never call `play()`.

- [ ] **Step 4: Run the tests**

Run: `swift test --filter PausedPlaybackTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/App/UI/PausedPlayback.swift Tests/RecorderTests/PausedPlaybackTests.swift
git commit -m "Play back the take that is still being recorded (ARI-495)"
```

---

### Task 4: Show cuts on the recording bar

**Files:**
- Modify: `Sources/App/UI/TimelineStrip.swift` (new `BarAxis`, drawing and gestures through it, Show cuts switch in `caption`)
- Test: `Tests/RecorderTests/BarTests.swift`

**Interfaces:**
- Produces: `struct BarAxis` with `init(cuts: [ClosedRange<Double>], length: Double, closed: Bool)`, `var length: Double` (shown length), `func shown(_ t: Double) -> Double` (take time to bar time; inside a closed cut, its start), `func taken(_ x: Double) -> Double` (bar time to take time; at a closed cut, after it).
- Produces: `RecordingBar.showCuts: Bool`, kept in `UserDefaults` key `"barShowCuts"`, default `true`.

- [ ] **Step 1: Write the failing tests**

```swift
func testAxisClosesUpCuts() {
    let a = BarAxis(cuts: [2...4, 6...7], length: 10, closed: true)
    XCTAssertEqual(a.length, 7)
    XCTAssertEqual(a.shown(5), 3)
    XCTAssertEqual(a.shown(3), 2)
    XCTAssertEqual(a.taken(3), 5)
    XCTAssertEqual(a.taken(2), 4)
    let open = BarAxis(cuts: [2...4], length: 10, closed: false)
    XCTAssertEqual(open.shown(5), 5)
}

func testAllCut() {
    let a = BarAxis(cuts: [0...10], length: 10, closed: true)
    XCTAssertEqual(a.length, 0)
    XCTAssertEqual(a.shown(5), 0)
    XCTAssertEqual(a.taken(0), 10)
}
```

- [ ] **Step 2: Run to see them fail**

Run: `swift test --filter BarTests`
Expected: FAIL, `BarAxis` not defined.

- [ ] **Step 3: Implement `BarAxis`, then use it in `TimelineStrip`.** Cuts overlap and touch; merge them first. The large bar and the thin bar draw in shown time and turn clicks back with `taken`. `closed` is `!clock.bar.showCuts && model.state == .paused`, so while rolling cuts always show (the marks rule). A "Show cuts" toggle in `controls`, visible only while paused, with `.howTo("Show cuts", "Hide the cut parts to see only what stays. They are still there.")`.

- [ ] **Step 4: Run the tests**

Run: `swift test --filter BarTests`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/App/UI/TimelineStrip.swift Tests/RecorderTests/BarTests.swift
git commit -m "Show cuts on the recording bar while paused (ARI-495)"
```

---

### Task 5: Paused mode

**Files:**
- Modify: `Sources/App/UI/AppModel.swift` (keys around `:1835-1862`, `pickOnBar`, `dragMark`, `togglePause`, `stop`, new paused commands)
- Modify: `Sources/App/UI/ContentView.swift:403-415` (`transport`), `PreviewArea` overlay
- Modify: `Sources/App/UI/TimelineStrip.swift` (playhead line, split lines, Don't cut button)
- Test: `Tests/RecorderTests/PauseTests.swift`

**Interfaces:**
- Consumes: `PausedPlayback` (Task 3), `TakeSession.split/remove/splits` (Task 2), `BarAxis`, `RecordingBar.showCuts` (Task 4).
- Produces: `enum PausedCommand { case play, continueRecording, split, toggleCuts }` and `static func pausedCommand(key: String, keyCode: UInt16, paused: Bool, over: Bool) -> PausedCommand?` on `AppModel` (nil when not paused, or when `over`). `Space` gives `.play`, `Return` (36, 76) `.continueRecording`, `s` `.split`, `h` `.toggleCuts`.
- Produces: `static func pausesForPick(_ span: ClosedRange<Double>, last: ClosedRange<Double>?, growing: ClosedRange<Double>?) -> Bool`: true unless the pick is inside the last sentence or the Scrap still growing.
- Consumes also: `TakeSession.removeSplit(near:)` (Task 2).
- Produces: `RecordingBar.playhead: Double?`, `AppModel.playback: PausedPlayback`, `AppModel.continueRecording()`, `AppModel.splitHere()` (splits, or removes the split under the playhead), `AppModel.dontCut()`, `AppModel.togglePlayback()`.

- [ ] **Step 1: Write the failing tests**

```swift
func testPausedKeys() {
    XCTAssertEqual(AppModel.pausedCommand(key: " ", keyCode: 49, paused: true, over: false), .play)
    XCTAssertEqual(AppModel.pausedCommand(key: "\r", keyCode: 36, paused: true, over: false), .continueRecording)
    XCTAssertEqual(AppModel.pausedCommand(key: "s", keyCode: 1, paused: true, over: false), .split)
    XCTAssertEqual(AppModel.pausedCommand(key: "h", keyCode: 4, paused: true, over: false), .toggleCuts)
}

func testPlayOnlyWhilePaused() {
    XCTAssertNil(AppModel.pausedCommand(key: " ", keyCode: 49, paused: false, over: false), "Space while rolling still pauses")
}

func testOverKeepsOldKeys() {
    XCTAssertNil(AppModel.pausedCommand(key: " ", keyCode: 49, paused: true, over: true))
    XCTAssertNil(AppModel.pausedCommand(key: "\r", keyCode: 36, paused: true, over: true))
}

func testWhatPicksPause() {
    XCTAssertTrue(AppModel.pausesForPick(10...12, last: 20...25, growing: nil))
    XCTAssertFalse(AppModel.pausesForPick(21...22, last: 20...25, growing: nil))
    XCTAssertFalse(AppModel.pausesForPick(12...13, last: 20...25, growing: 11...25))
}
```

- [ ] **Step 2: Run to see them fail**

Run: `swift test --filter PauseTests`
Expected: FAIL, `pausedCommand` and `pausesForPick` not defined.

- [ ] **Step 3: Implement the two static functions.** Run the tests: PASS.

- [ ] **Step 4: Wire paused mode into `AppModel`.**
  - In the key handler, before the existing `switch key`, run `pausedCommand` and act on it.
  - `pickOnBar`: when `state == .recording`, `over == nil` and `pausesForPick` is true, call `engine.pause()`. While paused, a click (a == b) also sets `clock.bar.playhead` and seeks `playback`.
  - When the state becomes `.paused` and `over == nil`, `await playback.load(liveMovie)`; set `playback.skipping` to the cuts when Show cuts is off.
  - `togglePlayback()`: play from `playhead`, or from the start of `clock.bar.sentences.last` when none.
  - `continueRecording()` and `stop()`: `playback.stop()`, `clock.bar.playhead = nil`, then `engine.resume()` (or stop), and `clock.place.live()`.
  - `togglePause()` never starts playback; it stops it before resuming.
  - Dragging a mark's edge while paused moves `playhead` to that edge, so the picture follows.
  - `splitHere()` and `dontCut()` go through `mark { }`, so each is one undo step with a message ("Split", "Brought back"). `Delete` with a selected cut mark and nothing picked calls `dontCut()`.

- [ ] **Step 5: UI.**
  - `transport`: while paused and `over == nil`, the yellow button is **Continue recording** (`Return`, `record.circle`), and a **Play** / **Stop playing** button (`Space`) sits next to it. Otherwise as today.
  - `PreviewArea`: while paused with a playhead set, a `PlayerView` (move the editor's private one to a shared file) shows `playback.player` over the camera preview.
  - Bar: a white playhead line, a thin line at each split, and in `controls`, while paused, **Split** (`S`) and **Don't cut** (shown only when a cut mark is selected). When the playhead is on a split (within 0.15 s), the Split button reads **Remove split** and `S` calls `removeSplit(near:)` through `mark { }` (one undo step, message "Split removed").
  - Every new control gets `.howTo` text; add those to `HelpCatalog`.

- [ ] **Step 6: Run all checks**

Run: `swift test && swift run Recorder --selftest synthetic /tmp/x`
Expected: PASS, selftest ends with its usual pass line.

- [ ] **Step 7: Commit**

```bash
git add Sources Tests
git commit -m "Paused mode: play back, split, bring cuts back, continue recording (ARI-495)"
```

---

### Task 6: Docs, help and release notes

**Files:**
- Modify: `docs/features/recording/marks.md`, `docs/features/recording/basics.md` (Rules, How to, Decisions dated 2026-12-11)
- Modify: `docs/FEATURES.md` (new line "Edit while paused", Built; Scrap line)
- Modify: `Sources/App/UI/HelpCatalog.swift` (how-to entries, What's new "Version 1.39")
- Modify: `README.md` ("What it does"), `CHANGELOG.md` (new `## 1.39 (2026-12-11)`), version where `scripts/bundle.sh` reads it
- Generated: `docs/CAPABILITIES.md` via `scripts/sync-help.sh`

- [ ] **Step 1:** Write the docs. `basics.md` How to: "Press `Space` to pause. While paused, click the bar and press `Space` to watch it back. `S` splits where you are, `Delete` cuts a picked part, click a cut and press `Delete` to bring it back, `H` hides the cuts. Press `Return` to continue recording." Mark features Tested in `CAPABILITIES.md` only after Ariel has tried them.
- [ ] **Step 2:** Run `scripts/sync-help.sh`, then `swift test`. Expected: PASS, `git diff docs/CAPABILITIES.md` shows the new help text.
- [ ] **Step 3:** Check for em dashes: `grep -rn "—" Sources/App/UI docs/features/recording` returns nothing new.
- [ ] **Step 4: Commit**

```bash
git add docs README.md CHANGELOG.md Sources/App/UI/HelpCatalog.swift
git commit -m "Docs and help for editing while paused (ARI-495)"
```

- [ ] **Step 5:** Install with `scripts/bundle.sh` and hand to Ariel to try: Scrap pressed slowly many times, click back while rolling, play, split, hide cuts, bring a cut back, continue recording. Linear ARI-495 goes to Done when he confirms.
