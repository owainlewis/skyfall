# Skyfall v1 design

15 December 2026 · macOS 14+ · MIT

## Product decision

Speak or type a request without leaving the app you are using. Common commands start locally. For a request like “find the button that shows the inspector”, Skyfall can see the active app, identify a target and offer the click. The person can stop at any point. The first release optimizes time to useful action and confidence about where the action lands.

**17 December update.** [Browser demos](live-browser.md) adds continuous local observation for one explicitly shared WebKit window. It confines browser actions to JS Paint and Wikipedia. Desktop visual review and Chrome pairing stay separate. This mode lets us measure speech, inference, drawing and verification without a Mac Accessibility grant.

## Evidence and tradeoffs

[OpenAI's launch](https://openai.com/index/meet-skydive/) describes continuous desktop video and streamed audio tokens, custom inference, and an interruptible overlay. Its 17× and 26× results measure a new visual cue to a click. OSWorld task duration fell from about eleven minutes to two. These are vendor results for different measures. Neither is a speech latency target. The [Mac guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) distinguishes pausing through pointer movement from a full stop. The [system card](https://deploymentsafety.openai.com/gpt-6-1-terra/introducing-skydive) and [hands-on report](https://www.axios.com/2026/12/15/openai-skydive-review-future-computing) motivate visible, supervised execution. [Launch demo](https://www.youtube.com/watch?v=suIHOhNhgao).

| Reference reviewed | Design worth keeping | Cost we avoid |
| --- | --- | --- |
| [Freefall, MIT](https://github.com/walidboulanouar/freefall/tree/a6bd2ef7f8ec3f9546e16b10a73d0e1864678286) | Its Swift client filters frames for change. The Python planner parses streamed actions. Both instant commands and model output pass through a safety check. Its Codex adapter checks for external tools. | A second runtime, separate decision model and live capture while idle. Coarse frame comparison can miss a small text edit. |
| [Opensky, MIT](https://github.com/saadkamal/opensky/tree/a838a07d1c24d1f1a445f79e7a1f7fa44fb6ddb8) | Its Electron bar overlaps speech recognition with end-of-speech detection. The Codex adapter keeps a server alive. The controller checks the target again after review and suppresses duplicate actions when no change is visible. | A bundled browser, speech server and cross-platform control workers. Its [266 ms median](https://github.com/saadkamal/opensky/blob/a838a07d1c24d1f1a445f79e7a1f7fa44fb6ddb8/docs/fast-voice.md) was end-of-voice to changed pixels with local commands. |

A single synthetic text classification with a fresh Codex CLI 0.177.4 process and [GPT-6.1 Terra](https://developers.openai.com/api/docs/models/gpt-6.1-terra) took 3.58 s wall time in development. The local client can use a signed-in account. Inference runs remotely. The CLI advertises text and image support for this model. We found no public equivalent of Skydive's complete streaming stack. A fresh shell agent per command adds startup time and unnecessary authority.

## Interaction

With a configured OpenAI key the native panel offers an interruptible GPT Realtime session, a local WebGL voice orb and expandable transcript. A click starts cloud audio. Screen sharing and sensitive actions still require review. Both voice modes speak the review and accept one explicit spoken decision. Calculator arithmetic runs locally and reports the observed display. On-device dictation remains available.

An experimental Chrome panel pairs with an active Codex desktop chat for one session. The desktop chat owns Computer Use and checks one new Chrome tab. Skyfall passes typed requests or finalized Realtime transcriptions through a local channel. This session is separate from the tool-free Terra planner. See [the protocol and limits](../ARCHITECTURE.md#paired-desktop-computer-use).

In dictation mode a menu bar item opens a small floating panel above other windows. Show a mic, text entry, Terra AI switch, optional spoken answers and Mute. Use a global shortcut for speech and a separate panic key. Restore the previously focused app before input. Show permission guidance at the point of need. Keep typed input available if speech is unavailable. Stream [Apple Speech](https://developer.apple.com/documentation/speech/sfspeechaudiobufferrecognitionrequest) partials for feedback, require on-device recognition and offer typing if unavailable. Commit a final transcript once after a pause or manual early submission. The mic starts muted. Once unmuted, listen between commands until muted or hidden. Never act on a partial.

### Morning briefing

“Run my morning briefing” runs a read-only workflow from the main panel. The repo supplies business priorities, daily-plan rules and optional [trigger phrases and steps](morning.md). Fetch Airtime, Linear and PostHog independently. Speak the selected piece of work and the leading commitment. Display metrics and source links in the panel. Surface missing services and keep the other results usable. No screen capture or desktop input is involved. See [architecture](../ARCHITECTURE.md#operations-briefing) for the supported subset.

## Data flow and boundary

1. A single coordinator owns an operation ID. A new request, interruption or Stop invalidates the old one, closes audio, cancels outstanding work and dismisses pending review. Check the ID again before each side effect.
2. Match complete English commands locally. Launch installed apps by name, scroll, change tabs, zoom, type literal text, and support a small set of navigation keys. Avoid model calls and screen capture on this route. Explicit websites and searches open HTTPS destinations in the default browser. Reject ambiguous compound matches. No clipboard side effects.
3. For everything else, offer OpenAI Terra. Opt-in chat can send text, the app name and the last four related turns automatically. Require separate permission for images. Take a fresh, downscaled screenshot of the front window on demand via ScreenCaptureKit. Exclude Skyfall. Carry the native bounds through conversion from normalized image coordinates to Quartz points. Treat screen text as untrusted data.
4. One planner contract returns a single typed action, answer or completion. Prefer a warm [Codex app-server](https://developers.openai.com/codex/app-server/) over stdio with low effort, ephemeral sessions, tools off, read-only and no approvals. Reject server tool requests. Require OpenAI GPT-6.1 Terra for visual requests. Reject unexpected provider or model substitutions.
5. Validate every result in the app. Bound lengths, keys, coordinates, repeats and step count. Never execute model code, arbitrary shell, script URLs or arbitrary paths. User review must show the exact proposed click or text and destination. Require direct confirmation for model clicks and text entry, submission and other sensitive effects. Block secure fields and unsafe input. Revalidate target and focus after review. Cancel on stale context or unexpected user takeover.
6. Execute with NSWorkspace, Accessibility or CGEvent. Observe again between model steps. Stop on uncertainty, repeated ineffective input, timeout, cancellation, error or completion. Keep the UI responsive throughout. Discard images and session content after use. Document what reaches OpenAI.

## Release checks

- Test parsing including negations, schema failures, stale approvals, cancellation races, permission denial, Retina mapping, loops and the Codex transport. Keep default tests offline.
- Exercise a real app bundle and a harmless native target. Test signed-in Terra with synthetic content. Record exactly which checks require macOS permission and which were run.
- Measure warmed local dispatch p50 and p95 (target under 50 ms p95 from committed text to dispatch, excluding app launch). Separately report voice endpoint to observable effect and model request to first valid action where measurable. Never substitute parser timing for end-to-end speech.
- Publish source, one-command build, run and tests, MIT license, setup, data flow and limitations. Require a passing macOS CI check and review before merge.

Continuous multimodal inference, background control, Windows and Linux, unattended tasks, model downloads and a signed installer are outside v1.

## V1 implementation decisions

- A floating nonactivating NSPanel ends editing before input and remains visible until explicitly hidden. Control Option K toggles it, Control Option Space unmutes or mutes the mic, and Control Option Escape stops pending work. Dictation requires on-device English recognition. It never silently switches to cloud speech.
- Local Enter and closing a tab need confirmation against the same window and focus. The visual planner has a narrower action set of one click, one literal insertion, an answer or completion. Text planning can propose a restricted navigation key, launch, visit or search after confirmation. No shell access.
- Sharing targets one front window. Coordinates use normalized top-left fractions and native Quartz bounds. A second capture with matching pixel digest and focus favors rejecting changing screens over guessing. Each continuation requires explicit approval to send another frame. Stop on unchanged pixels, a target change or four approved actions.
- SwiftPM describes the project. Make builds the app bundle and offline checks directly with swiftc, including on systems where the SwiftPM driver is unavailable. See [verification and measurements](../README.md#verification) and [the implementation](../ARCHITECTURE.md).
