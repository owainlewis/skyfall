# Architecture

Skyfall is a single Swift executable. SwiftPM describes the executable and XCTest target. Make invokes the same Swift sources with the selected Apple SDK and packages an LSUIElement application. The standalone test runner compiles the production sources with CHECKS and uses the same offline suite.

## Input and cancellation

- Widget.swift owns a nonactivating NSPanel, SwiftUI content, status item and Carbon hotkeys. Keeping the destination app active avoids switching away and later guessing which app to restore. The panel orders out before dispatch.
- Controller.swift runs on the main actor. Stop rotates the operation UUID before cancelling timers, speech and pending work. Responses carry their originating UUID. A consumed review is removed synchronously. Activation changes and observed external input interrupt supervised operations. Global key observation depends on system permissions.
- Speech.swift and LiveSpeech.swift adapt Apple recognition to ready, partial, final and failed events. Only a final event for the live operation and original app can call submit. Ending the stream waits for a final result. Stop discards it. Recording is bounded to 30 seconds with a six-second finish timeout.
- Commands.swift parses complete commands before provider selection. Native effects use NSWorkspace, process-directed CGEvent pairs or Accessibility selected-text insertion. Input checks the active process, accessible focus and secure input. Enter also requires the original window and focused element at confirmation.

## Visual operations

1. An unmatched request freezes the target PID, window ID, Quartz bounds and provider. Nothing is captured until the user confirms the destination. The sharing prompt expires after 60 seconds.
2. Screen.swift filters ScreenCaptureKit to that one window, excludes cursor and shadow, and scales the longest side to at most 1280 pixels. The review retains only the current PNG and focused Accessibility element. The image and command travel to the selected planner. The capture and planning budget is 40 seconds.
3. Planner.swift validates one JSON object. A click has integer x and y from 0 through 999, normalized by dividing by 1000. Floor the origin plus the fraction times the window size in points, including negative origins. Retina pixels never directly become screen points. A type action contains one bounded line. Answers and completion have no execution path. All other actions fail.
4. The panel displays the target, proposed effect and image. Approval expires after 30 seconds. On approval a new capture must match the PID, window ID, position, size, focused element and PNG bytes. Verification expires after six seconds. A click also needs an Accessibility hit in the same process and the reviewed window must be topmost at that point. The final check and OS delivery are separate operations, so a desktop race remains possible.
5. Only explicit continuation allows another observation. After 450 ms a new operation checks the same window. A SHA-256 digest detects an unchanged image. Prior action descriptions and the original request accompany the new image. Each step needs review and the fourth ends the sequence. Single actions report dispatch without claiming the application changed.

## Providers

Terra.swift communicates over newline-delimited JSON on stdio. A warm connection reuses one Codex process. Each request starts a new ephemeral read-only thread with approvals disabled, checks the negotiated model and external tool status, and sends an inline PNG. Unexpected server requests or tool items abort the session. Only a final message from a completed turn is eligible. The client unsubscribes after completion and closes the process on interruption. Codex and its account configuration are part of the trust boundary.

Compatible.swift uses a separate ephemeral URLSession without redirects, URL cache, cookies or credential storage. It sends the same instruction, user text and inline image. It bounds the response to 1 MiB. HTTP errors and malformed replies surface in the panel. There is no provider retry or automatic cross-provider routing.

No database, transcript journal, background screen stream or screenshot files are used. Settings persist independently of requests. Model services, the OS and the Codex CLI have their own logging and retention behavior.

## Decisions on 15 December 2026

- Use a local command parser for predictable actions and one native process for the widget and executor. The voice route works without model access.
- Prefer SpeechAnalyzer on supported Macs. It worked on a development Mac where the older recognizer reported availability but system Dictation was disabled.
- Use a 1,000-point grid for both providers. In a synthetic test a small local vision model missed the target with fractional coordinates and located it with integer coordinates.
