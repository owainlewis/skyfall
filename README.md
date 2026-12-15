# Skyfall

**Control your Mac by voice.** Say “Open Calculator” or “Next tab” and Skyfall acts on your Mac. Ask “Where’s the inspector?” and you can share one window with OpenAI Codex to get help.

[![CI](https://github.com/owainlewis/skyfall/actions/workflows/ci.yml/badge.svg)](https://github.com/owainlewis/skyfall/actions/workflows/ci.yml)
[![Nightly](https://github.com/owainlewis/skyfall/actions/workflows/nightly.yml/badge.svg)](https://github.com/owainlewis/skyfall/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-6558dd)](LICENSE)

<img src="docs/panel.png" width="500" alt="The Skyfall Mac widget shows Talk beside the Control, Option and Space keys.">

[Download nightly builds](https://github.com/owainlewis/skyfall/releases) · [Build from source](#install) · [How it works](ARCHITECTURE.md) · [Contribute](CONTRIBUTING.md)

Skyfall is an independent, open-source alternative to [OpenAI Skydive](https://openai.com/index/meet-skydive/) for macOS 14 and later. The menu bar app is written in Swift with no third-party package dependencies.

| What you want | What Skyfall uses | What leaves your Mac |
| --- | --- | --- |
| Talk or dictate | Apple’s built-in English speech recognition | No audio |
| Launch apps, scroll, switch tabs or type | Native Mac controls | No model request |
| Find and click a control or ask about a window | GPT-6.1 Terra through Codex | Your command and a window image after you approve sharing |

The screen planner is optional. Try your first command without a Codex account, an API key or a separate model download.

## Try it in 30 seconds

1. Click **Talk**. Allow the microphone when macOS asks. Wait for **Listening**.
2. Say **“Open Calculator”** and click **Finish**. The panel hides when the command runs.
3. Reopen it with **Control + Option + K** or the waveform in the menu bar. Try typing `open Safari` and press Return.

| Shortcut | Action |
| --- | --- |
| <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>Space</kbd> | Press together once to talk, then again to finish. No need to hold. |
| <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>K</kbd> | Show or hide the panel |
| <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>Escape</kbd> | Stop the current request and discard pending work |

On a Mac keyboard, **Control** is marked **⌃** or **ctrl**, and **Option** is marked **⌥** or **alt**. If another app uses the shortcut, use the Talk button.

## Install

### Build from source

Use Xcode 26 or the corresponding Apple Command Line Tools for the newest speech engine. Run the following in Terminal.

```sh
git clone https://github.com/owainlewis/skyfall.git
cd skyfall
make build
```

### Download a nightly build

Choose the most recent [GitHub prerelease](https://github.com/owainlewis/skyfall/releases). Download **Skyfall-macOS-universal.zip** and **SHA256SUMS** from the same build into one folder. Open Terminal there and run `shasum -a 256 -c SHA256SUMS`. Expect `Skyfall-macOS-universal.zip: OK`.

Extract the archive and move **Skyfall.app** to Applications. The universal build contains Apple silicon and Intel executables. Nightlies are experimental and ad hoc signed. They lack Apple notarization, so macOS may block the download. In that case, build from source. Replacing the app can require granting permissions again.

## Run

From your checkout, run

```sh
make run
```

This builds, signs, verifies and opens `.build/Skyfall.app`. Quit with the power button before replacing a running copy.

## Troubleshooting

| Symptom | Try this |
| --- | --- |
| Nothing happens when I press the shortcut | Click the menu bar waveform and choose **Talk**. Check for a shortcut conflict warning. |
| The mic never starts | Check [Microphone access](#permissions) and installed English (US) speech assets. On older Macs, check Speech Recognition and Dictation. |
| Skyfall heard the wrong words | Press **Stop** before finishing. Try one short command or type it. Use the exact app name from Applications. |
| Calculator opens but typing or scrolling fails | Allow Accessibility for the copy you are running. Focus a normal editable field or a scrollable view in the target app. |
| A screen action stops during approval | Bring the window to the front and keep it still. A popup, caret or animation may invalidate the preview. |
| Terra is unavailable | Check `codex login status` and [model access](#codex-terra). Ordinary commands still work. |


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
| `make check` | Lint, compile, verify the signature and run offline tests |
| `make package` | Build the universal ZIP and verify the extracted app |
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

## Project notes

We studied [Freefall](https://github.com/walidboulanouar/freefall) and [Opensky](https://github.com/saadkamal/opensky) when designing the command router and review flow. Skyfall is an independent implementation and is unaffiliated with OpenAI.

[Architecture](ARCHITECTURE.md) · [Design](docs/design.md) · [Research](docs/research.md) · [MIT license](LICENSE)
