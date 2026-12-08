# Transcript

Cut the video by deleting words.

## Rules

- It is made on the Mac, by Bark unless Apple's was picked in Settings. Bark is downloaded the first time someone asks for a transcript, never by itself, and after that nothing goes over the internet. Without macOS 15 and an Apple chip it's Apple's, which needs macOS 26.
- Make it again replaces a transcript. Cuts are times, so they stay. If it fails, the old one stays.
- The words on the recording bar are Apple's, which hears as you talk.
- Cut words stay, crossed out. Clicking one puts it back.
- Filler words are shown before any is cut.
- Its text can be 9 to 40 points. The size is kept.
- Cutting a word cuts that word, and not the silence before it.
- Words are put onto their sound when they come in, in one place (`WordTimes.settled`), and not saved: the saved transcript keeps the model's times. A word with (nearly) no sound in its own range moves to the nearest edge of sound within half a second, the following onset winning when about equally near. A word that already has sound stays, except for a share of the sound with a moved neighbor, by letter count. Order, count and text never change, and no word is left with no length. A word with no sound near stays. The peaks may come after the words, so whichever is later does it. It uses the same quiet level as the pause finder.
- Cuts made from silence (Pause) hold no speech, so they never cross out a word, and they never hide one. Cuts made by hand or for fillers and repeats do. Clicking a crossed-out word takes it out of every cut over it.
- A cut that begins in one recording and ends in the next is one cut in the take's time: it plays nothing in either, and strikes the words in both.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Cutting a word also took the silence before it. | A word starts where its sound starts. |
| 2026-12-07 | The text was very big, and could not be made smaller. | Buttons for smaller and larger text, here and above the script. |
| 2026-12-07 | Apple's transcript left out ums and words said twice, which are what people want to cut. | Bark 3.0, a Parakeet model that keeps them, through FluidAudio. On a real 17-minute take it found 5 ums to Apple's 1 and 16 doubled words to Apple's 1, took 6 seconds, and used less than 0.5 GB of memory. It writes numbers as words. Its times come in steps of 0.08 seconds, so they're still moved to where the sound is. |
| 2026-12-08 | On a 10-minute take about 9 in 100 words sat up to 0.3 seconds off, wholly in silence. Pause cuts crossed out words that still played, and some filler cuts took only silence, so the filler played. | Words are moved onto their sound before use. Pause cuts never cross out a word. Tests cover both directions: a word is crossed out exactly when its middle does not play. |

## Code

`TranscriptView.swift` and the `Transcription` target.
