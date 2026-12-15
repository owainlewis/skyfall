# Skyfall

A native voice and text command panel for macOS 14+. Apple transcribes speech on your Mac. A small Swift parser handles everyday commands. For visual tasks, Skyfall uses OpenAI GPT-6.1 Terra through Codex. You decide when to share the window and when to act.

<img src="docs/panel.png" width="500" alt="Skyfall command panel with a microphone, Terra indicator, Stop and command field">

## Install

Clone this repo on a Mac with Xcode or Apple Command Line Tools. Use Xcode 26 or matching command line tools for the newer on-device speech engine. In the checkout, build the app.

```sh
make build
```

## Run

```sh
make run
```

This builds, ad hoc signs, verifies and opens `.build/Skyfall.app`. There are no package dependencies. For a stable location, quit the app, copy it to Applications and reopen it there. macOS can require renewed permissions after a rebuild. This is a source distribution with no notarized installer.

1. Try typing **open Calculator** and press Return. A successful local command hides the panel.
2. Focus another app. Click the waveform in the menu bar or press **Control Option K** to reopen Skyfall.
3. Click the microphone or press **Control Option Space**. Speak one command, then use the same control to finish. Partial words are for feedback only.
4. Use **Control Option Escape** or Stop to cancel. Escape hides the panel and cancels. Use the power button to quit. If a shortcut is in use, the panel shows a warning.

## Local commands

| Say or type | Result |
| --- | --- |
| `open Calculator`, `launch Safari` | Match an app bundle by name in system, shared or user Applications and Utilities folders |
| `scroll up`, `scroll down` | Send one scroll event to the front app |
| `next tab`, `previous tab` | Control Tab or Control Shift Tab |
| `zoom in`, `zoom out`, `reset zoom` | Standard Command shortcuts |
| `left`, `right`, `up`, `down`, `tab`, `escape` | Send a navigation key. An initial `press` is optional |
| `enter` | Confirm in the panel before sending Return |
| `type Hello there` | Insert literal text at the selection in a supported editable field |

Use one command per line, up to 500 UTF-8 bytes. Text after `type` is literal. No clipboard writes, shell commands, URLs or arbitrary file launches. Key mappings and support for Accessibility text insertion vary by app. Keyboard zoom uses US key positions.

## Permissions

Grant only the features you need in **System Settings → Privacy & Security**. Launching an installed app by name needs none of these permissions.

- **Microphone** for speech. Use installed US English speech assets. On macOS 26 with current build tools, Skyfall prefers SpeechAnalyzer. The older recognizer also requires **Speech Recognition**. Recognition stays on device. Type if unavailable.
- **Accessibility** for keys, scrolling, text insertion and verifying the target for visual requests. Add Skyfall in Settings if it is missing.
- **Screen & System Audio Recording** for a visual request. Skyfall requests a still image of one window. It does not record system audio. Reopen after granting access.

## Visual requests

Focus a visible window and ask **Find the inspector button and click it**. Review the command, app and destination before choosing **Share window once**. The image can include sensitive content anywhere in that window. Never share secrets. Skyfall keeps no screenshot history. Codex and OpenAI have their own retention settings.

Inspect the proposed point or exact insertion. Command Return activates the highlighted confirmation. **Approve once** executes one action after a second local capture verifies the target. **Approve & share next window image** also sends a fresh image of the same window, the request and prior actions for another proposal. Each action needs approval. The limit is four actions. Stop if an answer, destination or point looks wrong. Changing windows, clicking elsewhere, timing out, or failing verification cancels the operation. Stop cannot recall a request or event already sent.

A changing caret, animation or clock can invalidate a review. A protected or inaccessible field can prevent capture or input. Window snapshots omit other windows, including some popovers. An app can ignore events, and a model can misidentify controls or report completion incorrectly. Verify the actual result.

### Codex Terra

Install and sign in to Codex CLI with `codex login` and access to `gpt-6.1-terra`. Tested with CLI 0.177.4. Skyfall checks `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and the Codex app resources for `codex`. Skyfall uses a local app-server process with **remote inference** and low reasoning effort. Use a trusted CLI and account configuration. Skyfall starts the server only for an approved Terra request.

Skyfall uses the speech assets provided by macOS. You do not need to install or run a separate AI model. Audio stays on your Mac. See [the architecture](ARCHITECTURE.md) for how the app separates speech, commands and screen sharing.

## Test

```sh
make test
```

## Verification

| Command | Scope |
| --- | --- |
| `make build` | Build and check the app signature |
| `make test` | Offline command, speech, approval, cancellation, provider and validation checks |
| `make benchmark` | Warm command dispatch, with a recording executor |
| `make smoke` | Show, resize, hide and reopen a panel and launch Calculator |
| `make voice` | macOS 26, generated speech through the analyzer, then Calculator |
| `make terra` | Two synthetic image requests to signed-in Codex |

The Terra check uses a generated red rectangle and never captures the desktop. Live model calls may incur charges. SwiftPM users can also run `swift test` with a working Xcode installation. Use the bundled build for permissions and normal use.

### Measurements

Development Mac, Apple silicon, macOS 26, optimized build. On 15 December 2026, 10,000 mixed commands after 500 warmups measured **0.0092 ms p50 and 0.0235 ms p95** from committed text through controller routing to executor entry. The p95 target is below 50 ms. This excludes UI rendering, permissions, OS event delivery and launch time.

On a synthetic 800 × 400 image, Terra proposed the center (600, 100) in 5.08 s cold and 1.82 s warm. The timer ends at validated coordinates. No click is sent.

Three generated “open Calculator” clips took 46, 51 and 272 ms from the last audio buffer to a parsed command. All three launched the app. An additional synthetic “type hello world” sample was misheard and did not match a local command. Speech recognition can make mistakes. Live microphone to visible change and protected desktop automation still need a permissioned manual run.

[Architecture](ARCHITECTURE.md) · [Design](docs/design.md) · [Research](docs/research.md) · [MIT license](LICENSE)
