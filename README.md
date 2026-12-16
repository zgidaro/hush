<img src="docs/icon.png" width="128" alt="Hush icon: a black pill with white sound bars on orange">

# Hush

Private dictation for Mac. Hold Fn, talk, let go, and the text is typed at your cursor. Everything runs on your Mac.

## Install

    git clone https://github.com/zgidaro/hush.git
    cd hush
    make install

The first run downloads the speech model and the whisper.cpp source, which also runs Parakeet (about 700 MB). It needs an Apple silicon Mac with macOS 26 or later, and Xcode.

## Use

- **Hold Fn** to talk, let go to finish.
- **Double-tap Fn** to talk hands-free, press it once to stop.
- **Esc** cancels.

Other sound is muted while you talk and comes back when you stop. You can turn that off in Settings.

Hush adds line breaks by itself, based on what you say:

- Start with a greeting ("Hi Sarah…") or end with your name ("Thanks, Zander") and it's laid out like an email: greeting and sign-off on their own lines, a new paragraph where the topic changes, and "first… second… third…" as a numbered list.
- Anything else stays one paragraph.

To force a line break, say "new line" or "new paragraph" with a short pause around it. You never have to. Terminals and spreadsheets never get line breaks, because one could run a command or jump to another cell.

## What it can access

| | |
|---|---|
| Microphone | Only while you're dictating. Audio stays in memory and is never saved. |
| Accessibility | To type at your cursor. Without it, Hush copies the text and you press ⌘V. |
| Internet | None. The app is sandboxed without network access, so macOS refuses every connection. |
| Keyboard | It checks whether the dictation key is down and how many keys have been pressed, never which ones. |
| Other apps | The name of the app in front, so line breaks are never typed into a terminal. Never its text, window titles or web addresses. |
| History | Encrypted, kept on this Mac until you clear it. The key is in your Keychain. Text dictated while a password field is active isn't saved. |

macOS's Accessibility permission is broad: it would let any app control others. Hush uses it only to type, in `Typist.swift`.

Check it yourself at any time:

    make check
    codesign -d --entitlements - /Applications/Hush.app

`scripts/build.sh` fails if the app ever gains another entitlement.

## How it works

1. `Trigger.swift` and `TriggerGesture.swift` turn Fn into start, finish or cancel.
2. `Recorder.swift` records into memory.
3. `SpeechEngine.swift` turns audio into text with Parakeet. To try another model, conform to `SpeechEngine` and create it in `Controller` and `SelfCheck`. `AudioSplitter` cuts long recordings at pauses, and `Vocabulary` fixes the spelling of your custom words.
4. `Cleaner.swift` asks Apple's on-device model to tidy the text, but only when there's filler, a stutter or a spoken correction. Its answer is a suggestion: `TextCleanup.vetted` accepts filler it removed, puts every other word back, and rejects answers that add words or lose a correction.
5. `Layout.swift` adds line breaks: greetings, sign-offs, lists and paragraphs. The AI only suggests where paragraphs start; the words are always yours.
6. `Typist.swift` types it, with ⇧Return for line breaks so a chat message is never sent halfway. `HistoryStore.swift` saves it, along with exactly what was heard.

## Why Parakeet

200 clips of 33 people reading aloud (LibriSpeech test-other), on an M1 Pro:

| Model | Words wrong | Time per clip |
|---|---|---|
| Parakeet Ultra, q8 (used) | 3.1% | 0.11 s |
| Parakeet TDT 0.6B v3, q8 | 3.1% | 0.11 s |
| Whisper large-v3-turbo, q5 | 3.6% | 0.93 s |
| Whisper with a shortened audio window | 4.5% | 0.38 s |
| Apple SpeechTranscriber | 4.5% | 0.23 s |

Parakeet Ultra is Moondream's further-trained version of Parakeet TDT 0.6B v3. The two tie on these clean clips, but Ultra does better with people talking in the background: 13.8% instead of 14.3% wrong at 5 dB, and 35.6% instead of 38.7% when the noise is as loud as the speaker.

Bigger Whisper turbo files and beam search made no real difference, so Whisper was removed.

## Develop

- `make test` runs the logic tests.
- `swift run Hush --render <folder>` saves a picture of every screen.
- `build/Hush.app/Contents/MacOS/Hush --check < audio.pcm` transcribes 16 kHz mono 16-bit audio.

## License

MIT, see [LICENSE](LICENSE). Hush is built on [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT) and Moondream's [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) (CC BY 4.0), which is based on NVIDIA's [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) (CC BY 4.0). Their notices are in [Support/Licenses.txt](Support/Licenses.txt) and in the app.
