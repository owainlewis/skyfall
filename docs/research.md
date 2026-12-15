# How Skyfall approaches latency

Research notes, 15 December 2026

A fast voice controller has three waits. The recognizer decides that the speaker is finished, the controller decides what to do, and the target app reacts. We can remove the second wait almost entirely for a small vocabulary. That makes “scroll down” a different performance problem from “find the blue button”.

## Skydive

OpenAI's [product description](https://openai.com/index/meet-skydive/) and [launch demonstration](https://www.youtube.com/watch?v=suIHOhNhgao) show overlapping input, planning and execution. A live stream lets the model see an animation settle without asking the client for another screenshot. Audio tokens carry information before a transcript is final. A shortcut, visible feedback and user takeover keep the user in the loop. The [Mac guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) cautions that pointer movement may only pause work. Skyfall should discard pending actions on cancellation.

Two interactions matter for accessibility. A person may want to dictate literal words, or they may want the model to compose something. The [Axios hands-on account](https://www.axios.com/2026/12/15/openai-skydive-review-future-computing) illustrates how often these alternate. An explicit literal typing command makes the distinction predictable. The [launch coverage](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/) also makes a case for keeping voice accessible from the keyboard without hunting for a small menu item.

The [Terra system card, section 10](https://deploymentsafety.openai.com/gpt-6-1-terra/introducing-skydive) describes two levels of synchronous checks. A public Codex client should not assume it inherits those product-specific controls. The app must enforce its own limits on what a valid model reply can do. Text in a screenshot can be an instruction written by someone else.

## Source walkthrough

Both projects were reviewed from pinned MIT-licensed checkouts. The observations below come from reading source and published test data. We did not run the two products against each other.

### Freefall

- [FrameGate](https://github.com/walidboulanouar/freefall/blob/a6bd2ef7f8ec3f9546e16b10a73d0e1864678286/app/Sources/FreefallClient/FrameGate.swift) samples brightness across a grid and calculates changed bounds. Its comments explain how a sparse grid missed small edits and left the planner with an old frame. A fresh observation before a consequential click is worth the extra capture.
- [Immediate commands](https://github.com/walidboulanouar/freefall/blob/a6bd2ef7f8ec3f9546e16b10a73d0e1864678286/src/freefall/instant.py) distinguish short requests from compound tasks. The [planner loop](https://github.com/walidboulanouar/freefall/blob/a6bd2ef7f8ec3f9546e16b10a73d0e1864678286/src/freefall/brain/loop.py) reads complete lines during generation and serializes execution. A batch can save round trips but later steps may assume a menu stayed open. V1 favors a fresh observation after each model action.
- The [safety gate](https://github.com/walidboulanouar/freefall/blob/a6bd2ef7f8ec3f9546e16b10a73d0e1864678286/src/freefall/safety/gate.py) combines hard rules, target labels and risk scoring. A newline in text can submit a form. The [Codex client](https://github.com/walidboulanouar/freefall/blob/a6bd2ef7f8ec3f9546e16b10a73d0e1864678286/src/freefall/providers/chatgpt.py) checks the available tool surface. Desktop authority should remain with the app even if a model returns a convincing command.

### Opensky

- The [speech controller](https://github.com/saadkamal/opensky/blob/a838a07d1c24d1f1a445f79e7a1f7fa44fb6ddb8/app/speech.js) overlaps recognition with the silence at the end of a phrase. Its [scroll experiment](https://github.com/saadkamal/opensky/blob/a838a07d1c24d1f1a445f79e7a1f7fa44fb6ddb8/docs/fast-voice.md) shows that a model can be connected without participating in an action.
- The [Codex integration](https://github.com/saadkamal/opensky/blob/a838a07d1c24d1f1a445f79e7a1f7fa44fb6ddb8/app/codex.js) separates server lifetime from turn lifetime. The [action guard](https://github.com/saadkamal/opensky/blob/a838a07d1c24d1f1a445f79e7a1f7fa44fb6ddb8/app/controls/guard.js) checks the proposal again after approval, watches for a repeated input and avoids a second click after an ambiguous result. These guard against ordinary slow apps as well as model mistakes.
- Its [local pointing tests](https://github.com/saadkamal/opensky/blob/a838a07d1c24d1f1a445f79e7a1f7fa44fb6ddb8/docs/benchmarks/README.md) show that shrinking a screenshot is a tradeoff. A small control may disappear. Test the miss rate as well as response time when changing image size.

## What to measure

| Question | Start | End | What can mislead |
| --- | --- | --- | --- |
| Does the widget feel responsive? | Shortcut or button | First visible feedback | Measuring only after permissions or cold startup |
| Does speech feel fast? | Last voiced sample | First visible change in the target | Ignoring silence detection or timing only the transcript |
| Is local dispatch cheap? | Committed text | Handoff to native executor | Mistaking dispatch for a rendered effect |
| Can the planner react? | New visual cue | First correct validated action | Dropping failed responses or marketing a warm run as cold |
| Does the task work? | Initial request | Verified final state | Treating a model's completion message as proof |

OpenAI's relative reaction times use its own earlier computer-use system as baseline. Opensky's [visual benchmarks](https://github.com/saadkamal/opensky/blob/a838a07d1c24d1f1a445f79e7a1f7fa44fb6ddb8/docs/latency.md) include several different timing boundaries. Neither provides a head-to-head comparison with Skyfall. Keep cold startup, warm inference, human review time, failure count and target rendering separate.
