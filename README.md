# Skyfall

**Control your Mac by voice.** Say “Open browser”, “Go to YouTube” and “Search for Claude videos” in one continuous session. Use GPT Realtime for spoken conversation or choose on-device dictation. Terra handles approved screen requests.

[![CI](https://github.com/owainlewis/skyfall/actions/workflows/ci.yml/badge.svg)](https://github.com/owainlewis/skyfall/actions/workflows/ci.yml)
[![Nightly](https://github.com/owainlewis/skyfall/actions/workflows/nightly.yml/badge.svg)](https://github.com/owainlewis/skyfall/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-6558dd)](LICENSE)

[Install with an agent](#install) · [Build from source](#build-from-source) · [Nightly builds](#download-a-nightly-build) · [Uninstall](#uninstall) · [How it works](ARCHITECTURE.md) · [Demo checklist](docs/demo.md) · [Contribute](CONTRIBUTING.md)

Skyfall is an independent, open-source alternative to [OpenAI Skydive](https://openai.com/index/meet-skydive/) for macOS 14 and later. The menu bar app is written in Swift with no third-party package dependencies.

| What you want | What Skyfall uses | What leaves your Mac |
| --- | --- | --- |
| GPT Realtime voice | OpenAI Realtime API | Microphone audio while on, transcripts, conversation and tool results. API usage is billable. |
| On-device dictation | Apple’s built-in English speech recognition | No audio |
| Run recognized local commands in dictation or text mode | Native Mac controls | No model request |
| Visit a site or search | Your default browser | Website name or search terms go to the site through your browser |
| Ask a question or interpret unfamiliar phrasing | GPT-6.1 Terra through Codex | The request after you choose **Ask Terra**, or automatically with **Terra AI** enabled, including the app name and recent context in chat |
| Find and click a control or ask about a window | GPT-6.1 Terra through Codex | Your request, one approved window image and any relevant chat or step context |
| Draw or read a page in **Browser demos** | An isolated WebKit window and Codex Terra | The site sees normal web traffic. Visual turns send your words and the latest view of this window to OpenAI. Voice also streams audio to OpenAI. |

The screen planner is optional. Try your first command without a Codex account, an API key or a separate model download.

## Install

Paste this into a coding agent that can work on your Mac. It prefers a local build to avoid download warnings. For manual setup, [build from source](#build-from-source) or [download a nightly](#download-a-nightly-build).

```text
Install Skyfall from https://github.com/owainlewis/skyfall for my Mac account.
Check for macOS 14 or later and an existing or running Skyfall first. Reuse a
working copy. If there are multiple copies or one needs replacing, show me
the paths and ask before changing anything. If reusing a copy, skip the
installation steps and report its path and how to reopen it.

For a new install, build main in a fresh temporary checkout with make build
using Xcode 26 or matching Command Line Tools. If those tools are missing,
use the newest published nightly from that repo. Download
Skyfall-macOS-universal.zip and SHA256SUMS from the same release to an
empty folder. Run shasum -a 256 -c SHA256SUMS there. Only extract the ZIP
if the command succeeds and prints "Skyfall-macOS-universal.zip: OK".

Verify the app with codesign --verify --strict --all-architectures and check
the bundle ID is org.skyfall.widget. Stop on any failed check. Create
~/Applications if missing. Copy only the built .build/Skyfall.app or the
extracted Skyfall.app there without overwriting anything. Open that exact
copy, verify the running path and panel, and give me the commit or release
tag and the command to reopen it. Leave the mic off. Don't read secrets, change
privacy settings or bypass Gatekeeper. Explain any manual step I need.
```

**First check** · Leave the mic off. If the field says **Message GPT Realtime**, choose **… → Use on-device dictation** to keep the test local. Type **Open Calculator** and press Return. This tests launching an app without any privacy grants.

To test control on builds with Calculator support, grant [Accessibility](#permissions) to the running copy, then try **Calculate one plus one** with Calculator in front. Check that its display reads **2**.

### Build from source

Use Xcode 26 or the corresponding Apple Command Line Tools for the newest speech engine. Run the following in Terminal.

```sh
git clone https://github.com/owainlewis/skyfall.git
cd skyfall
make build
```

For a new install, create the **Applications** folder in your home folder if needed. Run `open .build` to reveal the build folder in Finder. Copy **Skyfall.app** to **~/Applications**. If you already have a working copy, keep it until you want to update.

### Download a nightly build

The [nightly workflow](.github/workflows/nightly.yml) is scheduled for 03:17 UTC. It runs the Mac checks on `main` and publishes a dated prerelease for Apple silicon and Intel. Unmerged pull requests are excluded. Builds can repeat the same commit. Check the commit in the release notes before updating.

Download **Skyfall-macOS-universal.zip** and **SHA256SUMS** from the same [nightly release](https://github.com/owainlewis/skyfall/releases) into an empty folder. Open Terminal there and run `shasum -a 256 -c SHA256SUMS`. Continue only if you see `Skyfall-macOS-universal.zip: OK`. Extract the ZIP and move **Skyfall.app** to **~/Applications**. If macOS blocks it, [build from source](#build-from-source). Leave Gatekeeper enabled.

## Run

Open the installed copy from Finder or run

```sh
open "$HOME/Applications/Skyfall.app"
```

**Developing Skyfall?** Finish any active session first. The following command quits Skyfall copies running from other paths, including the installed app. Run it from your checkout.

```sh
make run
```

This builds and verifies `.build/Skyfall.app`, opens it and prints its full path and process ID. It reuses an up-to-date process at that path. Hover over the Skyfall title to check the path and ID.

Once permissions work, use **`make reopen`** from the same checkout to open that exact bundle without rebuilding. `make check` and `make package` build a separate copy under `.build/check`. Only use `make run` or `make build` to update the development app when you are ready to check permissions again.

## Uninstall

Quit Skyfall and move the installed app to the Trash, or give your agent this prompt.

```text
Uninstall Skyfall from my Mac. Locate the running and installed copies.
Verify the bundle ID org.skyfall.widget and show me the path. If the target
is ambiguous, or it's a development build, ask me which copy to remove.
Quit only that copy normally. Once it has stopped, move only that verified
Skyfall.app to the Trash. Do not empty the Trash. Verify it's gone from
the install path and report any other copies.

Keep my source checkouts, operations repo, preferences, .env files and
Keychain entries intact. Don't read credentials or reset macOS permissions.
Tell me what remains and how to remove it separately if I choose.
```

For optional cleanup, use **Remove** in briefing settings before quitting to forget saved service keys. Revoke tokens at the provider if needed. The installed app’s Realtime key file lives at `~/Library/Application Support/Skyfall/.env` if you created it. You can withdraw [permissions](#permissions) in System Settings.

## Morning briefing

In the main panel, choose **Start voice**, wait for **Listening** and say **“Run my morning briefing.”** In dictation mode, unmute and enable spoken answers. For a silent check, click **Morning briefing** or type the phrase and press Return in a fresh session. Exit the separate Chrome panel first. Briefings need no Accessibility or Screen Recording permission.

1. Open the gear beside **Morning briefing**. Select your operations repo if it isn't next to the Skyfall checkout. Check the business name and EU project before connecting.
2. Use the links in the panel to get an [Airtime agent token](https://useairtime.com/settings/agents) and a [PostHog EU personal key](https://eu.posthog.com/settings/user-api-keys) with Query Read for the project. Airtime tokens can also allow edits. Skyfall calls only the two read tools. Keep keys out of chat and the repo.
3. For Linear, leave the field empty to use the signed-in Codex CLI with Linear connected. A saved [Linear personal key](https://linear.app/settings/account/security) with read access takes precedence. Blank fields preserve saved keys.
4. Choose **Save and check briefing**. Skyfall stores keys on this Mac in Keychain. Use **Remove** to forget a key. Revoke it at the service to disable it everywhere.

The panel links to one piece to finish, the top assigned commitment and yesterday’s email opt-in submissions versus a week earlier. Spoken summaries leave out daily metrics. Missing services are named. Stop with Control + Option + Escape. With Realtime, the trigger audio goes to OpenAI. The Mac reads out the results locally.

Skyfall reads the heading, numbered **Priorities** and EU dashboard link in `context/business.md` and the **Every morning** section of `.agents/skills/daily-plan/SKILL.md`. This first workflow supports specific rules for content, YouTube, Linear blockers and the opt-in funnel. It does not execute arbitrary Markdown or write a weekly plan. To add trigger phrases or limit the reads, copy [the optional workflow](docs/morning.md) to `workflows/morning.md` in your operations repo. Keep the headings, use one phrase per bullet and number the selected steps from 1. Changes apply on the next run. See [the exact rules](ARCHITECTURE.md#operations-briefing).

## Draw in the browser demo

**Browser demos** opens JS Paint or Wikipedia in a temporary WebKit window. Skyfall uses specific controls for these two sites. It cannot operate your everyday browser through this window. For a real Google Chrome tab, choose **Chrome** and pair with Codex as described below.

Use a signed-in Codex CLI with [Terra access](#codex-terra). Text works without a Realtime key. For voice, [configure Realtime](#gpt-realtime) and allow microphone access. This route needs neither macOS Accessibility nor Screen Recording.

1. Choose **Browser demos** in the idle panel or the Realtime menu. Select **Share JS Paint**. This opens the real [JS Paint](https://jspaint.app/) site in a separate, temporary WebKit window.
2. If the mic is off, choose **Start voice**. An already listening Realtime session stays on when you enter the demo. Say **“Draw a dog in the browser.”** Or type it into **Type a request and press Return** and press Return. Keep the editor untouched until the result appears. Allow about half a minute for a detailed drawing.
3. Ask **“What animal can you see?”** or **“Add a small red heart in the upper right.”** Each request uses the current picture. Wait for each result before starting the next. Replies appear in the panel.
4. Choose **Save PNG** before **End & close**. Say **“Stop”** or press Control Option Escape to cancel work and mute without losing the canvas. If interrupted during a paste, click outside the selection to commit it or use Edit → Undo before saving.

For reading, choose **Share Wikipedia**, then try **“What is the featured article about?”**, **“Open the featured article”** and **“Scroll down the page.”** The two sites have different controls. Paint accepts artwork, Wikipedia accepts visible article links and scrolling. Both support questions. Existing Chrome tabs and other Mac windows remain outside this session.

Sharing starts local sampling in memory. A visual turn sends one current browser view and your words to OpenAI through Codex. While voice is on, Realtime receives audio for transcription. No continuous desktop upload. End the session to stop sampling. Only use public content. [Architecture, timings and video demo notes](docs/live-browser.md).

## Chrome with Codex Computer Use (experimental)

Use this when you want the [desktop Computer Use tool](https://learn.chatgpt.com/docs/computer-use) to work inside Chrome. It requires a running Codex desktop chat with Chrome access and permission to run the local Skyfall helper. There’s one setup message per session.

1. Open Skyfall. If you’re already chatting, choose **Mute** or **End chat**. Choose **Chrome** in the main panel.
2. Click **Copy setup message**. Paste it into a new Codex desktop chat and send. Keep that chat running. The message contains a short-lived pairing key. Keep it private.
3. Wait for **Ready** in Skyfall. Type **Go to google.com** and press Return. Wait for the result. Try **Type swift programming into the search box**, **Search for swift programming**, **Scroll down**, then **Close this tab**.
4. With an OpenAI key, **Start voice** streams microphone audio to Realtime for transcription. Wait between requests. The desktop chat interprets the final words and reports results in the panel. There are no spoken replies in this mode.

Use public, non-sensitive tasks. Codex can see page content and your requests can appear in chat history. The setup asks it to use one new tab, verify each result, avoid account changes and leave existing tabs alone. Skyfall checks the returned tab ID and request ID. It relies on the desktop chat to inspect the page. This mode does not require Skyfall’s Accessibility grant. Codex may request its own permissions.

**Disconnect** ends the local session and stops the mic. For an action already claimed, also stop the Codex chat. Sessions last up to 10 minutes. If the chat stops polling, Skyfall times out. Check the tab before retrying. The ordinary voice and dictation panels still use native controls.

## GPT Realtime

Put a single `OPENAI_API_KEY=...` entry in a private file at `~/Library/Application Support/Skyfall/.env`. A checkout built with `make run` also reads the project root’s ignored `.env` first. Restrict the file to your user with mode 600. Never include it in a release. The [Realtime API](https://developers.openai.com/api/docs/guides/realtime-websocket) uses separate API credentials from Codex.

With a key installed, click **Start voice** or the orb. Wait for **Listening** and say “Open Calculator”. Try “Tell me about the piano”. Wait for **Listening** and ask “How many keys does it have?” Open the speech bubble for the last 30 transcript entries. **Mute** closes the connection and clears the session. The first cloud session requires a click. The mic shortcut works thereafter.

Skyfall streams audio continuously to OpenAI while connected, including nearby voices. Keep private conversations out of earshot. Skyfall plans silently. It sends tool results back for context and reads the actual status with the Mac voice. Realtime answers conversational questions and asks for missing details separately. The model can ask for a screen observation, which always requires separate permission. Recognized commands and validated arithmetic in Apple Calculator can run directly. For navigation, the proposed action must match the original request, including scroll direction or the named tab. With Realtime, literal dictation into a verified empty Google search box in Chrome can also run directly. General text insertion, Enter, tab closure and calendar drafts require review. The model can mishear you. Check the target before approving.

If the meter stays flat, choose **… → Microphone** and select an input for Skyfall. This does not change the Mac’s system default. **… → Test microphone locally** listens for 10 seconds, shows a processed peak and stops. It opens no network connection and saves no audio. If prompted, allow microphone access before speaking. Try the built-in microphone if a headset drops out. All inputs use direct capture. The built-in microphone pauses uploads during spoken replies to reduce echo. Use headphones with external mics. If speaker playback fails, look for the reply in the panel. You can keep using the microphone.

“Open Calculator” runs directly when the name matches the installed app. “Close Apple Calendar” closes the front Calendar window when it is unedited. Bring it to the front first. Closing other apps’ windows requires review, except for Calculator. Skyfall never force quits an app. In Slack, focus the message box before dictating. Skyfall waits briefly for the editor to become accessible. Insertion and sending are separate actions.

### Try the same session with text

Type **Open Google Chrome** into **Message GPT Realtime** and press Return. The microphone stays off. Continue with **Open a new tab**, **Search Google for Swift programming language**, **Scroll down**, then **Close this tab**. Verify the selected tab before confirming. You can also try **Switch to the Swift programming language tab**. Matching uses the active browser’s accessible tab titles and stops if the match is ambiguous. Some browsers do not expose tab titles. Website requests use Launch Services and can open another tab.

To test Chrome field input, send **Go to google.com**, wait for the empty Search box to have focus, then send **Type swift programming in the Google search bar**. Check that the words appear without submitting. Skyfall checks the field value locally. If the field is already populated, the origin or label is unclear, or the wording differs, expect review. For search results in one turn, use **Search Google for swift programming**. Chrome scrolling uses Page Down and Page Up. A page can intercept those keys, so check for visible movement. If a text field or suggestions are focused, click the page first.

For Calculator, send **Open Calculator**, then **Put 1+1 into Calculator**, then **Equals**. Or try **Calculate one plus one** in a single turn. With Apple Calculator in front, Skyfall sends short numeric expressions via the keypad, presses Calculator’s own Equals button when requested and reads the display before reporting the result. This requires Accessibility and the basic English keypad. Start at zero or a previous result. Clear unfinished input before starting another expression. No arbitrary keyboard sequences or clipboard contents are sent. **End chat** drops the conversation. **Quit** closes the app.

Use the **…** menu to switch to on-device dictation. With no key, the on-device controls appear automatically.

## Try on-device dictation

Skyfall stays visible beneath the menu bar. Drag its background if it covers what you need. Click the waveform menu item to bring it forward. You can also start with **“Open Google Chrome”** or the exact name of another installed HTTPS browser. Browser follow-ups stay in that browser.

1. Click **Unmute**, allow the microphone and wait for **Listening**. Say **“Open browser”** and pause for about a second.
2. Wait for **Listening**. Say **“Go to YouTube”**, then wait for the same cue and say **“Search for Claude videos”**.
3. Click **Mute**. Listening continues between commands until muted. Hide also mutes. Confirm ordinary text insertion, Enter, tab closure and reviewed actions.

While muted, type a command and press Return. Opening an app or visiting a website works without Accessibility. If scrolling or tab control reports a permission error, use **Open Settings** in the panel to allow Skyfall under Accessibility. **Show app** locates the exact copy to add. Reopen the app after granting access. Ad hoc builds can need fresh permission after replacement.

| Shortcut | Action |
| --- | --- |
| <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>Space</kbd> | Toggle continuous listening. Mute cancels the current request. |
| <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>K</kbd> | Show or hide the panel |
| <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>Escape</kbd> | Stop the current request and discard pending work |

On a Mac keyboard, **Control** is marked **⌃** or **ctrl**, and **Option** is marked **⌥** or **alt**. If another app uses the shortcut, use the mic button.

## Troubleshooting

| Symptom | Try this |
| --- | --- |
| Nothing happens when I press the shortcut | Click the menu bar waveform and choose **Unmute**. Check for a shortcut conflict warning. |
| The mic never starts | Check [Microphone access](#permissions) and installed English (US) speech assets. On older Macs, check Speech Recognition and Dictation. |
| Skyfall heard the wrong words | Press **Mute** to cancel. Try one short command or type it. Use the exact app name from Applications. |
| Calculator opens but typing or scrolling fails | Allow Accessibility for the copy you are running. Focus a normal editable field or a scrollable view in the target app. |
| A screen action stops during approval | Bring the window to the front and keep it still. A popup, caret or animation may invalidate the preview. |
| Terra is unavailable | Check `codex login status` and [model access](#codex-terra). Ordinary commands still work. |


## Local commands

| Say or type | Result |
| --- | --- |
| `open Calculator`, `launch Safari` | Match an app bundle by name in system, shared or user Applications and Utilities folders |
| `open browser`, `go to example.com`, `open a new browser tab and go to YouTube` | Activate the default browser or open an HTTPS site. Browser preferences control tabs and windows |
| `search for piano`, `search YouTube for piano`, `search Google for piano` | Search YouTube after a recent Skyfall YouTube visit in the same browser, otherwise Google. Name the site to override |
| `scroll up`, `scroll down the page` | Scroll at the center of the front window |
| `new tab`, `close this tab` | Browser shortcuts. Confirm before closing, which can close a window if it is the last tab |
| `next tab`, `previous tab` | Control Tab or Control Shift Tab |
| `zoom in`, `zoom out`, `reset zoom` | Standard Command shortcuts |
| `left`, `right`, `up`, `down`, `tab`, `escape` | Send a navigation key. An initial `press` is optional |
| `enter` | Confirm in the panel before sending Return |
| `type Hello there` | Insert literal text at the selection in a supported editable field |

Use one command per line, up to 500 UTF-8 bytes. Text after `type` is literal. Website commands accept hostnames only. Paths, schemes, ports, literal IP addresses, shell commands and arbitrary files are unsupported. Key mappings and support for Accessibility text insertion vary by app. Keyboard zoom uses US key positions.

## Hands-free approvals

Realtime reads its approval prompts aloud. In Mac dictation, turn on spoken answers for audible prompts. Wait for **Listening for approval** before answering. Long requests show full details on screen.

| When Skyfall asks | Say |
| --- | --- |
| Insert text, press Enter outside Calculator, close a tab, or open a proposed app, site or draft | **Confirm** |
| Send the current window image to OpenAI Terra | **Share window** |
| Perform the visual action on the preview | **Approve once** |
| Perform the action and send the next window image, when offered | **Approve and continue** |
| Dismiss any review | **Cancel** |

Only a fresh, final reply can approve the pending action. Other wording cancels. **Stop** or **Mute** during review ends the voice session. Text-only sessions keep buttons and keyboard shortcuts. Skyfall cannot identify who is speaking. Use headphones in a private space and mute before playing other voices. macOS permission dialogs, Codex chat approvals and saving a Calendar draft remain outside Skyfall’s voice controls.

## Permissions

**Why does macOS ask again?** Local builds and nightlies use [ad hoc signing](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). The signature identifies a particular build. macOS may treat a changed executable as a different app even when its name and location stay the same. Keep one working copy and reopen it without rebuilding.

**Why might a download be blocked?** The checksum checks the download against the release. Skyfall does not yet use [Developer ID signing and Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Those help macOS verify the publisher and check downloaded software. You still decide which privacy permissions to grant.

Grant only the features you need in **System Settings → Privacy & Security**. Launching an installed app by name needs none of these permissions.

- **Microphone** for speech. Use installed US English speech assets. On macOS 26 with current build tools, Skyfall prefers SpeechAnalyzer. The older recognizer also requires **Speech Recognition**. In dictation mode recognition stays on device. Realtime sends your audio to OpenAI. Type if unavailable.
- **Accessibility** for keys, scrolling, text insertion and verifying the target for visual requests. If Skyfall reports blocked access despite an enabled switch, remove the obsolete entry and use **Show app** to add the exact running copy. A newly built ad hoc executable has a different signature. Quit and reopen that same bundle after granting access.
- **Screen & System Audio Recording** for a visual request. Skyfall requests a still image of one window. It does not record system audio. Reopen after granting access.

## On-device dictation with Terra

**Terra AI** starts off. Skyfall remembers your choice and the speaker setting on this Mac. With it off, unrecognized typed commands offer a one-time **Ask Terra · text only** choice. Unrecognized speech gives a hint and keeps listening. Turn Terra AI on to automatically send unfamiliar requests, including missing app names, to OpenAI. Try “Tell me about the piano” followed by “How many keys does it have?” or “Open VS Code”. Confirm any proposed action. A model answer is informational. The speaker button uses the system voice for replies.

Chat keeps the last four requests and results in memory for the same app, including recent website commands and answers about shared screens. **Mute** clears context. It also expires after two minutes of inactivity. Mute before changing subjects or switching accounts. Ordinary chat has no live feed of your browser, so name the site when in doubt. For “What can you see?” and “Click the first one”, expect a separate sharing prompt for each new image.

This mode uses on-device transcription, signed-in Codex for reasoning and the Mac voice for replies. You don't need a separate API key for this setup. If an active speech stream drops, Skyfall retries up to three times. Repeat the interrupted command when **Listening** returns.

Dictation pauses during planning and spoken replies. During a review it listens only for a decision. Wait for **Listening** before speaking again. Keep playback muted when the mic is active. Nearby voices can be mistaken for commands. Do not dictate secrets.

### Try a calendar conversation

1. Click **Start voice** in Realtime or enable **Terra AI** and the speaker, then **Unmute** in dictation mode. Say “Open Chrome and create an event in my calendar.”
2. After the question, wait for **Listening** and say “Tomorrow at ten thirty AM, call it Project check-in.” Stay in the same app for both turns.
3. Review the browser, title, local time and duration. Choose **Open Google Calendar draft** to send the details to Google in a browser URL. The URL may appear in browser history.
4. Check the account and details in Google Calendar. Click **Save** there to create the event or close the draft to discard it.

The draft defaults to 30 minutes. Skyfall cannot verify that you saved it, invite guests or create recurring events. It does not access your calendar account directly.

## Visual requests

Focus a visible window and ask **Find the inspector button and click it**. Review the command, app and destination before choosing **Share window once**. The image can include sensitive content anywhere in that window. Never share secrets. Skyfall keeps no screenshot history. Codex and OpenAI have their own retention settings.

Inspect the proposed point or exact insertion. Command Return activates the highlighted confirmation. **Approve once** executes one action after a second local capture verifies the target. **Approve & share next window image** also sends a fresh image of the same window, the request and prior actions for another proposal. Each action needs approval. The limit is four actions. Stop if an answer, destination or point looks wrong. Changing windows, clicking elsewhere, timing out, or failing verification cancels the operation. Stop cannot recall a request or event already sent.

A changing caret, animation or clock can invalidate a review. A protected or inaccessible field can prevent capture or input. Window snapshots omit other windows, including some popovers. An app can ignore events, and a model can misidentify controls or report completion incorrectly. Verify the actual result.

### Codex Terra

Install and sign in to Codex CLI with `codex login` and access to `gpt-6.1-terra`. Tested with CLI 0.177.4. Skyfall checks `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and the Codex app resources for `codex`. Skyfall uses a local app-server process with **remote inference** and low reasoning effort. Use a trusted CLI and account configuration. Skyfall starts the server only for an approved Terra request.

Skyfall uses the speech assets provided by macOS. You do not need to install or run a separate AI model. Audio stays on your Mac in on-device dictation mode. See [the architecture](ARCHITECTURE.md) for how the app separates speech, commands and screen sharing.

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
| `make brief-voice` | Billable Realtime check with generated speech, sibling operations repo and simulated service data. No microphone. |
| `make brief-linear` | Live read through signed-in Codex with Linear connected and an operations repo. No issue content printed. |
| `make visual-voice` | Billable Realtime speech and Codex Terra with a generated image, two spoken approvals and a simulated click |
| `make handsfree-voice` | Generated commands and approval replies through macOS 26 dictation and billable Realtime, with simulated targets and no mic |
| `make browser-surface` | Opens public JS Paint and Wikipedia. Exercises real paste, cancellation, stale frames and scrolling. No model, mic or personal tabs. |
| `make browser-read` | Opens a public Wikipedia window. Codex selects an article from a viewport. Skyfall verifies navigation and scrolling. No microphone. |
| `make browser-voice` | Billable generated speech and Codex requests. Opens fresh JS Paint, draws a dog, saves the generated viewport to `.build/browser-dog.png` and asks a new turn to identify the animal. |
| `make eval` | Live, billable Realtime text scenarios with simulated Chrome and Calculator, no mic or desktop input |
| `make realtime` | Billable OpenAI API check with the project .env, quiet generated speech at 44.1 kHz, silent Mac playback, simulated Calendar and a real Calculator launch |
| `make rehearsal` | macOS 26, generated voice sequence with automatic pauses, simulated targets, signed-in Terra with synthetic prompts and image |

The Terra check uses a generated red rectangle and never captures the desktop. Live model calls may incur charges. SwiftPM users can also run `swift test` with a working Xcode installation. Use the bundled build for permissions and normal use.

### Measurements

Development Mac, Apple silicon, macOS 26, optimized build. On 16 December 2026, 10,000 mixed commands after 500 warmups measured **0.0083 ms p50 and 0.0122 ms p95** from committed text through controller routing to executor entry. The p95 target is below 50 ms. This excludes UI rendering, permissions, OS event delivery and launch time.

On a synthetic 800 × 400 image, Terra proposed the center (600, 100) in 3.43 s cold and 2.38 s warm. The timer ends at validated coordinates. No click is sent.

The 1280 × 800 synthetic verification benchmark measured 2.34 ms p50 and 2.55 ms p95 for 100 sRGB conversion and digest comparisons. This excludes screen capture. Re-encoding the same test frame as PNG previously took 8.01 ms p50 and 10.39 ms p95.

In a continuous eight-clip generated rehearsal, the interval from the last audio buffer to a final transcript, including automatic pause detection, ranged from 0.53 to 1.23 s. Terra requests took another 1.88 to 4.42 s where used. Browser and Accessibility actions in that rehearsal used simulated targets. See the [live checklist](docs/demo.md) to test the actual microphone, browser and permissions.

A separate generated “open Calculator” check reached a final transcript in 0.95 s after audio ended and confirmed the Calculator window came to the front. An additional synthetic “type hello world” sample was misheard and did not match a local command. Speech recognition can make mistakes. Live microphone to visible change and protected desktop automation still need a permissioned manual run.

## Project notes

We studied [Freefall](https://github.com/walidboulanouar/freefall) and [Opensky](https://github.com/saadkamal/opensky) when designing the command router and review flow. Skyfall is an independent implementation and is unaffiliated with OpenAI.

[Architecture](ARCHITECTURE.md) · [Design](docs/design.md) · [Research](docs/research.md) · [MIT license](LICENSE)
