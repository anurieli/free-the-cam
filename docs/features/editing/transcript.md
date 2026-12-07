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

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | Cutting a word also took the silence before it. | A word starts where its sound starts. |
| 2026-12-07 | The text was very big, and could not be made smaller. | Buttons for smaller and larger text, here and above the script. |
| 2026-12-07 | Apple's transcript left out ums and words said twice, which are what people want to cut. | Bark 3.0, a Parakeet model that keeps them, through FluidAudio. On a real 17-minute take it found 5 ums to Apple's 1 and 16 doubled words to Apple's 1, took 6 seconds, and used less than 0.5 GB of memory. It writes numbers as words. Its times come in steps of 0.08 seconds, so they're still moved to where the sound is. |

## Code

`TranscriptView.swift` and the `Transcription` target.
