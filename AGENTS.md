# Free the Cam

Native Mac app for talking-head takes. Called Recorder at first: the code, the bundle id and `~/Recordings/Recorder/` keep that name, so saved takes and settings still work.

`docs/CAPABILITIES.md` is the list of what the app does. Update it in the same commit as any change to behavior, and mark things Tested only when they were.

Hard rules: record at the camera's own size (set `activeFormat`, never a session preset, never scale); never delete or overwrite a recording; cut marks are metadata only; mute writes silence; no em dashes in UI text.

`docs/ARCHITECTURE.md` is how it is built and why. `docs/FORMAT.md` is what is on disk: update it with any change to a saved file.

- `Store/`: projects and take documents.
- `Sources/Recorder/Core/Interfaces.swift`: contracts between the parts.
- `Capture/`: `CaptureEngine` (devices, session), `TakeWriter` (movie + WAV on one timeline), `SelfTest`.
- `UI/HelpCatalog.swift`: the words in the How to card and the tooltips. `docs/CAPABILITIES.md` repeats them, and a test checks that.
- `Prompter/`, `Take/` (marks, take.json, hand-off to `footage ingest`), `UI/`.

Check: `swift test`, then `swift run Recorder --selftest synthetic /tmp/x` (no camera needed). Install: `scripts/bundle.sh`.
