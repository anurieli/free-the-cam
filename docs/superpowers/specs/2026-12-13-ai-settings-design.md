# AI settings: one place to connect, a page per feature, one shared AI layer

Linear: ARI-505. Branch: `ariel/ari-505-ai-settings`.

## Why

Right now the AI settings are one long scrolling page that grew a section at a time. Claude shows up in three places (sign-in status, an API key box hidden inside Clean up, and the Connect buttons under Let Claude edit), and the KIE key is at the very bottom. One picker, under Clean up, decides the AI for Clean up, Fillers and Repeats. Scripts ignore it and go to the Claude plan unless the Claude key is picked. Each AI has one model setting shared by every feature. Prompt editing is in three different places, and learning is in two. Every gear in the app opens the top of the same page.

Ariel wants more control in fewer places: connect each AI once, at the top, and see whether it is connected. After that, every place that picks an AI or a model shows only what is connected. Each AI feature gets its own page with its own AI, model, prompt and settings, and learning gets one page. The plumbing behind it gets cleaned up the same way, so every feature asks for AI through one path.

## Goals

- One Connections page, first in the AI tab. It is the only place to connect, sign in to or add a key for Claude (plan or API key), ChatGPT (plan), Ollama and KIE, and each one shows whether it is connected.
- A list on the left of the AI tab: Connections, About you, one page per AI feature, Learning.
- Every AI and model picker lists only AIs that are connected and can do that job.
- One default AI, set on Connections. Each feature uses the default unless it is switched to another AI on its own page.
- Apple's AI is not a choice. It is used only when nothing else is connected (Ariel, 2026-12-13: "default to Apple if there's no other AI there").
- Each feature's page holds everything about it: AI, model, prompt or instructions, its switches, its log, and its How to link.
- One Learning page for every feature that learns: editing (Learn from my edits) and scripts (ratings, Train on this, export).
- Every gear opens the page for its own feature.
- One shared AI layer in code. Every feature asks it for an answer and says which feature it is. It knows what is connected and what each feature uses.
- Everything picked today carries over. No one has to set anything up again.

## Non-goals

- No new AI providers, and no new AI features.
- No change to what any AI is told, except where a prompt moves to a new place to edit it.
- No change to transcription engines (Bark and Apple's transcription stay as they are). Transcripts get a page, but Apple's transcription is not the same thing as Apple's AI.
- No change to how Claude edit (MCP) works, only where its settings live.

## Anti-goals (a failure even if it works)

- A feature silently sends text to an AI the person did not pick, or to one that costs money when they expected free.
- Someone who had everything working opens the app after the update and finds their AI, model, key or prompt reset.
- The tab gets harder to scan: more scrolling, more buttons, settings shown that don't matter (against the AGENTS.md "Keep the window simple" rule).
- A second place to connect an AI comes back later.

## Constraints

- Hard rules from AGENTS.md hold. No em dashes in UI text. `docs/CAPABILITIES.md`, `docs/FEATURES.md`, the `docs/features/` pages (with a Decisions line), `CHANGELOG.md` and the help catalog change in the same commits. Run `scripts/sync-help.sh` after help text changes.
- Tests never make sound.
- The Settings window is a SwiftUI `Settings` scene with General, AI and Notes tabs (`SettingsTab`, `AISettings.swift`). The AI tab becomes a split view with a sidebar inside that tab. General and Notes stay as they are.
- Picture tests (`testShots`) take shots of the AI tab with `stubbed` data, so each new page needs a stubbed state.
- Not every AI can do every job:
  - Ollama works in 12,000-character pieces, so it cannot write scripts (the script prompt can be up to 400,000 characters).
  - Apple's AI only answers short fixed questions. It can find repeats, slips and one named subject. It cannot write scripts, and it does not use About you or the editable instructions.
  - Claude plan, Claude key and ChatGPT plan can do every text job.
  - Frame expansion only uses KIE.
- Connection checks run programs (`claude auth status`, `codex login status`) or call Ollama. They must not block the window, and they run again when the app becomes active, as today.

## Approaches considered

1. **One default AI on Connections, with a switch on each feature page (picked).** One choice covers most people, and anyone can still send scripts to Claude while Ollama does fillers. It is my call, made after Ariel said "whatever you think".
2. **An AI picker on every feature page and no default.** The most control, but six pickers to set on day one, and a new connection changes nothing until each feature is switched.
3. **One AI for everything (today's model, made honest).** The simplest, but it can't give Ollama the small jobs and Claude the scripts. It doesn't give the control Ariel asked for.

## The design

### What the person sees

```
Settings  [General] [AI] [Notes]

AI  ┌──────────────────────┬────────────────────────────────────────┐
    │ Connections          │ Claude          ✓ Plan (Claude Code)    │
    │ About you            │                 API key: Saved [Remove] │
    │ ── Features ──       │ ChatGPT         ✓ Plan (Codex)          │
    │ Clean up             │ Ollama          Not open                │
    │ Fillers and repeats  │ KIE             ✓ Key saved [Remove]    │
    │ Scripts              │                                         │
    │ Transcripts          │ Default AI   [Claude, with your plan ▾] │
    │ Frame expansion      │ Nothing connected? Apple's AI is used   │
    │ Claude edit          │ for what it can do.                     │
    │ ── Learning ──       │                                         │
    │ Learning             │                                         │
    └──────────────────────┴────────────────────────────────────────┘
```

**Connections**
- One row for each of Claude, ChatGPT, Ollama and KIE, with its state: Connected, Not signed in (plus the one line saying what to type), Not open, or Not on this Mac. These words already exist in `AIState`.
- Claude's row covers both ways in: the plan (Claude Code, signed in or not) and an API key (Save or Remove, in the keychain). Either one, or both, makes Claude connected. The API key box moves here from Clean up.
- KIE's row has its key (Save or Remove), moved here from Frame expansion.
- Default AI: a picker listing only connected text AIs: "Claude, with your plan", "Claude, with an API key", "ChatGPT, with your plan", "Ollama". When none is connected it reads "Apple's AI (nothing else is connected)" and can't be changed.
- The text under each row says what leaves the Mac and who charges for it. The wording comes from today's Clean up texts.

**About you**: the About you box as it is today, on its own page.

**Each feature page** has the same top:
```
Uses   [Default (Claude, with your plan) ▾]     Model [Opus ▾]
```
- `Uses` lists Default plus each connected AI that can do this job. Picking Default follows the Connections choice.
- `Model` lists the models of the AI in use (Claude plan: opus, sonnet, haiku; Claude key: Opus, Sonnet; ChatGPT: Codex's list; Ollama: its installed models). It is hidden for Apple's AI and KIE.
- If the AI picked for a feature gets disconnected, the feature falls back to the default, and if that is disconnected too, to Apple's AI where it can do the job. The page says so in one line ("Claude isn't connected, so this uses Apple's AI"). A feature Apple's AI can't do (Scripts) says it needs a connection, with a button to Connections.

Pages:
- **Clean up**: Uses and Model. Instructions for Clean up and for Cut what I ask (Edit, Reset to default). Find repeats as soon as a take is ready. The run log. How to link.
- **Fillers and repeats**: Uses and Model, a separate choice from Clean up (Ariel: "for each one, you could pick your own"). Instructions for Repeats and for Fillers. The repeat window and likeness (`repeatWithin`, `repeatAlike`) stay where they are, in the Clean up gear in the editor, because they are about one take's run, not about the AI.
- **Scripts**: Uses and Model (Claude and ChatGPT only). Content library folder. Generation log Show in Finder. How to link. Export Training Data moves to Learning.
- **Transcripts**: Transcripts use (Bark or Apple's), shown only when Bark works, as today. Words to get right.
- **Frame expansion**: what it costs and what is sent (today's text). The prompt editor and its Reset, moved from the Expansion tab's Options. Options there gets a link to this page in place of the editor. Shown only when KIE is connected; otherwise one line and a button to Connections.
- **Claude edit**: the Connect and Disconnect buttons for the Claude app and Claude Code, and the two switches, as today.

**Learning**: one section for each feature that learns.
- Editing: Learn from my edits switch, Show, Clear, count kept (today's).
- Scripts: a switch, Learn from my scripts (new, on by default). Off means neither past Good and Bad ratings nor scripts trained on are sent to the writer. The generation log is still kept, because it is the record of every run and what Export reads. Show in Finder, Export Training Data.
- Words to get right additions are listed as part of Editing, as today.

**Gears**: each `AISettingsButton` in the app names its page: the Clean up gear opens Clean up, the Generate Script gear opens Scripts, the Expansion panel gear opens Frame expansion, the transcript gears open Transcripts, the How to card's opens Connections.

### Behind the screen

One shared layer in `Assist` (the name is the builder's call; `AIRouter` below):

- `AIEngine`: claudePlan, claudeKey, chatgpt, ollama, apple. Replaces `CleanUpWith`, which today lives in the editor.
- `AIFeature`: cleanUp, fillersAndRepeats, scripts. Each says which engines can do it.
- Connections: one shared object that checks each engine's state (today's `AIState.look()` and `OllamaSettings.look()` checks, done once and shared), and publishes it so every picker and the router read the same answer.
- Stored choices: `ai.default` (engine, missing means not picked), `ai.<feature>.engine` (missing means Default), `ai.<feature>.<engine>.model` (the model a feature uses with that engine). The Model picker on a page changes only that feature. A feature with no model saved uses the engine's old global model (`claudeModel`, `claudeKeyModel`, `codexModel`, `ollamaModel`), then the engine's own default. The router passes the model in; the engines stop reading those global keys themselves.
- `AIRouter.run(for: feature)` returns the `ClaudeCode.Run` to use (the shared `(system, text, schema) -> Data` shape all four text engines already produce), plus which engine and model it resolved to for the logs. Apple's AI keeps its own path (`OnThisMac.ask`), and the router tells the caller when Apple's AI is the one to use.
- `Cleaner.Source.reader(_:)`, the Clean up log's engine and model info, and `ScriptMaker`'s `run` all go through the router. Scripts stop reading the Clean up choice.
- Keys stay in the keychain (`ClaudeKey`, `KIEKey`), unchanged.

### Rules the router follows

1. **Which AI a feature uses.** The feature's own pick if it has one and it is connected. Otherwise the default if it is picked, connected and can do the job. Otherwise, with no default picked, the first connected AI that can do the job, in this order: Claude plan, ChatGPT plan, Ollama, Claude key. The key comes last because Anthropic charges it. Otherwise Apple's AI, if it can do the job. Otherwise the feature says it needs a connection, with a button to Connections.
2. **Scripts on Default** follows rule 1, but never lands on the Claude key unless the person picked the key (for Scripts or as the default). This is because a script prompt can be very large.
3. **Connected** means the last Connections check, which runs when the window opens and when the app comes back to the front. A run that fails is reported as it is today. It never makes the feature switch AI.
4. **Falling back never moves text off the Mac when the person picked an AI that keeps it on the Mac.** If a feature (or the default) is set to Ollama and Ollama isn't open, the feature says so ("Ollama isn't open") and doesn't run. It doesn't fall back to Claude or ChatGPT. Falling back to Apple's AI is always allowed.
5. **Runs nobody clicked** (Find repeats as soon as a take is ready) keep today's consent rule. They send text off the Mac only with an AI the person chose: picked as the default, picked for that feature, carried over from an old explicit pick, or used once with a click (`cleanUpUsed`). An AI reached only by rule 1's order, or by falling back, never counts. In that case the find runs with Apple's AI, or waits for a click. A click is consent, as it is today.
6. **One Clean up run uses two pages.** Each pass goes to the AI of the page whose instructions it uses. Slips and repeats found by the general read (Clean up instructions) go to the Clean up AI. The filler read goes to the Fillers and repeats AI, and so does the retake read (Repeats instructions). The run log and the "Read by ..." text name the AI and model for each pass.

### Carrying old choices over (once, at first launch of the new version)

- `cleanUpWith` becomes `ai.default`, and Clean up and Fillers and repeats both keep using Default. A `cleanUpWith` that was set counts as the person's choice for rule 5. If it was `mac`, the default stays unpicked: a click uses rule 1's order, and runs nobody clicked stay on Apple's AI until the person picks a default or clicks. Nobody who chose Apple's AI starts sending text by themselves.
- Scripts: if `cleanUpWith` was `claude`, Scripts gets `claudeKey`; otherwise Scripts gets `claudePlan` if connected. That is exactly what scripts did before.
- `claudeModel`, `claudeKeyModel`, `codexModel`, `ollamaModel` become the per-engine models.
- `roomPrompt` stays where it is; only its editor moves.
- The old keys are left in place (not deleted), so going back a version still works.

### Docs and help in the same commits

`docs/features/editing/ai-instructions.md`, `items.md`, `script.md`, `transcript.md`, `rooms.md`, `agents.md` and `window.md`: rules, How to and a Decisions line each. `docs/FEATURES.md` lines, `docs/CAPABILITIES.md` via `scripts/sync-help.sh`, the HelpCatalog entries that say where things are ("Click the gear at the top, then AI..."), `CHANGELOG.md`, and a What's new line.

## Left to the builder

- Type and file names, and whether `Cleaner.Source` keeps its test seams as they are or takes the router in.
- How the sidebar is built (a `NavigationSplitView` in the tab, or a plain `List` and a detail pane), as long as it fits the current Settings size and the `fit` scaling.
- Order of work, as long as each commit builds, `swift test` passes and the selftest runs.

## My calls (Ariel left the how to me)

- Default AI plus a per-feature switch, not a picker on every page.
- Apple's AI is never picked. It is only the fallback when nothing is connected, and only for what it can do.
- Fillers and repeats is one page with one AI choice, apart from Clean up. Fillers and Repeats are not split, because they run together and share their run.
- Scripts offers only Claude and ChatGPT, because Ollama and Apple's AI can't take a script prompt.
- KIE is on Connections, because it is a key you connect, even though only Frame expansion uses it.
- A new switch to stop scripts learning (ratings and Train on this), so Learning has one switch per feature.
- With no default picked, a click uses the first connected AI: Claude plan, ChatGPT plan, Ollama, then the Claude key.
- Falling back never takes text off the Mac when the pick was Ollama, and runs nobody clicked only send with an AI the person chose (rules 4 and 5).
- Each Clean up pass goes to the AI of the page whose instructions it uses, and the model is per feature.
- Old settings are copied, never deleted.
