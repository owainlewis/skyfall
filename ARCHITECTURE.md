# Skyfall architecture

Skyfall is a voice agent with a native macOS control panel. Realtime can propose one tool call at a time. Swift handles execution, including direct app and Calculator controls. A visual request goes through the `observe` tool for sharing approval, then to Terra for a single step. Chrome with Codex is a separate paired session. It cannot be selected automatically by Realtime.

| Job | Implementation | Data leaving Skyfall |
| --- | --- | --- |
| Real-time conversation | GPT Realtime 2.1 via WebSocket | Audio, tool outputs and the local date and zone while voice is active |
| Dictation | Apple’s on-device US English speech recognition | Audio goes to the macOS speech framework on this Mac. No audio uploads in dictation mode. |
| Match and execute common commands | A Swift parser and native Mac APIs | The destination app receives the requested input. No network request or screenshot is needed. |
| Navigate or search | NSWorkspace and the default browser | HTTPS destination and search terms reach the site |
| Interpret unfamiliar phrasing, answer and resolve references | GPT-6.1 Terra via Codex | Approved text, or requests with app name and recent history when chat is enabled |
| Find a control or answer a screen question | OpenAI GPT-6.1 Terra through the signed-in Codex CLI | Only after sharing approval, Codex receives the command and one window image. A continuation also includes prior actions. |

Skyfall ships no model weights, installs no inference server and offers no third-party endpoint. The Apple speech recognizer is the only on-device inference. If its language assets are missing, typed commands still work.

## Browser demos

The two demos are site-specific integrations. They cannot control an existing Chrome tab. The separate **Chrome** button uses the paired Codex desktop channel for a new tab.

[LiveBrowser](Sources/Skyfall/LiveBrowser.swift) owns a separate, explicitly shared WebKit session. Committed Realtime transcripts and typed requests enter the same function. Realtime runs with tools disabled. [BrowserPage](Sources/Skyfall/BrowserPage.swift) samples the visible page continuously into one replaceable frame. During a turn the selected frame remains pinned for validation. A visual request sends one image to Terra. [BrowserPlan](Sources/Skyfall/BrowserPlan.swift) accepts an answer, a visible article link or a bounded list of drawing shapes. The host validates intent, rechecks the page and performs one effect. A native Stop cancels outstanding work and mutes while keeping the drawing available. Closing releases the browser and image.

See [the sequence diagram, measurements and provider comparison](docs/live-browser.md) for the distinction between continuous local capture and live model inference.

## Operations briefing

A shortcut in [Controller.swift](Sources/Skyfall/Controller.swift) runs before normal text and voice routing in the main panel. Realtime waits for both a committed item and its final transcript, in either order. A match consumes that item locally and requests deletion from the Realtime conversation. Only other items create normal model responses. In voice mode, local speech synthesis reads the summary and Skyfall pauses microphone uploads during playback. The Realtime provider still receives the trigger audio. The app never adds business results to model history. Opening settings stops the session.

[BriefRules.swift](Sources/Skyfall/BriefRules.swift) resolves the operations folder and reads only three bounded UTF-8 files. The business heading labels the card. A content-first numbered priority puts content first in speech, and a YouTube priority favors video when no open slot matches. The daily-plan morning section selects Airtime and Linear by name. A blocker mention adds urgent and waiting issues to due work. PostHog supplements the panel. The optional [workflow](docs/morning.md) can add exact phrases and choose an ordered subset of reads. Unsupported steps fail before network access. This is a limited interpretation of the SOP. Weekly planning, standup retrieval, checking assets and subscriber reconciliation remain manual.

[BriefClients.swift](Sources/Skyfall/BriefClients.swift) runs the selected reads concurrently, using London dates and fixed destinations. Results appear in workflow order. Each error stays on its own row. Direct HTTP calls reject redirects and use ephemeral sessions without a cookie store or response cache.

* Airtime uses MCP `get_week` and `list_items` for Writing. Prefer unfinished work scheduled today, then writing that could fill a slot, then the next unfinished piece this week.
* Linear checks assigned GRA and ENG issues, ranking due or overdue work, urgent work and GRA’s Review / Waiting state. With a personal key it uses GraphQL. Otherwise [ConnectedLinear.swift](Sources/Skyfall/ConnectedLinear.swift) starts a separate ephemeral read-only Codex app-server thread, calls only `codex_apps` → `linear.list_issues` and closes it. It requests a limited field set and fails on incomplete pagination. It never starts a model turn. The Terra planner still disables apps.
* PostHog uses the EU project linked in business.md. A fixed HogQL query counts `email_opt_in_submitted` events yesterday and seven days earlier. These are submissions, not unique subscribers. Missing periods suppress the comparison. A zero with observed page views prompts a tracking check.

[BriefSettings.swift](Sources/Skyfall/BriefSettings.swift) stores the folder path in defaults and service credentials in device-local Keychain items. Service text is displayed as data. The controller discards stale and cancelled results. No briefing history is saved by Skyfall.

## What counts as success

The [Freefall guide](https://freefall.site/modes/) describes several ways to control a desktop. Its [instant command path](https://github.com/walidboulanouar/freefall/blob/8fc22dd0255aebf05d1aa777dd2920ebdcdd472a/src/freefall/server/session.py#L1337-L1376) shares checks and acknowledgements with model commands. Its [planner](https://github.com/walidboulanouar/freefall/blob/8fc22dd0255aebf05d1aa777dd2920ebdcdd472a/src/freefall/brain/loop.py#L2464-L2505) can decline a completion claim after an ineffective action. These are separate checks. A valid request can still fail in the target app.

Skyfall keeps execution in Swift. Realtime proposes actions, Terra handles approved observations, and the briefing reads services directly. Each path has different evidence of success.

| Request | Evidence available to Skyfall | Remaining uncertainty |
| --- | --- | --- |
| Open an app | Launch Services returns a process and Skyfall checks it came forward | Its document may still be loading |
| Type into Chrome | The same field contains the expected edit after each character | A partial prefix can remain if focus changes |
| Enter arithmetic in Calculator | Accessibility showed the requested expression or its last expression and numeric result | A result is read back, without independently evaluating the math |
| Scroll or send a shortcut | Input was posted to the target process | The page or tab may be unchanged |
| Click an approved target | Window, pixels, focus and hit target matched before posting | A follow-up frame can show a change without proving the task finished |
| Run the briefing | Each service returns structured data or a separate error | Missing service data remains unknown |
| Paired Chrome | A matching Codex request and tab receipt | The desktop operator checks the page, and Skyfall cannot independently verify that receipt |

Checking target identity before delivery prevents stale input. Checking the visible effect afterwards is separate. When evidence is missing, preserve uncertainty and avoid automatic retries. Do not add background screen capture to local commands to infer success.

## Paired desktop Computer Use

A standalone Codex app-server advertised the bundled Computer Use tool on our test Mac, but invoking it failed because the browser access host was unavailable. The desktop chat could access Chrome through its extension. We keep the Terra planner isolated. Its process never gets browser or execution tools.

In the separate Chrome panel, the user sends a setup message to a running desktop chat. This hands the chat a session key and instructions for the Skyfall executable’s `--codex` client. The app never submits a chat automatically. `DesktopChannel.swift` exchanges encrypted messages over two same-user FIFOs under a private temporary directory. A directory lock serializes helper invocations. Neither audio nor commands are written to those files. Treat the clipboard, helper arguments and chat history as private. A local process with the pairing key can participate until disconnect or timeout.

`ComputerUse.swift` holds one pending request. Typed input or a committed Realtime transcription goes directly to that session. The voice path disables Realtime tools and response generation. A `next` poll returns a request ID, untrusted text and the expected tab ID or `new`. A single `claim` succeeds before the 60-second deadline. `done` accepts a fixed outcome for the claimed ID and bound tab. The first successful visit or search binds the new tab. A reported close clears it. Unverified effects return `blocked`. The desktop chat enforces browsing scope and checks the UI. The protocol validates receipts but cannot independently prove a page changed or revoke a browser operation after claim. There is no native input fallback.

The client polls for up to 25 seconds at a time. A missing initial connection expires in two minutes, a missing idle heartbeat in 35 seconds and a session in ten minutes. Stop tears down both pipes and discards pending input. The offline tests exercise encrypted transport, stale results, timeouts, mismatched tabs and transcription ordering. The opt-in `.build/checks desktop-demo` requires a live Codex operator following the setup protocol, Chrome and the checkout’s Realtime key. It uses synthetic requests and generated audio.

## Why split speech from planning?

“Open Calculator” needs a transcript and an exact app-name match. Giving a general-purpose model the screen for that task adds latency and exposes unrelated information. The local parser handles it directly. “Find the inspector button” depends on what is visible, so Skyfall offers a separate, supervised Terra request.

We tried both speech paths with generated “open Calculator” audio. Apple finished in 46, 51 and 272 ms after the final audio buffer. Sending a finished WAV to OpenAI GPT-6.3 Astra through Codex took 4.60 s cold and 2.69 s warm to return a transcript. These were small trials with different timing boundaries. Apple can process audio while the user speaks and keeps it on the Mac. This earlier transcription trial used a different path from the streaming voice mode.

Recognition is fallible. A separate synthetic “type hello world” sample was misheard. Partial results never trigger input. Users can type when exact spelling matters.

## Request flow

```mermaid
flowchart TD
    Mic[Microphone] -->|Start voice| Voice[OpenAI Realtime session]
    Voice -->|Committed final transcript| Trigger{Morning briefing?}
    Trigger -->|Yes| Brief[Read operations rules and selected services]
    Brief -->|Results stay local| Panel
    Text -->|Realtime| Trigger
    Trigger -->|No| Fast{Local desktop command?}
    Fast -->|Yes| Local
    Fast -->|No| Response[Silent AgentTurn decision]
    Response -->|Conversation or clarification| Reply[Tools disabled]
    Reply --> Playback[Mac audio output]
    Response -->|Unsupported or missing tool| Blocked[No action taken]
    Response -->|One completed tool call| Gate[Validate proposal and target]
    Gate -->|Matches final local command| Router
    Gate -->|Needs review| Confirm
    Gate -->|Visual task| Share
    Execute -->|Tool result for context| Voice
    Execute -->|Actual status| Panel
    Panel -->|Voice session| Spoken[Mac speech synthesis]
    Mic -->|On-device dictation| Speech[Apple speech on this Mac]
    Speech -->|Final transcript after a pause| Router
    Router -->|Briefing phrase| Brief
    Text[Typed command] --> Router[Controller and Swift parser]
    Router -->|Supported command| Local[Native action]
    Local -->|Confirm Enter or tab closure| Execute[Mac executor]
    Router -->|Ask Terra or chat enabled| Intent[Terra text request]
    Intent -->|Validated app, browser or navigation proposal| Confirm{Approve?}
    Confirm -->|Yes| Execute
    Intent -->|Answer| Panel
    Intent -->|Needs current screen| Share{Share this window?}
    Router -->|Direct visual request| Share
    Share -->|Yes| Capture[Capture one window]
    Capture --> Terra[OpenAI Terra via Codex]
    Terra --> Validate[Validate one JSON result]
    Validate -->|Answer or done| Panel[Show result]
    Validate -->|Click or text| Review{Approve this action?}
    Review -->|Yes| Verify[Recapture and verify target]
    Verify -->|Unchanged| Execute
    Execute -->|Explicit continuation only| Capture
```

Declining either prompt ends the request. Stop, timeout, failed checks and unexpected input cancel pending work.

## Realtime voice

[Realtime.swift](Sources/Skyfall/Realtime.swift) owns one ephemeral WebSocket per session. An unmute opens the connection to OpenAI using a user-owned key read from disk. Only the local executable reads the key. [VoiceAudio.swift](Sources/Skyfall/VoiceAudio.swift) binds an AVCaptureSession to the selected microphone. Its serial callback converts the actual input format to 24 kHz mono PCM16. Listening starts on the first valid buffer. A capture ID discards queued buffers after stop. Playback starts a separate, output-only AVAudioEngine on the first spoken model reply. If speaker startup or scheduling throws, the panel shows transcripts and continues accepting commands. The next session retries playback. A local microphone check never creates the playback engine.

The previous shared voice processing graph could fail on startup with OSStatus `-10875` even with working speakers and microphone. Direct capture gives up system echo cancellation. To limit feedback, Skyfall skips uploads from the built-in mic during streamed playback and for 300 ms after it drains. Wait for **Listening** before speaking again. A bounded queue serializes writes. Mute closes the socket, cancels playback and invalidates pending work. Network or capture failure stops the session visibly. No retry replays an action.

The local microphone test uses the same capture and conversion as the live session, with no WebSocket. It stops after ten seconds. A decaying peak limits the boost for quiet inputs to eight times their original amplitude. The panel shows the processed level and input name. Four seconds without buffers stops the session with an error. A silent buffer still counts as an active input. Changing inputs stops the session and only changes Skyfall’s saved device ID.

Server voice activity detection commits after 700 ms of silence. Outside local and paired routes, typed and committed voice requests create the same [AgentTurn](Sources/Skyfall/AgentTurn.swift). Each response has a unique token. The first pass requires a tool call, requests text output only and discards any streamed narration. A conversation or clarification decision can ask for a second response with tools disabled. That pass cannot trigger an action. It adds a round trip for conversation. Explicit recognized commands and common visual references cannot take that path. The classifier can still misinterpret unfamiliar wording. On external microphones, new speech interrupts playback and truncates unplayed audio in the session. Only a completed response may propose a single `mac_action`. The first final transcript of the active turn is fixed before requesting a response. Late transcripts, repeated starts and changes to the visible history cannot authorize an action. Typed turns bind the original submitted text. Navigation must match the complete command including direction, or the controller declines it. A named tab needs an explicit request for that title and a unique match in the browser. Other actions use the same reviews as the Terra path. Visual requests preserve the user’s words separately from any model-generated hint for resolving references. They share a window only after permission. Terra proposes the step and Skyfall owns the approval. Tool results go back into context. Skyfall displays the executor’s status and uses Mac speech synthesis to read it directly in voice mode. The model does not summarize an execution result. Skyfall displays up to 30 transcript entries in memory. Provider retention is separate.

[VoiceOrb.swift](Sources/Skyfall/VoiceOrb.swift) hosts an offline copy of the particle and mesh renderer from agent-realtime-chat. The nonpersistent WebKit view receives the phase, a numeric volume level and reduced-motion preference. Its content security policy blocks external resources. The native SwiftUI panel handles all input.

### Realtime text and evaluation

The text field starts a separate microphone-free Realtime session with text output. A submitted message binds its target on Return, before connection setup. It uses the voice tool schema, proposal validation and action dispatcher. The app keeps one conversation until End chat. Text mode displays the local action result directly. It still sends the tool result to the conversation, without requesting a second generated summary. Explicit tab selection searches native Accessibility controls only and rejects ambiguous names. Calculator uses a restricted numeric keypad mapping with a foreground bundle and window check. Neither tab titles nor field contents are collected for planning.

`make eval` sends a multi-turn script to the real model, with simulated desktop adapters tracking selected tabs, searches, scrolls, arithmetic input, confirmation and cancellation. These checks can detect incorrect proposals and routing. They cannot measure OS permission grants or real website effects. Use the manual checklist for those.

## App and input

[Widget.swift](Sources/Skyfall/Widget.swift) hosts a SwiftUI view in a nonactivating AppKit panel. An LSUIElement app provides the menu bar item and Carbon hotkeys. The panel starts below the menu bar on the right and stays visible across apps, command dispatch and browser follow-ups. It ends editing before dispatch. Only Hide or the panel shortcut orders it out. The menu bar waveform always raises the panel. The idle panel checks Accessibility and links to the relevant Settings pane without modifying permissions.

[Controller.swift](Sources/Skyfall/Controller.swift) owns the operation UUID on the main actor. Stop changes the UUID before cancelling timers, audio and outstanding work. Async callbacks must still own the live UUID before they can proceed. Approval is consumed before verification begins. A second click cannot reuse it. The controller watches app activation changes and observed external input. Global keyboard observation depends on macOS permissions.

[LiveSpeech.swift](Sources/Skyfall/LiveSpeech.swift) uses SpeechAnalyzer on supported macOS 26 systems. [Speech.swift](Sources/Skyfall/Speech.swift) requires on-device recognition on the older SFSpeechRecognizer path. Each explicit unmute starts a session. Each utterance has a separate operation ID. Idle recognition streams renew after 45 seconds, deferring renewal by up to 10 seconds for active speech, and resume after actions, answers and recoverable errors. An 850 ms stable transcript requests finalization. Audio activity can defer that request until 600 ms of quiet, with at most two extra seconds for noise. Only the final transcript can dispatch. For short speech with no partial result, 1.25 seconds of quiet after detected sound requests finalization. The mic pauses during planning and spoken answers. Reviews listen for one decision. Mute, Hide or the global stop shortcut cancels work, clears context and prevents late callbacks from restarting the mic. The session never starts automatically on launch. Speech does not authenticate a speaker.

When an active stream fails or finalization times out, the controller invalidates the old operation before retrying after 100, 200 and 400 ms. A successful final transcript resets the retry budget. Permission and startup errors stop listening. During text interpretation, same-app input allows a conversational answer or a fresh browser review, while invalidating focus-dependent proposals. Dictation remains turn-based and does not stream audio to a remote voice session.

[Commands.swift](Sources/Skyfall/Commands.swift) matches complete commands. NSWorkspace opens installed apps by name. Process-directed CGEvents send navigation, scrolling and approved clicks. Accessibility inserts literal text without the clipboard. Input requires an accessible target and rejects detected secure fields. General spoken text insertion, Enter and closing a browser tab require approval against the same window and focus, expiring after 15 seconds in text mode or 30 seconds during voice.

[VoiceReview.swift](Sources/Skyfall/VoiceReview.swift) gives each pending decision a separate lifetime, even within one visual operation. It gates input during the local prompt, then accepts a final, exact reply. Realtime clears queued audio, waits for the server acknowledgment, keeps the original function call open and consumes the reply without asking the model for another action. Dictation opens a separate recognition stream. Both paths call the same one-shot handlers as the buttons. Cancellation, expiry, mute and a new request retire the listener. A phrase authorizes one choice only. The microphone cannot authenticate the speaker.

[AppControl.swift](Sources/Skyfall/AppControl.swift) resolves exact installed app names before requesting a Realtime action. The resolver tries the exact name first, then removes optional “the” and “app” around the name. Browser launches remember the verified browser process for follow-ups. Named window closing requires a matching foreground app, an unedited standard window, unique matching window bounds and an enabled close button. Only system Calendar and Calculator skip review. The app presses Close once and checks that the original window disappeared. It never force quits or responds to save prompts.

For Electron editors, [BrowserInput.swift](Sources/Skyfall/BrowserInput.swift) requests the app’s [accessibility tree](https://www.electronjs.org/docs/latest/tutorial/accessibility/) and checks for a focused editable field up to twelve times. This cannot grant macOS Accessibility access. After review, Skyfall checks the target, selection and resulting text as it types. It stops on a mismatch without retrying a character.

[CalculatorInput.swift](Sources/Skyfall/CalculatorInput.swift) handles explicit arithmetic before general planning in typed, local and Realtime sessions. It binds the foreground Calculator process and window and checks the basic keypad display through Accessibility. Input is limited to numeric keypad events. Equals uses the actual button through AXPress. Polling reads the expression and result, never repeats input and stops on a changed target. The display stays local. Realtime still receives spoken audio for transcription.

[BrowserInput.swift](Sources/Skyfall/BrowserInput.swift) handles two Chrome behaviors. Chrome can ignore process-directed wheel events, so Skyfall sends a Page Up or Page Down key to the verified foreground process outside editable controls. The result reports dispatch only. Chrome can also acknowledge an Accessibility selected-text write without editing the page. Skyfall sends a Unicode key pair to the Chrome process for each printable character. Before sending the next character, it checks the operation, foreground window, focused element, value and available selection against the expected edit. A missed key stops the operation without a retry. A partial prefix may remain. Existing text and URLs stay on the Mac.

Realtime can skip review for an explicit literal insertion when the same field remains focused from the start of the turn, its label is Search, its enclosing web area is an HTTPS Google search page, and it is still empty at delivery. This exception never submits the query. The general input path retains review if the field or transcript cannot be verified.

[Browser.swift](Sources/Skyfall/Browser.swift) accepts HTTPS hostnames and constructs queries with URLComponents. Launch Services dispatches to the default browser. The last search site is a short-lived hint for the same browser process, cleared by Stop, observed interruptions and tab changes. Skyfall does not inspect browser history or verify page load.

## Conversation and intent

[Conversation.swift](Sources/Skyfall/Conversation.swift) holds up to four text turns scoped to one app process for two minutes. Mute clears them. Answers can be spoken with AVSpeechSynthesizer, interrupted by Stop or the next request. In dictation and local text mode, known local commands bypass inference. In Realtime, ordinary requests still need a model response. Local briefing triggers, explicit app and browser launches, named window closes, Calculator arithmetic and review replies are handled separately. A missing app name can be reinterpreted, while denied native input never falls through to a model request.

An unfamiliar typed command offers explicit text or visual sharing. Voice sessions with Terra off explain unmatched speech and continue listening. With chat enabled, the controller sends a JSON envelope with the request, app name and relevant prior turns. Each model call uses a fresh Codex thread. The text schema permits an answer, a request to observe, or an approved application, website, search, calendar draft or limited navigation action. It forbids clicks and typing. The visual schema below has separate capabilities. Model approvals are single use. Text history can include answers about a window or searches, so treat follow-up context as potentially sensitive.

[CalendarDraft.swift](Sources/Skyfall/CalendarDraft.swift) converts a title, local wall time, duration and browser name into a [Google Calendar event link](https://developers.google.com/workspace/calendar/api/concepts/inviting-attendees-to-events). The text request includes the local time and zone so Terra can resolve relative dates. Skyfall rejects invalid or ambiguous wall times and checks the zone and future start again before dispatch. The destination is fixed, dates are encoded in UTC and the browser must handle HTTPS. Approval opens the editor. Saving is a separate action in Google Calendar.

## Screen sharing and execution

1. **Bind the request.** Freeze the front application PID, window ID and Quartz bounds. The share prompt names the destination and expires after 60 seconds. No screenshot exists yet.
2. **Observe once.** [Screen.swift](Sources/Skyfall/Screen.swift) uses ScreenCaptureKit for that window only. The image omits cursor and shadow. The longest side is at most 1280 pixels. The capture and planning budget is 40 seconds.
3. **Ask Terra.** [Terra.swift](Sources/Skyfall/Terra.swift) talks to Codex app-server over stdio. The process stays warm, but each request gets a fresh ephemeral, read-only thread. Skyfall disables external servers and tool features, checks the negotiated OpenAI provider, model, sandbox and tool status before sending the image, then rejects unexpected requests or tool items. It accepts one final message from a completed turn and unsubscribes. Codex and its configuration are part of the trust boundary.
4. **Validate.** [Planner.swift](Sources/Skyfall/Planner.swift) accepts one answer, completion, click or literal insertion. Visual replies cannot launch programs or submit keys. For clicks, both coordinates must be integers from 0 to 999. Convert each to Quartz points with `floor(origin + size * coordinate / 1000)`. This works for Retina scaling and negative display origins.
5. **Review and recheck.** Show the exact insertion or the marked point. Review lasts 30 seconds. On approval, a second local capture must match the original window, focus and SHA-256 of the dimensions and packed sRGB pixels within six seconds. The same pixels back the preview and upload. Only shared images are PNG encoded, off the main actor. A click also needs a matching Accessibility hit and the approved window must be topmost at that point. The OS can still change between the final check and delivery. A blinking caret or animation can invalidate a legitimate review.
6. **Continue only by choice.** Approve once ends after dispatch. If the user also authorized another observation, wait 450 ms, verify the same window and compare the new image with the previous SHA-256 digest. Unchanged pixels stop the sequence. The next proposal requires its own approval. Four actions is the maximum.

The ordinary desktop planner keeps no screenshot files, transcript journal or background screen stream. The current review holds one image in memory. Codex and OpenAI have their own account and retention settings. Stop cannot retract a request or input already delivered.

## Build and checks

SwiftPM describes the executable and XCTest target. Make compiles the same sources with the Apple SDK, creates an ad hoc signed app bundle and runs a standalone version of the offline suite. See the [verification commands and timing boundaries](README.md#verification) and [design notes](docs/design.md).

## Design review, 17 December 2026

See the [comparison of six open-source projects and Skydive](docs/architecture-review.md).

The live browser exercise used Codex directly to draw a puppy in JS Paint. It required selecting tools, dragging, filling shapes, inspecting the canvas and correcting earlier strokes. The normal Skyfall planner cannot execute that workflow. It accepts single clicks and text, and the paired Chrome session has no drawing result. A test that only verifies dispatch cannot establish that a picture exists.

[Skydive](https://openai.com/index/meet-skydive/) overlaps audio, desktop video and actions. [Freefall](https://github.com/walidboulanouar/freefall) keeps recent frames locally, streams commands to a safety gate and can route short commands without planning. Its Live mode samples screen images during speech. Skyfall does not inherit Skydive’s model access, performance or data handling guarantees.

A browser-first experiment would bind one approved tab to a persistent session. Give voice and typed requests the same task ID, invalidate it on interruption, and use the [computer tool](https://developers.openai.com/api/docs/guides/tools-computer-use) for short action sequences including drags. Recheck targets after a pause or review, as in [ModelFlare’s worked example](https://modelflare.dev/articles/openai-skydive-architecture). Read the page or canvas after each meaningful change and report only what the app can verify. Keep personal tabs out of the test. Measure time to first visible change, time to verified completion, wrong-target actions and interruptions. This is a proposed experiment. The shipping panel still uses the separate paths described above.
