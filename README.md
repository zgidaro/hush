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

Hush is a small Swift app with no dependencies besides the speech model and the code that runs it. `Sources/Hush` is the app. `Sources/HushCore` is the text logic: no UI, microphone or model, so it can be tested on its own.

1. `Trigger.swift` turns Fn into start, finish or cancel.
2. `Recorder.swift` records into memory.
3. `Transcriber.swift` turns the recording into finished text:
   - `SpeechEngine.swift` hears the words, with Parakeet.
   - `Vocabulary.swift` fixes the spelling of your custom words.
   - `Cleaner.swift` cleans up.
   - `Layout.swift` adds line breaks.
4. `Typist.swift` types it, with ⇧Return for line breaks so a chat message is never sent halfway.
5. `HistoryStore.swift` saves it, along with exactly what was heard.

`Controller.swift` runs these steps in order.

### Cleaning up

Rules remove "um", filler "like" and "you know", stutters and "I don't know" when it's only thinking out loud (`Fillers.swift` and `Like.swift`). When a rule isn't sure, the word stays.

Apple's on-device model is only asked about two things: what a spoken correction replaces ("at five, no wait, six"), and where the paragraphs go in a long email. It can't add words, and it can only remove words next to a correction (`Corrections.swift`).

## Make it your own

- **Another speech model:** conform to `SpeechEngine` and create it in `Transcriber`.
- **Other filler words:** edit the lists in `Fillers.swift` and `Like.swift`, add your sentence to the tests, and run `make test`.
- **Try it on a recording:** `build/Hush.app/Contents/MacOS/Hush --check < audio.pcm` takes 16 kHz mono 16-bit audio.

## Why Parakeet

200 clips of 33 people reading aloud (LibriSpeech test-other), on an M1 Pro:

| Model | Words wrong | Time per clip |
|---|---|---|
| Parakeet Ultra, q8 (used) | 3.1% | 0.11 s |
| Parakeet TDT 0.6B v3, q8 | 3.1% | 0.11 s |
| Whisper large-v3-turbo, q5 | 3.6% | 0.93 s |
| Apple SpeechTranscriber | 4.5% | 0.23 s |

Parakeet Ultra is Moondream's further-trained version of Parakeet TDT 0.6B v3. They tie on these clean clips, but Ultra does better with people talking in the background: 13.8% instead of 14.3% wrong at 5 dB, and 35.6% instead of 38.7% when the noise is as loud as the speaker.

## License

MIT, see [LICENSE](LICENSE). Hush is built on [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT) and Moondream's [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) (CC BY 4.0), which is based on NVIDIA's [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) (CC BY 4.0). Their notices are in [Support/Licenses.txt](Support/Licenses.txt) and in the app.
