# Sound tab: make your voice sound like a podcast you pick

Date: 2026-12-09. Status: draft, waiting for Ariel's approval.

## Why

Ariel records talking-head videos in Free the Cam and wants them to sound as good as the top YouTube podcasts. Clean (Remove noise) already cuts rumble and room noise, evens the level and sets about -14 LUFS, but it does nothing to the tone of the voice.

We measured three references (Nate Herk, Alex Hormozi, Huberman Lab) against his Dec 8 take. His room is quieter than all three (45 dB below his voice, against 23 to 36). The gap is tone: a boxy bump at 315 to 500 Hz, little chest under it, and less presence (2.5 to 4 kHz) and air (6 to 10 kHz) than Nate Herk. A throwaway test matched 30 seconds of his take to each reference. He picked **Like Nate Herk**: fuller chest, less box, much more presence and air, level held very flat. The test files are in `~/Downloads/sound-references/examples/`.

The three references sound very different from each other, so there is no single "pro" sound. The person picks one, and can make their own.

## Goals

- A **Sound** tab in the editor, beside Color, that changes how the voice sounds with one click on a preset.
- Presets that come with the app, and the person's own: made from a recording they drop in, or saved from settings they adjusted. Any name. Rename and delete.
- A preset made from a recording keeps only measurements, never the recording's audio.
- Matching adapts to each take: a preset stores the sound to aim for, and the app measures each take's voice and works out the EQ that gets it there. The same preset sounds right on a different mic.
- What plays in the editor is what exports.

## Non-goals (for this version)

- Changing the sound while recording, or in the headphones while recording.
- Removing echo (dereverb), or AI voice enhancement that rebuilds the voice.
- A different sound for one part of a take (Color has This part; Sound does not, yet).
- Music, mixing several voices, or the second camera's sound. The voice is always the mic recorded here.
- Agent tools (`get_sound`, `set_sound`). Later, like `get_color` and `set_color`.

## Anti-goals (a failure even if it works)

- The original recording is changed in any way, or the voice drifts out of sync with the picture.
- Louder and brighter turns into harsh, hissy "s" sounds or pumping.
- A very flat level brings the room up between words. In the test, Like Nate Herk raised the room from 33 to 24 dB below the voice. Clean's room gate must stay in front of the compressor.
- The editor plays one sound and the export has another.
- A new button in the bottom row beyond the one Sound button. Options appear only when they matter.

## Hard constraints (from AGENTS.md)

- Never overwrite or change a recording. The processed voice is a separate file in caches, the same length as the original, like Clean's today.
- Tests and builds make no sound on the Mac. Anything processed in tests is rendered to a file only.
- No em dashes in UI text.
- Every change people can see updates `docs/features/` (a new page, `docs/features/editing/sound.md`), `docs/FEATURES.md`, `docs/CAPABILITIES.md` (Tested only when it was), `docs/FORMAT.md` for the saved file, the help catalog (then `scripts/sync-help.sh`), the README's What it does, and `CHANGELOG.md`.

## Approaches considered

1. **A target sound made from a recording, matched per take (picked).** A preset holds a tone curve to aim for, how even the level is, and the loudness. The app measures the take's own voice and sets the EQ to close the gap. This is what Ariel asked for, and the test showed it lands within about 2 to 3 dB.
2. **Fixed presets only.** Three hand-tuned EQs. Quicker to build, but he can't add his own references, and a fixed EQ sounds different on every mic.
3. **Shaping the sound while recording.** Ruled out: the recording is never changed.

How the processed voice is made (my call, Ariel handed over the how): **offline, the way Clean works now.** The voice is processed into a cached WAV, and playback and export both use that file. That keeps playback and export identical by construction. The other way, live processing during playback plus a separate export path, feels instant on every slider move, but two paths have to stay in step forever. A 10-minute take processes in a few seconds, so the wait is short. If slider changes feel slow, the builder may process the stretch around the playhead first.

## How it works

### What a sound is

A **sound** is:

- `target`: the tone to aim for, as third-octave levels from 50 Hz to 16 kHz in dB, measured over speech only and set so 300 Hz to 3 kHz averages 0 (as in the test's `measure.py`).
- `evenness`: how hard the level is held, from 0 to 1, as a compressor amount, not a level spread to hit (my call: what Ariel heard is the compressor, and a spread measured over a 30-second clip and over a whole episode can't be compared). 0 is Clean's own compressor as today; it never gets less even than Clean. Bright and even is the setting Ariel picked in the test (`acompressor` threshold 0.05 after the voice is brought to -20 LUFS, ratio 4, attack 5 ms, release 120 ms, knee 4: see `make_examples.py`). Lean and Warm use the test's settings for Hormozi and Huberman. From a recording estimates the amount from the speaking-level spread, measured as the middle value over 60-second windows so the length of the file doesn't change it.
- `loudness`: the LUFS to aim for. -14 unless the person sets another.
- `strength`: 0 to 1, how much of the tone change and the evenness to use. 1 when picked.
- `adjust`: the person's own changes on top, in dB, for six regions: Rumble (below 100 Hz), Body (125 to 250 Hz), Box (315 to 500 Hz), Clarity (630 Hz to 1.6 kHz), Presence (2 to 4 kHz), Air (5 to 10 kHz). 0 if missing.

### From a sound to the voice

The test's code and numbers are in the repo, in [2026-12-09-sound-tab-research](2026-12-09-sound-tab-research/): `measure.py` (how a tone is measured), `make_examples.py` (how the test clips were made), `references.json` (the three references and Ariel's take) and `test-clips.json` (what the clips measured). The built-in presets take their targets from `references.json`. The Swift measuring must match `measure.py` exactly (50 ms frames, the speech gate, 4096-point windows over speech only, the band edges, the 300 Hz to 3 kHz reference), checked by a test on a fixture, or every EQ is off by a fixed amount.

1. Clean's steps run first: the rumble cut and the room gate. With a sound on, the sound's compressor takes the place of Clean's. Picking a sound turns Clean on. Turning Clean off turns the sound off too, and says so.
2. The take's voice is measured once (tone over speech, as for the target) and the result is kept in the take's cache.
3. EQ = target minus the take's tone, smoothed over neighbouring bands, held between -6 and +6 dB, left at 0 below 100 Hz and above 12.5 kHz, times strength, plus adjust.
4. A compressor sets the evenness, then the level is brought to the loudness, with a ceiling of -1 dBTP.
5. The result is measured once more and the EQ corrected once, inside the same limits (±6 dB, smoothed). On a real take the match stays within those limits even where that leaves it short (Ariel's take wants about +11 dB at 100 Hz; it gets 6). That is what he heard and picked, and harsh "s" sounds are worse than a near miss (my call).
6. Harshness guard: when presence or air is raised, a de-esser keeps "s" sounds from going over what they were before the boost. The builder picks the exact method.

The processed voice is cached under a name that includes the original's name, its size and a fingerprint of the sound, as Clean does with `voice1` today. A version bump in that name throws away old caches when the processing changes.

### Presets

- Built in, with plain names: **None**, **Bright and even** (from the Nate Herk measurements), **Lean** (Hormozi), **Warm** (Huberman). Built-in presets carry no creator's name.
- The person's own: **From a recording** takes a dropped or chosen audio or video file, measures its speech, and saves a preset named after the file, which they can rename. If the file has too little clear speech (under 30 seconds of it, or under 40% of the file), it says so and saves nothing. Music is not told apart from talking. Only the first 20 minutes are read.
- **Save as preset** saves what is set now (target, evenness, loudness, adjust) under a name they type.
- Right-click a preset: Rename, Delete. Delete asks first, and Undo in the panel brings it back while the panel is open. Built-in presets can't be renamed or deleted.
- A take keeps its own full copy of the sound, not a link to the preset. Renaming or deleting a preset never changes a take.
- **Use for new takes** (Ariel confirmed, 2026-12-09): one preset can be the default, and every new take, recorded or imported, starts with it and with Clean on. Off until he sets it. The default is kept in the app's settings as the preset's name, `soundForNewTakes`. A take gets its own copy when it is made, so changing the default later never changes takes that exist. Deleting or renaming that preset clears the default or follows the new name. The tile of the default shows that it is. In Advanced, the switch reads "Use for new takes" and "Stop using for new takes".

Presets live as one JSON file each in `~/Library/Application Support/Free the Cam/Sounds/`, under the same rules as the LUTs folder: never overwrite, a clashing name gets a number, no folders or leading dots in a name, a file that can't be read is skipped.

### The Sound tab

Opens at the right, like Color, beside Items and Transcript, and never covers the picture down to 800 by 600. The Sound button sits next to Color in the bottom row. The Remove noise switch stays where it is.

```
Sound                                      [?]
┌───────────┐ ┌───────────┐
│ None      │ │ Bright    │   each tile: name and a small
│           │ │ and even ✓│   curve of what it does to
└───────────┘ └───────────┘   this take's voice
┌───────────┐ ┌───────────┐
│ Lean      │ │ Warm      │
└───────────┘ └───────────┘
┌───────────┐ ┌───────────┐
│ Nate Herk │ │ + From a  │   the person's own, then
│ (yours)   │ │ recording │   the drop target
└───────────┘ └───────────┘
Strength  ───────●──
▸ Advanced
    Body  Box  Clarity  Presence  Air  Rumble  (sliders, ±6 dB)
    Evenness   Loudness
    Save as preset    Use for new takes    Reset
```

- Clicking a tile applies it. Hovering changes nothing. While the voice is processing, the tile shows that it is working, and the old sound plays until the new one is ready.
- Hold a key to hear the voice without the sound (Color uses backslash; the builder picks one that doesn't clash). Never saved.
- Sliders and strength: one drag is one undo step. Double-click puts a slider back.
- Everything is saved with the edit and can be undone.

### What is saved

`timeline.sound`, beside `timeline.clean`: `{target, evenness, loudness, strength, adjust, name}`, where `name` is only for display. Missing means no sound. Older versions ignore it and drop it when they save, and play the voice with Clean only. FORMAT.md gets the entry, marked new in the version it ships in.

### Export

Every export with the voice (MP4, MOV, voice only, the for-Claude package) uses the processed voice, like the clean voice today. The raw package keeps the untouched recording and adds `sound.json` with the take's sound, like `color.json`.

## Faster sliders (added 2026-12-10, after Ariel's first try)

Ariel, trying 1.37: moving several Advanced sliders felt dead, then everything landed at once. Cause: every release remade the whole voice (about 4 s on his 10.6 min Dec 8 take), and each release waited for the one before.

Approved design:
- While a slider moves, playback changes at once as a close preview: Rumble, Body, Box, Clarity, Presence, Air, Strength and Loudness, and the tone part of a tile switch. The preview is an EQ and gain on top of the voice that is playing, the difference between the sound asked for and the sound that voice was made with. Editor playback only; never in an export.
- On release the exact voice is made in the background and swaps in; the preview then has nothing left to add. It should sound the same.
- A newer change stops the one being made at once; the newest is made next. No pile-up.
- A small "Updating" mark beside the sliders while the exact voice is being made.
- Ariel, same day: "It should do the next 10 seconds instantly, and then every time you move another one, it should just add that." So every change, Evenness and tile switches included, is made exactly for the next 10 seconds from the playhead first (well under a second), and plays from there; playback keeps being made ahead of the playhead in short stretches while the whole voice is made behind. The EQ and gain preview still answers instantly while a slider is being dragged. A short stretch must match the whole voice (tone and loudness within 0.5 dB), so the swap to the whole voice is not heard.
- No preview while peeking, with Voice off, or when the playing voice has no sound yet (the first pick).

Anti-goals: clicks or dropouts when values change; any change to an export or a saved file; sound from tests.

## Left to the builder

- The exact EQ (fixed bands, a linear-phase FIR, or AVAudioUnitEQ offline), the compressor and the de-esser, as long as the result is the same length and in sync.
- Where the processing code lives in `Render`, and how it shares code with `VoiceCleaner`.
- The key for hearing without the sound.
- How the tile curves are drawn.
- Whether to process the stretch around the playhead first.

## Checks

- `swift test`: on a synthetic speech-like signal built so its target is reachable inside ±6 dB, a sound lands within 1.5 dB of its target from 125 Hz to 10 kHz; the Swift measure matches `measure.py` on a fixture to 0.2 dB; the original file's bytes are unchanged; the output has the same number of samples; true peak stays under -1 dBTP; presets save, rename, delete and refuse bad names; a take with a deleted preset still plays its sound.
- `swift run Recorder --selftest synthetic /tmp/x` still passes.
- By ear (Ariel): his Dec 8 take with Bright and even and with his own Nate Herk preset, in the editor and in an exported MP4.
