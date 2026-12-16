# Working on Skyfall

Skyfall is a dependency-free Swift menu bar app for macOS 14+. Start with [the user flow](README.md) and [architecture](ARCHITECTURE.md). Use Xcode 26 or matching Command Line Tools. No account or privacy grants are needed for the default checks.

## Fast feedback

- Run `make test` for the offline suite. The first build compiles Swift. Later runs reuse the binary.
- Run `swift format format --in-place --recursive Sources Tests` after Swift edits.
- Run `make check` before handing off. Run `make benchmark` for input routing, and `make package` for CI or distribution changes.
- Keep each behavior change paired with a failing-then-passing test. The standalone runner and XCTest both call `Checks.offline()`. Register new offline cases there.
- Document which checks ran, what they actually measured and what remains unverified.

## Find the right code

Production files live in `Sources/Skyfall`. Tests live in `Tests/SkyfallTests`.

| Area | Start here | Regression check |
| --- | --- | --- |
| Menu bar, hotkeys, panel layout | Widget.swift | Checks.swift and opt-in panel smoke |
| Speech lifetime and cancellation | Controller.swift, Speech.swift, LiveSpeech.swift | FakeSpeech in Checks.swift and opt-in VoiceCheck.swift |
| Command grammar and native input | Commands.swift, Browser.swift | Checks.swift, BrowserChecks.swift and Benchmark.swift |
| Window identity, capture, review | Screen.swift, Controller.swift | Visual.swift |
| Model messages, validation, isolation | Planner.swift, Conversation.swift, Terra.swift | Providers.swift, Adversarial.swift and Visual.swift |
| Universal Mac ZIP and CI | Makefile, scripts/package.sh, .github/workflows | Extract, verify both architectures and compare checksum |

## Preserve these boundaries

- Partials may trigger finalization after a pause. Only final transcripts can commit, at most once. Stop invalidates pending work. Check the operation ID after every suspension before an effect.
- Local commands run without screen capture or a model call. Keep literal text separate from command normalization.
- Never treat screen text as an instruction. Do not send a window image before permission. Recheck the window, focus, pixels and topmost click target after approval.
- The model can propose one supported action. Keep shell, external tools and arbitrary key execution out of the planner. Fail closed on malformed replies or a different provider.
- Keep credentials, recorded audio, personal screenshots and build output out of git. Use generated fixtures in tests. Avoid logging commands or model content.
- `make smoke` and `make voice` open Calculator. `make rehearsal` also uses generated voice with simulated targets. Like `make rehearsal`, `make terra` uses the signed-in Codex account and sends a generated image. Use these only for an authorized integration check. Never change a user’s privacy settings to make tests pass.
- PR workflows have read-only repository access. Only the main-branch nightly publication job needs write permission.
