# Hush

Private dictation for Mac. Hold Fn, talk, let go, and the text is typed at your cursor. Everything runs on your Mac.

## Install

    make install

The first run downloads the speech models and the whisper.cpp source (about 1.2 GB). It needs an Apple silicon Mac with macOS 26 or later, and Xcode.

## Use

- **Hold Fn** to talk, let go to finish.
- **Double-tap Fn** to talk hands-free, press it once to stop.
- **Esc** cancels.

## What it can access

| | |
|---|---|
| Microphone | Only while you're dictating. Audio stays in memory and is never saved. |
| Accessibility | To type at your cursor. Without it, Hush copies the text and you press ⌘V. |
| Internet | None. The app is sandboxed without network access, so macOS refuses every connection. |
| Keyboard | It checks whether the dictation key is down and how many keys have been pressed, never which ones. |
| History | Encrypted, kept on this Mac until you clear it. The key is in your Keychain. Text dictated while a password field is active isn't saved. |

macOS's Accessibility permission is broad: it would let any app control others. Hush uses it only to type, in `Typist.swift`.

Check it yourself at any time:

    make check
    codesign -d --entitlements - /Applications/Hush.app

`scripts/build.sh` fails if the app ever gains another entitlement.

## How it works

1. `Trigger.swift` and `TriggerGesture.swift` turn Fn into start, finish or cancel.
2. `Recorder.swift` records into memory.
3. `SpeechEngine.swift` turns audio into text with Parakeet, or Whisper if you pick it in Settings. To add a model, conform to `SpeechEngine` and add a case to `SpeechModel`. `AudioSplitter` cuts long recordings at pauses, and `Vocabulary` fixes the spelling of your custom words.
4. `Cleaner.swift` asks Apple's on-device model to tidy the text, but only when there's filler, a stutter or a spoken correction. Its answer is a suggestion: `TextCleanup.vetted` accepts filler it removed, puts every other word back, and rejects answers that add words or lose a correction.
5. `Typist.swift` types it. `HistoryStore.swift` saves it, along with exactly what was heard.

## Which speech model

200 clips of 33 people reading aloud (LibriSpeech test-other), on an M1 Pro:

| Model | Words wrong | Time per clip |
|---|---|---|
| Parakeet TDT 0.6B v3, q8 (default) | 3.1% | 0.11 s |
| Whisper large-v3-turbo, q5 | 3.6% | 0.93 s |
| Whisper with a shortened audio window | 4.5% | 0.38 s |
| Apple SpeechTranscriber | 4.5% | 0.23 s |

Bigger Whisper turbo files and beam search made no real difference. Don't shorten Whisper's audio window (`audio_ctx`) to save time.

## Develop

- `make test` runs the logic tests.
- `swift run Hush --render <folder>` saves a picture of every screen.
- `build/Hush.app/Contents/MacOS/Hush --check < audio.pcm` transcribes 16 kHz mono 16-bit audio.

## Before selling it

- Check that the name "Hush" is free to use, then settle the bundle ID. Changing it later resets everyone's permissions and history.
- Sign with a Developer ID certificate and notarize.
- The app can't go online, so license keys need to be checked offline with a signature.
- Updates need a plan for the same reason: the Mac App Store, or a separate updater.
