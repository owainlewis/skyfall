# Which design should Skyfall borrow?

17 December 2026. This compares project documentation, source and published tests. We have no head-to-head timings from running these apps on the same machine.

**Try Opensky first on a Mac. Study Freefall first when building.** Opensky addresses the install and permission friction we experienced. Freefall gives the clearest separation between finding a target, acting and checking the result. Neither project has shown equivalent end-to-end performance to Skydive on the same desktop workload.

## What OpenAI measured

[OpenAI’s launch report](https://openai.com/index/meet-skydive/) compares two computer-use implementations with GPT-6.1 Terra. Its test of seeing a new cue and clicking showed a 17× gain at default speed and 26× at the fastest setting. On OSWorld 2.1 it reports about 2 minutes per task versus 11, with similar accuracy. This does not measure a browser extension, the Browser Use project, or any of the six projects below.

The [Skydive system card](https://deploymentsafety.openai.com/gpt-6-1-terra/introducing-skydive) describes a desktop agent with real-time action monitoring. OpenAI describes streaming desktop video and audio tokens, with inference and client changes. The public account does not isolate how much each change contributed. I found no evidence that a particular browser technology explains the speedup.

## Evidence for the Mac decision

| Project | Useful design | Evidence and limit |
| --- | --- | --- |
| [Opensky](https://github.com/saadkamal/opensky#how-fast-is-it) | Signed, notarized Mac distribution, setup checks and a persistent live session | Its [scroll test](https://github.com/saadkamal/opensky/blob/main/docs/fast-voice.md) measured 266 ms to changed pixels in an offscreen window. It used generated speech and skipped the model. Its Gemini Live test recognized a color change in 8 of 8 simulated trials, with a timer ending before execution. |
| [Freefall](https://github.com/walidboulanouar/freefall) | Keep recent frames available, find controls by accessibility identity, stream validated commands and check progress separately | Live mode samples about once a second during speech. The README flags its OpenAI live backend as untested and its Mac build lacks Developer ID signing at review time. Its [benchmark](https://github.com/walidboulanouar/freefall/blob/main/BENCHMARKS.md) includes simulated tasks. |
| [Altitude](https://github.com/carbongotfound/altitude) | Compact current state, explicit failure feedback and bounded recovery for a broken model reply | A useful reference for native Mac task continuity. It sends selected still images. Its [report](https://github.com/carbongotfound/altitude/blob/main/docs/REPORT.md) distinguishes implemented features from live checks. |
| [localdive](https://github.com/EschatiaLabs/localdive) | A persistent listener and a separate decision loop that can abandon an old task on correction | Worth testing when offline operation matters. Its local model requirements and results depend on the hardware. |
| [Opendive](https://github.com/BOT-HARI-01/opendive) | Suppress unchanged frames, pace uploads and delegate long tasks while conversation continues | Linux GNOME Wayland is the validated target. Mac support is experimental. |
| [OpenSkydive](https://github.com/nafisfaysal/OpenSkydive#performance) | Practice targets, preparation during speech and a fresh check at dispatch | Its comparison reports 12 of 12 correct initial actions versus Freefall’s 9 of 12 on two simulated screens. One screen was used in tuning. That is useful for regression testing, with no evidence of complete task performance. |

## What to build and test

Keep Swift for the Mac shell and native controls. Use one committed request for text or voice. Local actions can bypass inference. A silent planner proposes other actions. Only the executor reports desktop outcomes. Questions can use a separate conversational response with tools disabled. A request can still be misclassified. No model answer is evidence of a successful action.

For browser work, the next test should use one persistent, explicitly shared tab with page inspection and a visual fallback for canvases. The [public computer tool](https://developers.openai.com/api/docs/guides/tools-computer-use) supports batches of actions and screenshots. [GPT Realtime 2.1](https://developers.openai.com/api/docs/models/gpt-realtime-2.1) accepts audio and image input. A sequence of sampled images is a feasible prototype. The public model documentation does not promise Skydive’s continuous video service or its retention policy.

Run the same requests against a fixed browser fixture, a real blank tab and a real microphone. Require visible results. Type a query without submitting it, correct the query after a layout change, scroll to a named result, draw in a canvas and revise the drawing. Interrupt during a pending action and confirm that no other tab or window receives input. Include failures, retries, model and approval settings, cold starts, median and p95. Measure speech end to first visible change and speech end to verified completion separately. A working browser demo by Codex alone is a baseline, never a pass for Skyfall.
