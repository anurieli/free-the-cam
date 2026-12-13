# AI settings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One Connections page, a page for each AI feature, one Learning page, and one shared layer that decides which AI each feature uses.

**Architecture:** A pure `AIRoute` in `Assist` holds the engine and feature types, the stored keys and the six routing rules. It is tested without a UI. `Cleaner` and `ScriptMaker` ask it which engine and model to use, for each pass. A shared `AIConnections` object in the app checks what is connected and feeds both the router and Settings. The AI tab becomes a sidebar with pages built mostly from today's views.

**Tech Stack:** Swift 6.2 (language mode 5), SwiftUI, XCTest, `swift test`.

**Spec:** `docs/superpowers/specs/2026-12-13-ai-settings-design.md`

## Global Constraints

- No em dashes in UI text, help text or docs.
- Tests never make sound, and never call a real AI: every test that runs `Cleaner` or `ScriptMaker` injects its runs and its connections.
- Old keys (`cleanUpWith`, `claudeModel`, `claudeKeyModel`, `codexModel`, `ollamaModel`, `roomPrompt`, `cleanUpUsed`) are read and never deleted.
- New keys: `ai.default`, `ai.<feature>.engine`, `ai.<feature>.<engine>.model`, `aiPage`, `scriptLearning`.
- Engine raw values stay `plan`, `chatgpt`, `ollama`, `mac`, `claude` so the old `cleanUpWith` value reads straight in.
- Fallback order with no pick: plan, chatgpt, ollama, claude.
- Each commit builds and passes `swift test`. The same commit as any behavior change updates `docs/CAPABILITIES.md` (via `scripts/sync-help.sh`), `docs/FEATURES.md`, the `docs/features/` page and its Decisions line, and `CHANGELOG.md`.

## Review Focus

1. Connections not checked yet (the app just launched): a picked engine must still run. Unpicked runs must not guess an engine that sends text. Test: `testUnknownConnectionsUsePickOnly` (Task 1).
2. Ollama picked and closed, Claude connected: nothing is sent to Claude, by a click or by itself. Test: `testOllamaClosedNeverFallsToSending` (Task 1), `testCleanUpOllamaClosedSays` (Task 3).
3. `cleanUpWith = mac` carried over, Claude Code signed in: a find by itself sends nothing. Test: `testAppleCarryOverSendsNothingByItself` (Task 3).
4. Clean up on Claude, Fillers and repeats on Ollama: fillers and retakes go to Ollama, slips to Claude, and the note names both. Test: `testPassesGoToTheirPages` (Task 3).
5. Scripts with the default on Ollama and only the Claude key connected: no script is written on the key. Test: `testScriptsSkipUnpickedKey` (Task 1).

---

### Task 1: AIRoute, the shared rules

**Files:**
- Create: `Sources/Assist/AIRoute.swift`
- Modify: `Sources/App/Editor/CleanUp.swift:9-55` (the `CleanUpWith` enum becomes an extension of `AIEngine` holding its UI strings; `typealias CleanUpWith = AIEngine` in the app)
- Test: `Tests/RecorderTests/AIRouteTests.swift`

**Interfaces:**
- Produces:
  - `package enum AIEngine: String, CaseIterable, Sendable { case plan, chatgpt, ollama, mac, claude }` with `var sendsText: Bool` (plan, chatgpt, claude), `static let order: [AIEngine] = [.plan, .chatgpt, .ollama, .claude]`
  - `package enum AIFeature: String, CaseIterable, Sendable { case cleanUp, fillers, scripts }` with `var engines: Set<AIEngine>` (cleanUp, fillers: all five; scripts: plan, chatgpt, claude) and `var title: String` ("Clean up", "Fillers and repeats", "Scripts")
  - `package enum AIRoute` with:
    - `static let defaultKey = "ai.default"`, `static func engineKey(_ f: AIFeature) -> String`, `static func modelKey(_ f: AIFeature, _ e: AIEngine) -> String`
    - `static func pickedDefault(_ d: UserDefaults) -> AIEngine?`: `ai.default`, else `cleanUpWith`; `.mac` reads as nil
    - `static func pick(_ f: AIFeature, _ d: UserDefaults) -> AIEngine?`: `ai.<f>.engine` only
    - `static func isChosen(_ e: AIEngine, _ d: UserDefaults) -> Bool`: `e` is the default pick or any feature's pick
    - `enum Result: Equatable { case use(AIEngine), notOpen(AIEngine), needsConnection }`
    - `static func resolve(_ f: AIFeature, _ d: UserDefaults, connected: Set<AIEngine>?) -> Result`. `connected == nil` means not checked yet: picked engines count as connected and the order list is empty.
    - `static func model(_ f: AIFeature, _ e: AIEngine, _ d: UserDefaults) -> String?`: `ai.<f>.<e>.model`, else the old global key (`claudeModel`, `claudeKeyModel`, `codexModel`, `ollamaModel`), else nil

`resolve` follows spec rules 1, 2 and 4, in this order:
1. The feature's pick, if it is connected. If it is `.ollama` and not connected, return `.notOpen(.ollama)`.
2. The default pick, if the feature can use it and it is connected. If it is `.ollama` and not connected, return `.notOpen(.ollama)`.
3. The first engine in `order` that the feature can use and is connected, skipping `.claude` unless `isChosen(.claude)`.
4. `.mac`, if the feature can use it.
5. Otherwise `.needsConnection`.

- [ ] **Step 1: Write the failing tests** in `AIRouteTests` with a fresh `UserDefaults(suiteName:)` each:
  - `testCarriesOldPick`: `cleanUpWith = "chatgpt"`, so `pickedDefault == .chatgpt`. `cleanUpWith = "mac"` gives nil.
  - `testFeaturePickWins`: default plan, fillers picked ollama, connected `[.plan, .ollama]`, so fillers resolves to `.use(.ollama)` and cleanUp to `.use(.plan)`.
  - `testOrderWithNoPick`: connected `[.ollama, .chatgpt]`, so `.use(.chatgpt)`. Connected `[.claude]` with cleanUp gives `.use(.mac)`.
  - `testOllamaClosedNeverFallsToSending`: fillers picked ollama, connected `[.plan]`, so `.notOpen(.ollama)`. The default ollama, connected `[.plan]`, gives cleanUp `.notOpen(.ollama)`.
  - `testUnknownConnectionsUsePickOnly`: connected nil, default plan, so `.use(.plan)`. No pick gives cleanUp `.use(.mac)` and scripts `.needsConnection`.
  - `testScriptsSkipUnpickedKey`: default ollama, connected `[.claude, .ollama]`, so scripts gives `.needsConnection`. Setting `ai.scripts.engine = claude` gives `.use(.claude)`.
  - `testModelPerFeature`: `claudeModel = sonnet`, so `model(.cleanUp, .plan) == "sonnet"`. Setting `ai.scripts.plan.model = haiku` changes scripts only.
- [ ] **Step 2: Run** `swift test --filter AIRouteTests`. Expected: build fails, because `AIRoute` is not defined.
- [ ] **Step 3: Implement** `Sources/Assist/AIRoute.swift` as above. Move `CleanUpWith`'s cases out of the app: keep `label`, `short`, `name`, `engine`, `fine`, `sendsText` as an app extension on `AIEngine`, add `typealias CleanUpWith = AIEngine`, and delete `CleanUpWith.first` (callers move in Task 3).
- [ ] **Step 4: Run** `swift test --filter AIRouteTests`. Expected: PASS. Then run `swift test`. Expected: PASS.
- [ ] **Step 5: Commit** "AI route: one place decides which AI each feature uses (ARI-505)".

### Task 2: Engines take a model

**Files:**
- Modify: `Sources/Assist/ClaudeCode.swift:17-20,120-130`, `Sources/Assist/Claude.swift:12-16,86-95`, `Sources/Assist/Codex.swift:176-181`
- Test: `Tests/RecorderTests/AIRouteTests.swift`

**Interfaces:**
- Produces: `ClaudeCode.run(model: String?) -> ClaudeCode.Run` (nil means today's `ClaudeCode.model`; an unknown name means "opus"), `Claude.run(key:send:effort:model:)` with `model: String? = nil` (nil means `chosen`; an id not in `keyModels` means `chosen`), `Codex.run(model: String?) -> ClaudeCode.Run` (nil means `codexModel` or `best`), and `Ollama.run(model:)` unchanged. The old `ClaudeCode.run` and `Codex.run` values stay as `run(model: nil)` until Task 3 removes their last callers.

- [ ] **Step 1: Write the failing test** `testClaudeKeyRunSendsModel`. Pass a `send` that captures the request, and assert that its JSON body's `model` is `claude-sonnet-5-5` when `model: "claude-sonnet-5-5"` is passed, and `claude-opus-5-5` when `model: "nonsense"` is passed.
- [ ] **Step 2: Run** `swift test --filter AIRouteTests/testClaudeKeyRunSendsModel`. Expected: build fails, because of an extra argument.
- [ ] **Step 3: Implement** the four signatures.
- [ ] **Step 4: Run** `swift test`. Expected: PASS.
- [ ] **Step 5: Commit** "Engines take the model they are given (ARI-505)".

### Task 3: Clean up asks the route, pass by pass

**Files:**
- Modify: `Sources/App/Editor/CleanUp.swift` (`Cleaner.Source`, `reader`, `readBy`, `record`, `retakes`, `start`, `read`, `key`, `CleanUpTools`, `ReaderState`)
- Modify: `Sources/App/Editor/CleanUp+Finds.swift` (`general`, `picked`, `mayReadByItself`, `look`)
- Modify: `Tests/RecorderTests/ImportTests.swift` (5 `start(... with:)` calls, 4 run overrides)
- Create: `Sources/App/UI/AIConnections.swift`

**Interfaces:**
- Consumes: `AIRoute`, `AIEngine`, `AIFeature` (Task 1), and the engine functions that take a model (Task 2).
- Produces:
  - `@MainActor final class AIConnections: ObservableObject` with `static let shared`. It has `@Published private(set) var connected: Set<AIEngine>?` (nil until the first check), the per-row states for Settings (`enum State { case looking, ready, out, closed, missing }` for plan, chatgpt, ollama; `claudeKey: Bool`, `kieKey: Bool`, `ollamaModels: [String]`), and `func check() async`. The check is today's `AIState.look()` plus `OllamaSettings.look()` plus the keychain. `.mac` is in `connected` when `OnThisMac.problem == nil`, and `.claude` is in it when the key is there. The check runs at launch (from `AppModel` init) and on `NSApplication.didBecomeActiveNotification`.
  - `Cleaner.Source`:
    - `var run: (String?) -> ClaudeCode.Run = ClaudeCode.run(model:)`, `var chatgpt: (String?) -> ClaudeCode.Run = Codex.run(model:)`, `var ollama: (String?) -> ClaudeCode.Run = { Ollama.run(model: $0 ?? "") }`.
    - `var connected: @MainActor () -> Set<AIEngine>? = { AIConnections.shared.connected }`.
    - `func reader(_ with: AIEngine, _ f: AIFeature, deep: Bool = false) throws -> ClaudeCode.Run`, which passes `AIRoute.model(f, with, defaults)`.
    - `func route(_ f: AIFeature) -> AIRoute.Result`.
  - `struct Cleaner.Uses: Equatable { var general: AIEngine; var fillers: AIEngine; static func both(_ e: AIEngine) -> Uses }`.
  - `Cleaner.start(_ request: String, uses: Uses? = nil, for edit: EditorModel, _ source: Source = .init())`. With `uses == nil` it resolves `.cleanUp` for `general` and `.fillers` for `fillers` and `retakes`. A `.notOpen(e)` or `.needsConnection` result ends with the note "Ollama isn't open. Open it, or pick another AI in Settings, AI." or "Connect an AI in Settings, AI, Connections." and runs nothing.
  - `Cleaner.mayReadByItself(_ with: AIEngine, _ source: Source) -> Bool`, which keeps its signature and uses `AIRoute.isChosen(with, d) || used.contains(with)`.
  - `look`: the auto find resolves each feature. If a result is not `.use`, or `mayReadByItself` is false for it, it does only the local finds (as today when not allowed).

Clean up's note: `readBy` names both engines when they differ ("Read by Claude (opus) and Ollama (llama3)."). The log entry's `engine` and `model` are the general pass's. When they differ, `notes` gains `"fillers and repeats: <engine> (<model>)"`. `CleanUpTools` shows `Uses <cleanUp short>` and adds `, fillers <short>` when the two differ. Its gear opens `.cleanUp` (Task 5 adds the page argument; until then it stays as is).

- [ ] **Step 1: Write the failing tests** in `ImportTests`:
  - `testPassesGoToTheirPages`: a defaults suite with `ai.cleanUp.engine = plan`, `ai.fillers.engine = ollama`, and `connected = { [.plan, .ollama] }`. `run` answers the general read and `ollama` answers fillers and retakes, each recording which system text it got. Assert that the fillers system text only reached `ollama` and that `cleaner.note` contains "Claude" and "Ollama".
  - `testCleanUpOllamaClosedSays`: `ai.default = ollama`, `connected = { [.plan] }`, so the note starts "Ollama isn't open" and `run` was never called.
  - `testAppleCarryOverSendsNothingByItself`: `cleanUpWith = mac`, `connected = { [.plan, .mac] }`, and `edit.lookAuto(answers)` (or the existing auto entry point), so `run` is never called and the local repeats are still listed.
- [ ] **Step 2: Run** `swift test --filter ImportTests`. Expected: build fails.
- [ ] **Step 3: Implement** the interfaces above. Update the existing tests: `start(x, with: .mac, ...)` becomes `start(x, uses: .both(.mac), ...)`; `answers.run = R` becomes `answers.run = { _ in R }` (the same for `chatgpt`); and each `Cleaner.Source(...)` built in a test gets `connected = { nil }` so no test reads the live connections.
- [ ] **Step 4: Run** `swift test`. Expected: PASS. Then run `swift run Recorder --selftest synthetic /tmp/x`. Expected: exit 0.
- [ ] **Step 5: Commit** "Clean up and finds ask the shared route, each pass on its own page's AI (ARI-505)", with the `docs/features/editing/items.md` rules for rules 4 to 6, a Decisions line, and a CHANGELOG line.

### Task 4: Scripts ask the route, and can stop learning

**Files:**
- Modify: `Sources/App/Prompter/ScriptMaker.swift:9-42` (`Source.run`, `Source.reader`) and `:305-315` (feedback and examples)
- Test: `Tests/RecorderTests/ScriptMakerTests.swift`

**Interfaces:**
- Consumes: `AIRoute.resolve(.scripts, ...)`, `AIRoute.model(.scripts, ...)`, `AIConnections.shared.connected`.
- Produces: `Source.run` resolves `.scripts`. `.use(.plan)` gives `ClaudeCode.run(model:)`. `.use(.chatgpt)` gives `Codex.run(model:)`. `.use(.claude)` gives `Claude.run(key:send:effort:"high", model:)`, throwing "Add your Anthropic API key in Settings, AI, Connections." with no key. Anything else throws `Trouble("Scripts need Claude or ChatGPT. Connect one in Settings, AI, Connections.")`. `Source.reader` returns the engine's `rawValue`. The log reads it, and `"plan"` and `"claude"` keep their old meaning where the log said `"key"`: map `.claude` to `"key"` so old and new logs agree. A new `static let learningKey = "scriptLearning"` (default true). With it false, `feedback: []` and `examples: []` are passed.

- [ ] **Step 1: Write the failing tests**:
  - `testScriptsNeedAConnection`: defaults `ai.default = ollama`, connected `[.ollama]`, so writing fails with a message containing "Connect one in Settings".
  - `testLearningOffSendsNoExamples`: `scriptLearning = false`, with ratings and a trained script in the log, so the captured system text has no `<earlier_feedback>` and no `<approved_examples>`.
- [ ] **Step 2: Run** `swift test --filter ScriptMakerTests`. Expected: FAIL.
- [ ] **Step 3: Implement** it. `ScriptMaker.Source.live` gains a `connected` closure like `Cleaner.Source`, and tests pass `{ nil }` or a set.
- [ ] **Step 4: Run** `swift test`. Expected: PASS.
- [ ] **Step 5: Commit** "Scripts use the AI picked for them and can stop learning (ARI-505)", with `docs/features/editing/script.md` (rules, Decisions) and CHANGELOG.

### Task 5: The AI tab, with a sidebar and pages

**Files:**
- Modify: `Sources/App/UI/AISettings.swift` (the tab, `AISettingsButton`, `RoomKeySettings`, `AIState`)
- Modify: `Sources/App/UI/AIYouSettings.swift` (split into `AboutYouView`, `InstructionsView(actions: [AIAction])` and `EditLearningView`; drop the three disclosure groups)
- Modify: `Sources/App/Editor/CleanUp.swift:379-510` (`CleanUpSettings` becomes the Clean up page body without the engine picker and key, `CodexModelPicker` and `OllamaSettings` become the shared `AIModelPicker`)
- Modify: `Sources/App/UI/ScriptSettings.swift` (export moves to Learning)
- Create: `Sources/App/UI/AIPages.swift` (`AIPage`, `AIConnectionsPage`, `AIUsesRow`, `AILearningPage`, `RoomPromptSettings`)
- Test: `Tests/RecorderTests/AIGuideTests.swift:381-400`, `Tests/RecorderTests/ScriptFileTests.swift:264-270`, `Tests/RecorderTests/ImportTests.swift:1173`

**Interfaces:**
- Consumes: `AIConnections.shared`, `AIRoute`, `AIFeature`, `ScriptMaker.learningKey`.
- Produces:
  - `enum AIPage: String, CaseIterable { case connections, about, cleanUp, fillers, scripts, transcripts, frame, claudeEdit, learning }` with `static let key = "aiPage"` and `title`. `transcripts` is listed only when `Bark.works` or stubbed.
  - `AISettingsButton(page: AIPage, label:)`, which saves the page, then opens the AI tab. `.gear` takes a page.
  - `AISettings(page: AIPage? = nil, height:, width:)`: a left `List` of pages (sections "Features" and "Learning" as in the spec sketch) and the page on the right, which scrolls.
  - `AIUsesRow(feature: AIFeature)`: a `Uses` picker with "Default (<default label>)" plus each connected engine the feature can use, except `.mac`. A `Model` picker for the engine in use (plan: `ClaudeCode.models`; claude: `Claude.keyModels`; chatgpt: Codex's list as `CodexModelPicker` loads it; ollama: `AIConnections.shared.ollamaModels`), bound to `AIRoute.modelKey(feature, engine)`. A line when the route says `.notOpen` or `.needsConnection` or falls back, with a button to `.connections`.
  - `AIConnectionsPage`: rows for Claude (plan state, plus the API key Save and Remove moved from `CleanUpSettings`), ChatGPT, Ollama and KIE (`RoomKeySettings` moved here). Then the Default AI picker bound to `AIRoute.defaultKey`, listing connected text engines (no `.mac`), and reading "Apple's AI (nothing else is connected)" and disabled when none is connected.
  - Page bodies: about = `AboutYouView`. cleanUp = `AIUsesRow(.cleanUp)`, `InstructionsView([.cleanUp, .cutAsked])`, the find-by-itself toggle and its text, the run log. fillers = `AIUsesRow(.fillers)`, `InstructionsView([.repeats, .fillers])`. scripts = `AIUsesRow(.scripts)`, content library, generation log Show in Finder, the How to link. transcripts = `TranscriptSettings`, `WordsSettings`. frame = the cost text, `RoomPromptSettings` (`TextEditor` bound to `roomPrompt`, showing `RoomJob.sent(words: "", prompt:)` when empty, with Reset), or a line and a Connections button with no KIE key. claudeEdit = `AgentSettings`. learning = `EditLearningView`, then the Scripts section (`Toggle("Learn from my scripts")` on `ScriptMaker.learningKey` with its text, Show in Finder, Export Training Data...).

- [ ] **Step 1: Update the picture tests.** `AIGuideTests.testShots` takes one shot per page (`"ai-\(page.rawValue)"`) with the stubbed defaults and `AIConnections` stubbed as connected. `ScriptFileTests` asserts that every page fits 640 x 560 without the sidebar scrolling. `ImportTests:1173` renders `AISettings(page: .connections, ...)`.
- [ ] **Step 2: Run** `swift test --filter AIGuideTests`. Expected: build fails.
- [ ] **Step 3: Implement** the views. All strings follow the spec. The text under each Connections row reuses today's Clean up wording for what is sent and who charges.
- [ ] **Step 4: Run** `RECORDER_SHOTS=/private/tmp/claude-502/s/029451929008/scratchpad/shots swift test --filter "AIGuideTests|ScriptFileTests"`. Expected: PASS. Then open every `ai-*.png` and check for clutter, clipping and stray em dashes.
- [ ] **Step 5: Commit** "AI settings: Connections first, a page for each feature, one Learning page (ARI-505)", with `docs/features/window.md`, `ai-instructions.md`, `agents.md` and `transcript.md` (rules, How to, Decisions) and CHANGELOG.

### Task 6: Gears, Options and help point to the pages

**Files:**
- Modify: every `AISettingsButton` call: `Sources/App/Editor/CleanUp.swift` (`.cleanUp`), `CleanUpKinds.swift` (`.fillers`), `EditorView.swift` (`.cleanUp`), `RoomPanel.swift` (`.connections` when there is no key, `.frame` elsewhere), `Prompter/GenerateScriptSheet.swift` (`.scripts`), `Transcript/TranscriptView.swift` (`.transcripts`), `UI/HowToCard.swift` (`.connections`)
- Modify: `Sources/App/Editor/RoomPanel.swift:308-326`: the Prompt disclosure becomes one line. With his own prompt: "Your own prompt is used." Without: "Change what KIE is told in Settings, AI, Frame expansion." Both lines have an `AISettingsButton(page: .frame)`. The description field is still disabled when his own prompt is used.
- Modify: `Sources/App/UI/HelpCatalog.swift` (the AI settings, Pick who cleans up, Connect Claude, Frame expansion and Generate Script entries say the new places), and `Tour.swift` if it names the AI tab layout
- Test: the existing `RoomFlowTests` and `HowTo` tests

- [ ] **Step 1: Make the changes**, then run `scripts/sync-help.sh`.
- [ ] **Step 2: Run** `swift test`. Expected: PASS. Run `grep -rn "Settings, AI" Sources docs | grep -v "Connections\|Clean up\|Scripts\|Frame expansion\|Transcripts\|Learning\|Claude edit"`. Expected: no line pointing at a place that is gone.
- [ ] **Step 3: Commit** "Every AI gear opens its own page; the expansion prompt lives in Settings (ARI-505)", with `docs/features/editing/rooms.md` (rules, How to, a Decisions line: the prompt editor moved to Settings and shows the standard room's prompt, and the description in Options still shapes the prompt when no own prompt is set), `docs/FEATURES.md` lines, CHANGELOG, and the What's new entry for the next version.

### Task 7: Check, ship, install

- [ ] **Step 1:** Run `swift test` and `swift run Recorder --selftest synthetic /tmp/x`. Expected: both pass.
- [ ] **Step 2:** Have one fresh reviewer read the whole branch diff against the spec, then fix what it finds.
- [ ] **Step 3:** Update `docs/ARCHITECTURE.md` (the Assist row names `AIRoute`, the UI row names `AIConnections` and `AIPages`) and `docs/CAPABILITIES.md`, marking Tested only what tests cover.
- [ ] **Step 4:** Push, open the PR, merge it to main, then run `scripts/bundle.sh` to install the app.
- [ ] **Step 5:** Mark ARI-505 Done with the commits.
