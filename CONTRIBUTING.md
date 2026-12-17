# Contributing to Skyfall

Start with [the architecture](ARCHITECTURE.md) and [source map](AGENTS.md). A useful first change is a small improvement to how a command is understood. Include one example that should match and one that must remain inert.

## Local loop

On macOS with Xcode 26 or matching Apple Command Line Tools, clone your fork and run the following from its root.

```sh
make test
make run
```

Quit any older copy using the power button before testing a rebuilt panel. Use **Unmute**, say “Open Calculator”, then pause. The same shortcut, **Control + Option + Space**, unmutes and mutes the mic.

## Before opening a pull request

```sh
swift format format --in-place --recursive Sources Tests
make check
make benchmark
git diff --check
```

Explain the behavior change, reproduction steps and checks run. Include a clean panel screenshot for UI changes if useful. Keep desktop content and credentials private. For bugs, report the Mac architecture, macOS version and whether a typed command works. Do not include microphone recordings or private app data.

The benchmark measures committed text to executor entry. A claim about user-visible speed needs a separate measurement including the target app. Use a synthetic fixture and describe both endpoints.

## Optional integration checks

| Command | Required setup and effect |
| --- | --- |
| `make smoke` | Opens a test panel and Calculator in a logged-in Mac session |
| `make voice` | Generates an English clip, transcribes it with macOS 26 speech assets, then opens Calculator. No mic input |
| `make terra` | Uses Codex login and model allowance for a generated red rectangle. Sends no desktop image |
| `make rehearsal` | macOS 26 US English assets and Codex access. Generated speech, simulated actions and synthetic Terra requests only |
| `make package` | Builds both Mac architectures, signs and extracts the ZIP, checks each architecture and writes SHA256SUMS in dist |

For a manual desktop check use an empty, disposable window. Check that Stop cancels a pending review and that changing the window invalidates the proposed action. Verify permissions using the app bundle. Tests must not change system settings.

## Nightly builds

Pull requests and pushes to main run the same checks on macOS. The nightly workflow calls that workflow at 03:17 UTC or on manual dispatch from main. A separate Linux publisher downloads the tested ZIP, checks its checksum and publishes a dated GitHub prerelease targeting that commit. The release is ad hoc signed and lacks Apple notarization. An unsuccessful check prevents publication.

Maintainers can run `gh workflow run nightly.yml --ref main` from this checkout. Verify the resulting prerelease by downloading both assets, checking the checksum and inspecting the extracted app.

```sh
shasum -a 256 -c SHA256SUMS
ditto -x -k Skyfall-macOS-universal.zip extracted
codesign --verify --strict --all-architectures extracted/Skyfall.app
xcrun lipo extracted/Skyfall.app/Contents/MacOS/Skyfall -verify_arch arm64 x86_64
```
