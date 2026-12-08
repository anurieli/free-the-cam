# Items

The panel at the right. Everything done to a take, one type at a time.

## Rules

- The types are at the top with how many there are: Repeats, Pauses, Fillers and My cuts, and below them Blurs, Stars and Added parts. My cuts has those made by hand, and words cut in the transcript. Slips, with other parts that Clean up or Claude took out, shows only when there are some.
- Clicking a cut plays from a second before it.
- One type shows at a time. Each has its own buttons and settings, and nobody else's.
- One or many can be selected: click, `Cmd` click or `Shift` click, then Delete. Changes go to all of them, as one undo.
- Selecting something on the timeline or the picture selects it here, and the other way around.
- A cut has one button: Don't cut, which takes the cut away. There are no switches, boxes or other states. The exception is what an agent suggests without leave to edit, or what is left from an older version: it has a dashed edge, and also Cut it.
- It remembers the type you looked at last.
- Repeats are found in the transcript, imported videos included. A try counts if enough of its words are the same and it comes soon enough: 70% and 60 seconds, which the gear changes. A try that was broken off counts if it starts the same.
- The last whole try stays. Earlier ones, and one broken off after it, are cut. Keep this one instead swaps them.
- Clean up is at the top, and cuts what it finds right away, as one undo. With nothing written in the box, that is repeats, long pauses, fillers and what makes the video worse. Otherwise it does only what the box says. What it cut says why.
- Clean up and Cut fillers ask who is picked in Settings: Claude through Claude Code and the person's plan, ChatGPT through Codex and the person's plan, a model in Ollama, Apple's model on this Mac, or Claude with the person's key, which is kept in the keychain. Until someone picks, it's Claude Code if it's installed, and otherwise this Mac. The panel always says which, and what leaves the Mac. Claude gets the transcript's text and the request, never video or sound. So does ChatGPT. Claude Code and Codex get none of the person's own setup. Claude Code gets no tools, and Codex's are turned off, with a read-only sandbox around it. Ollama models that run on a server are not offered.
- Said twice has its own pass, apart from the rest of Clean up, for every model that reads freely: Claude with the plan or a key, ChatGPT and Ollama, not Apple's. It gets the words with their numbers and the pauses between them, all of the take in one request when it fits (12,000 words; Ollama reads shorter parts), and when a prompter script was used it gets the script too, as what was meant to be said. It answers with the words to cut, the words of the version that stays, a kind (retake, restart, stumble or same point), how sure it is and a reason of ten words. A second request then shows each cut with the words around it and how the text reads once it is made, and keeps it, drops it or moves its ends. Ollama is not asked twice, because small models only guess. If the second request fails, the sure ones are used. The cuts are ordinary repeats with the try that stays, joined to what the rules found so nothing is cut twice, and their edges go where it's quietest, never into a neighbor word. It reads the words before pauses are cut. If it fails, Clean up still cuts everything else and says so.
- Cut repeats uses it too, when a model that reads is picked in Settings. With Apple's AI or no model, it uses the rules alone.
- ChatGPT runs with its reasoning effort on high. Settings has a model picker: Best available uses the model in the person's own Codex settings, and if Codex refuses it, the first one it lists, and says so once. A model that was picked and is refused is tried again with no model. Claude with the plan can be Opus, Sonnet or Haiku, with its effort on high when the installed Claude Code has that option. Claude with a key uses effort high for this pass, and can be Opus or Sonnet.
- Every Clean Up, Cut Fillers and Cut Repeats adds an entry to `clean-up.log` in the app's log folder: when, which take, which model, how many words, how long, and each cut with its time, kind, reason and first words, or the error. It keeps the last megabyte and stays on this Mac. Show log, in Settings and under the result, shows it in Finder. The result says which model read: "Read by ChatGPT (gpt-x, high)."
- Fillers are judged by what is around them. Hums and words said twice are found without a model. Hums the transcript left out are found in the sound: a voice at one steady pitch where there are no words.
- Pauses are found in the video as it plays now, so a silence where two parts meet counts as one pause, also in and around parts that were put in. The number on the button is counted again after every edit, and Clean up cuts pauses last. A click or lip smack of up to 0.08 seconds in the middle of a silence doesn't end it. Nothing is cut without a click. A pause can be as short as 0.2 seconds; the first is 0.7. Shorten leaves 0.2 seconds or what is typed, Remove leaves 0.06 so no word loses a sound.
- A filler's edges go where it's quietest, and never into the words beside it. Every cut already fades for 8 milliseconds, so it doesn't click.
- If Apple's model can't run, a normal clean up still cuts repeats and slips, and says why it was no more than that.

## Decisions

| Date | What was wrong or missing | What changed |
|---|---|---|
| 2026-12-07 | The panel was called Cuts, but also listed blurs and stars, all at once and with settings mixed in. | It is called Items, with a filter by type. Cut long pauses moved to Pauses, filler words to Fillers, and blur settings to Blurs. |
| 2026-12-07 | Things could only be changed one by one. | Select many. |
| 2026-12-07 | Retakes had to be found by ear. | Find repeats suggests them. A suggestion is a cut that is off, so nothing else had to learn about it. |
| 2026-12-07 | Finding what to cut meant listening to all of it. | Clean up. Apple's model was tried on a real 17-minute take: asked for a list of cuts, it picked lines by rote, and asked to sort lines into kinds, it called most of them mistakes. One yes or no question about one line works, so that is all it is asked. Repeats and slips are found without it. |
| 2026-12-07 | Fillers were a list of words: it missed most, and offered "like" also when it meant something. On a real 17-minute take it found 12, of which 1 was sure. | Claude reads what's around each word. On the same take it found 48, in 15 seconds, and 7 hums in the sound. |
| 2026-12-07 | Claude needed an API key. | It can go through Claude Code. |
| 2026-12-07 | Only Claude and Apple's model could be asked. | ChatGPT, with the person's plan, and Ollama. No OpenAI key: the plan is simpler. Ollama reads shorter parts, because small models lose their place. On made-up words, ChatGPT marked only filler, and a 10 GB Ollama model also marked a few words that mattered, so Settings says it's less reliable. |
| 2026-12-08 | Nobody understood on, off, select, Turn on, Turn off, Put back and Suggested. | A part is cut or it isn't. Clean up, Cut repeats and Cut fillers cut right away, and Undo takes it back. |
| 2026-12-08 | Pauses were found in the recording, so a silence made of two short ones on both sides of a cut was never found. In a real 10-minute take with 163 cuts, one of 1.4 seconds was missed. | They are found in what is left. A slider down to 0.2 seconds, and Shorten or Remove. |
| 2026-12-08 | On real takes, silences over a second were still missed, because a lip smack in the middle made two short ones. | Short clicks with silence on both sides count as silence. |
| 2026-12-08 | Clean up missed what was said twice: a restart in other words, a restart inside a long run with no pause, and "another another". The model could only pick whole lines, one prompt did everything, ChatGPT ran an old default model, and nothing said which model read. | A pass that reads words, not lines, and only looks for what was said twice, and a second request that checks each cut. ChatGPT is asked for a model and high effort, with a picker. Every run is logged and the note names the model. |
| 2026-12-08 | The Cut repeats button only used the rules. | It uses the same pass when a model that reads is picked. |

## Code

`Items.swift` has the types and the panel. `CleanUp.swift` runs Clean up, Cut fillers and Cut repeats, `RetakeReader` and `CleanUpLog` in `Assist` do the said twice pass and the log, `Tidy` in `Editing` has what it reads and makes of the answers, and `Assist` asks the models. What is selected is in `EditorModel`, under Items.
