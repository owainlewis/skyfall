# How Skyfall draws in a real browser

17 December 2026 · macOS · [Run the demo](../README.md#draw-in-the-browser-demo)

## The experiment

Can a voice agent draw something it has never seen, then recognize what actually appeared? Start with a blank page at [JS Paint](https://jspaint.app/). Say “Draw a dog in the browser.” Then ask a fresh model turn “What animal is visible in the middle of the canvas?” The second turn gets the resulting viewport without the first request, its answer or a filename hint.

There is no stored illustration. Terra chooses the geometry and colors. The app has a tool that can draw ellipses and paths. JS Paint handles the actual paste. This demonstrates a browser tool for a real editor. An agent discovering how to draw in an unfamiliar editor by moving the pointer would be a different test.

## The architecture to show on camera

```mermaid
sequenceDiagram
    participant You
    participant Voice as GPT Realtime
    participant App as Skyfall
    participant Page as Private WebKit window
    participant Model as Codex Terra
    You->>App: Share JS Paint
    App->>Page: Load the public editor
    loop While the session is open
        Page-->>App: Replace the latest local frame
    end
    alt Voice
        You->>Voice: Audio through Skyfall
        Voice-->>App: Committed transcript
    else Text
        You->>App: Typed request
    end
    App->>Model: Request and one current viewport
    Note over App,Page: Local sampling continues during inference
    Model-->>App: One drawing made of bounded shapes
    App->>App: Check intent, geometry, page and pixels
    App->>Page: Paste one composited PNG
    Page-->>App: Read back committed pixels and refresh view
    App-->>You: Display verified result or error
    You->>App: What animal can you see?
    App->>Model: Fresh thread with new viewport
    Model-->>App: Answer based on pixels
```

**Capture.** [BrowserPage.swift](../Sources/Skyfall/BrowserPage.swift) owns a nonpersistent WebKit store and one visible window. It takes a [WebKit snapshot](https://developer.apple.com/documentation/webkit/wkwebview/takesnapshot%28with%3Acompletionhandler%3A%29) then waits 500 ms. Slow capture reduces the frame rate instead of growing a queue. A frame expires after two seconds. The active turn holds its reference for validation. No movie or screenshot archive is recorded. Normal site traffic and provider retention policies still apply.

**Voice.** [LiveBrowser.swift](../Sources/Skyfall/LiveBrowser.swift) binds the page revision and URL at speech start. The Realtime session transcribes with action tools off. Both a commit and a final transcript are required. Text enters the same executor. New requests are ignored during an active request except for a spoken stop. Opening the demo from the Realtime menu keeps an already listening microphone on. Skyfall clears the previous turn and waits for the server to acknowledge an audio buffer reset before accepting more speech. A command spoken during page load can run once when the page is ready. A newer utterance, mute or stop discards the queued command. Browser replies appear in the same panel as the request and elapsed time. The ordinary Realtime conversation and business routines remain separate.

**Action.** [BrowserPlan.swift](../Sources/Skyfall/BrowserPlan.swift) checks the reply schema and the user's intent. It accepts at most 64 shapes on a 640 × 360 design surface. Swift passes the data as arguments to fixed WebKit code in an isolated content world. Neither model scripts nor arbitrary keyboard commands are accepted. Drawing compares the actual canvas pixels again inside the paste operation, so a font or animation elsewhere in the editor can change safely. Article links require matching visible text, rectangle and destination, followed by a fresh hit test. Questions recheck the canvas or reading viewport. A changed page, different target pixels, manual interaction or timeout can reject a request. This conservative check can also reject harmless changes. The external editor's DOM and paste behavior are integration dependencies.

**Verification.** JS Paint receives a synthetic paste event with a PNG, using its own [paste handler](https://github.com/1j01/jspaint/blob/master/src/app.js). The system clipboard is untouched. A fixed editor event commits the selection. Skyfall compares the editor canvas against the expected PNG. Matching pixels establish successful delivery. The separate animal question tests meaning. A person still judges whether the picture is any good. Stop cannot retract an event already delivered. A floating selection must be committed or undone before saving.

**Reading.** Wikipedia runs in its own fresh session. A model can identify a visible article link by normalized coordinates. Skyfall resolves the actual anchor and loads only an allowed article URL, then checks the destination. A scroll is local and checked by measuring movement. Neither mode can browse your existing authenticated tabs.

## Would a native screen recorder be faster?

The useful distinction is between **capturing a frame**, **getting it into the model** and **waiting for the model to act**. Apple's [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) can deliver a stream of desktop or window frames. A recorder writing a file would add an unnecessary step. A window stream could help follow changes in other apps. WebKit already has the pixels needed for this experiment and avoids another desktop privacy grant.

[OpenAI reports](https://openai.com/index/meet-skydive/) a gain of 17× or 26× in reacting to a visual cue and clicking, depending on speed tier. Its separate OSWorld 2.1 comparison was about 11 minutes versus 2 minutes per task with similar accuracy. OpenAI describes a continuous desktop feed, streamed audio tokens and inference and client changes. Those results don't isolate video as the cause, establish a 100× speedup, or compare against this drawing test.

| Public interface checked | What the developer can send | Consequence |
| --- | --- | --- |
| [GPT-Realtime-2.1](https://developers.openai.com/api/docs/models/gpt-realtime-2.1) and [Realtime image messages](https://developers.openai.com/api/docs/guides/realtime-conversations#image-inputs) | Audio and explicit image inputs. The model page lists video as unsupported. | An app can select changed frames to send during conversation. Skyfall currently uses this session for audio only in the browser. |
| [GPT-6.1 Terra](https://developers.openai.com/api/docs/models/gpt-6.1-terra) | Text and image input. The public model page lists audio and video as unsupported. | The signed-in Codex path receives one viewport per visual request. It cannot see motion between turns. |
| [Gemini Live](https://ai.google.dev/gemini-api/docs/live-guide) | The live guide documents streaming audio and video at one frame per second. | A candidate for a separate experiment with continuous remote perception. No Google account, key or uploads are involved in this build. |

## Numbers for the demo

These are development runs on one Apple silicon Mac, using the real public JS Paint site, synthesized English audio, OpenAI Realtime transcription and Codex Terra. The first two runs preceded additional interruption checks. Each produced a different drawing and passed independent visual readback. A subsequent optimized surface test rejected a changed viewport during editor startup. It motivated the canvas-specific pixel guard described above. One subsequent dog request was rejected before execution. The retry passed. The raw model response was deliberately not retained, so we cannot attribute that failure to a specific field. The validator now also handles bounded decimal coordinates and repeated path segments. This small sample cannot establish reliability or a speedup over other products.

| Run | Voice through refreshed canvas | Planner | Apply and refresh | Last sampled capture | Frames sampled | Independent answer |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| 1 | 27.16 s | 22.23 s | 0.20 s | 26 ms | 51 | Dog |
| 2 | 29.92 s | 25.24 s | 0.31 s | 27 ms | 57 | Dog |
| 3 | 27.89 s | 22.57 s | 0.65 s | 26 ms | 51 | Dog |

The total starts before generating and playing the test phrase in real time. It excludes browser load, voice connection and the later animal question. Planning includes Codex setup, transport, inference and output decoding. A sample includes snapshot and PNG encoding. Capture runs concurrently with speech and planning, so adding sample durations to the other columns would double count time. No microphone recording was used. For this workload, reducing the number of model output tokens is a more promising experiment than increasing capture frequency.

For a recording, start on the blank canvas, show the request, keep the clock visible through the redraw, then ask the independent question. Show the generated viewport in `.build/browser-dog.png` after `make browser-voice`. The test records this one fixture explicitly. Production only writes a drawing when the user chooses Save PNG.

## The next experiment

Hold the browser controls and scoring fixed. Present a public test page where the intended link changes during the spoken command. Compare capturing after speech, keeping the latest local frame and streaming changed frames during speech with explicit consent. Measure cue to verified effect, wrong-target rate, interruption success, bytes uploaded and cost. Include failed attempts. A still drawing mostly measures geometry generation, so it is a poor proxy for following a moving target.

A voice provider can sit above the same controller. It supplies the user's turn, asks to run a routine or requests a browser tool, then receives the verified outcome. A provider switch would need fresh consent and separate credential handling. The [GPT-Live delegation guide](https://developers.openai.com/api/docs/guides/live) describes a similar separation between conversation and a backend agent. Skyfall's current browser mode only implements the OpenAI transcription and Codex path.
