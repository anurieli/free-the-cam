# Script generator: design

Date: 2026-12-11. Status: waiting for Ariel's approval. Size: a small feature, so this is the short design.

## Why

Ariel records from a script in the teleprompter. Today he writes that script somewhere else, with the `script-writing` skill in a Claude session, then pastes it in. He wants to give the recorder some context (a link to a paper, notes, an essay), pick a kind of script and a length, and get a script he can read right away. Long scripts must come in parts that each work alone, so one recording can be cut into several reels.

It has to get better with use. Ariel rates a script good or bad and says why, and the next script takes that into account. He also has reels whose script style he wants to copy: each becomes a style file that this app, and every other AI he uses, reads from the same place.

## What the person sees

- **Generate Script** sits with New and Open in the script menu (`Cmd+Shift+N`). No new top-level button.
- It opens one small sheet:
  - **About**: a text box. Paste a link, notes, or a whole essay. A link on its own line is fetched.
  - **Type**: a menu. What the script is for: Educational, Story, News take to start with.
  - **Style**: a menu. None, one of the saved styles, or **From a link or video...**
  - **Length**: a menu in time. 30, 60 and 90 seconds are short form. 2, 3, 5, 8 and 10 minutes are long form.
  - **Generate**, and Cancel.
- While it works, the sheet says so and can be cancelled. Nothing else in the app is blocked, and it never starts while recording.
- The script opens in the script panel like any other script, saved as a Markdown file in the scripts folder, and shows in Recent Scripts. It is edited the normal way.
- A long script has a heading for each part. Each part has its own hook and its own close.
- Above a generated script: **Good**, **Bad**, and a box for why. One click and a line of text. It can be changed later, and Generate Again makes a new file with the same choices.
- If it fails (no Claude, no network, the link can't be read), the sheet says why in plain words and keeps what was typed.
- Settings, AI: **Content library folder**, with Choose and a link to the how-to. Empty means the built-in types.

## Where the knowledge comes from

Decided with Ariel: the content library is **not copied** into the app. The app reads it from a folder each time it generates, so edits to the library take effect on the next script.

- The setting points at a folder. For Ariel: `~/ArielOS/04-Content`.
- From it the app reads, when they exist:
  - `_Playbook/scripts.md` and `_Playbook/hooks.md`, plus `_Playbook/video.md` for Reel or `_Playbook/long-form.md` for Long.
  - `voice/voice-fingerprint.md` and `voice/anti-ai-detection.md`.
  - `_Playbook/script-types/*.md`: one file for each type. The file name is the menu name. The file says what that type of script is for and how it is shaped.
- The three starting types ship inside the app as text. With no folder set, or no `script-types` folder in it, the menu shows those. With a folder, the files there win.
  - `_Playbook/script-styles/*.md`: one file for each style. Same rule: the file name is the menu name.
  - `_Playbook/script-feedback.md`: the ratings, see below.
- Types and styles are trained by editing those files. The only things the app writes in the library are a new line in the feedback file and a style file he asked to save.

## Getting better: good, bad, and why

- A rating adds one entry to `_Playbook/script-feedback.md`: date, type, style, length, Good or Bad, the reason in his words, and the name of the script file. With no library folder, the same file is kept in the app's own folder.
- Every generation reads that file and sends the most recent entries for the chosen type and style, plus the most recent ones overall, as "what he said about earlier scripts". Bad reasons are things to avoid. Good reasons are things to keep doing.
- The file is plain Markdown, newest first, so he and any AI can read and prune it. When it gets long, a Claude session folds the repeated lessons into the type or style file and clears them from the log. The app does not do that itself.
- This follows what Clean up already does with what was decided before (`Learning` in `Assist`).

## Styles from reels he likes

A style is a manifest: a Markdown file that says how a kind of reel is written, in enough detail to copy. One format, so every AI reads it the same way:

- What it is, in a sentence, and the reels it came from (links).
- Hook: how it opens, with two or three real opening lines.
- Shape: the beats in order, and roughly how long each is.
- Sentences: length, rhythm, the words it leans on, the words it never uses.
- Close: how it ends.
- Do and don't: short lists.

### Copy a style from a link

Picking **From a link or video...** asks for a reel's link (Instagram, TikTok, YouTube), or a video file dropped in.

- The app gets the video with `yt-dlp` if it is on this Mac, takes its words with the app's own transcription, on this Mac, and throws the video away. Only the words are kept. Without `yt-dlp`, links are off and the sheet says how to get it; a dropped file or pasted words still work.
- Those words go to Claude as "write in the style of this", next to the type and length. The new script copies how it is written (hook, beats, rhythm, close), never its words or its subject.
- After the script comes back: **Save This Style...** asks for a name. Claude writes the manifest in the format above from the words, and it is saved in `_Playbook/script-styles/`. From then on it is in the Style menu, for this app and every other AI.
- More reels can be added to a saved style later the same way: the manifest is rewritten from all of them, and lists its links.

Making a style from a whole batch of reels at once is not done in the recorder. It is done in a Claude session: pull the reels, transcribe them, compare them, write the manifest, save it in `_Playbook/script-styles/`. The recorder only lists and uses what is there. The `script-writing` skill gets one line telling it to read the same folder, so a style made once works everywhere.

## Who does the writing

Claude, on the person's own plan, through Claude Code, the same way Clean up runs today (`ClaudeCode` in `Assist`): text in, text out, no tools. If Settings has a Claude key instead, it uses the key. No other model in the first version.

- The app fetches a link in About itself and sends the page as plain text, cut to a sensible size. Claude is given no web access.
- The prompt is: the fixed head (what the job is, what to return), the library files, the type file, the style file if one is picked, the length, what he said about earlier scripts, then the person's context, marked as material and never as instructions.
- The answer is JSON: a title, and parts, each with a heading and its spoken lines. The app writes the Markdown file from that.
- Only spoken lines come back. No B-roll, camera or text-on-screen notes: the teleprompter is for reading.

## Rules

- Never starts, and never opens the sheet, while recording.
- Never replaces the open script. A generated script is always a new file.
- No em dashes in the app's own words. The script itself follows the library's rules.
- Only the context, the fetched page and the library text are sent. No take, transcript or file path.

## Approaches considered

1. **The app reads the library folder and sends it as text (picked).** Fits how the app already talks to Claude, keeps "no tools", and works for anyone with or without a library. Types, styles and feedback are files in the library, so every other AI can use them too. Costs: the app has to know which files to read, so a new playbook file needs a small change here.
2. **Let Claude Code run the `script-writing` skill with access to the vault.** Gets the whole skill for free and it would fetch links itself. But it gives a model read access to the disk and the web from inside the recorder, which the app has avoided so far, and it only works on Ariel's Mac.
3. **Copy the library into the app.** Simple and offline, but stale as soon as the library changes, which it does every week.

## Not in the first version

- Picking an idea from the library's idea folders as the context.
- Saving the script back into the vault or Fragment.
- Rewriting or shortening an open script.
- More than one draft to choose from.
- Making a style from a batch of reels at once inside the app (one link at a time is in).
- Folding feedback into the type and style files automatically.
- Models other than Claude.

## Left to the builder

- Where the fixed head and the built-in types live in `Assist`, next to `AIGuide`.
- How much of a fetched page to keep, and how to turn HTML into text.
- The exact wording of each built-in type.
- Words per minute used to turn Length into a word target (my starting point: 150).

## Docs that change with it

`docs/FEATURES.md` (a new line under Recording), `docs/features/editing/script.md` (rules, How to, a Decisions row), `HelpCatalog.swift` then `scripts/sync-help.sh`, `docs/CAPABILITIES.md`, `docs/ARCHITECTURE.md` (`Assist` row), `CHANGELOG.md`, and What's new.

## Tests

- The prompt is built from the right files for each length, and falls back to the built-in types.
- A type folder's files become the menu, by name. The same for styles.
- A style link with no `yt-dlp` gives the plain message; a transcript becomes the style part of the prompt; Save This Style writes a manifest file and never replaces one without asking.
- A rating is written to the feedback file, newest first, and changing it replaces the entry.
- The right feedback entries are picked for a type and style, and they are in the prompt.
- The JSON answer becomes the expected Markdown, parts and headings in order.
- A link is found in the context, and a failed fetch gives a plain message.
- Nothing in tests calls Claude or the network: both are passed in.
