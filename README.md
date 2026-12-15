# Hush

Private dictation for Mac. Hold Fn, talk, let go, and the text is typed at your cursor. Everything runs on your Mac.

## Install

    make install

The first run downloads the Whisper source and model (about 550 MB). It needs an Apple silicon Mac with macOS 26 or later, and Xcode.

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
3. `SpeechEngine.swift` turns audio into text. Whisper large-v3-turbo is the only engine so far. To add one, conform to `SpeechEngine`.
4. `Cleaner.swift` tidies the text with Apple's on-device model. `TextCleanup.isFaithful` rejects results that add words, drop a "not", or lose a spoken correction, and the rule-based cleanup is used instead.
5. `Typist.swift` types it. `HistoryStore.swift` saves it, along with exactly what was heard.

## Develop

- `make test` runs the logic tests.
- `swift run Hush --render <folder>` saves a picture of every screen.
- `build/Hush.app/Contents/MacOS/Hush --check < audio.pcm` transcribes 16 kHz mono 16-bit audio.

## Before selling it

- Check that the name "Hush" is free to use, then settle the bundle ID. Changing it later resets everyone's permissions and history.
- Sign with a Developer ID certificate and notarize.
- The app can't go online, so license keys need to be checked offline with a signature.
- Updates need a plan for the same reason: the Mac App Store, or a separate updater.
