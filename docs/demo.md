# Live rehearsal

Run this on the same Mac, build, microphone and browser profile you will use on stream. Keep the app bundle in one place. Updating an ad hoc signed build may invalidate privacy grants.

## Text first

Run `make eval` with a private project .env. Then click the Realtime text field in the app. Use one turn per line. Choose a disposable window and verify the visible result after each turn.

1. Open Google Chrome. Check the active browser.
2. Go to google.com. Wait for the empty Search box to have focus. Type “Type swift programming in the Google search bar” into Skyfall. Verify the actual box contains just “swift programming” and no search has been submitted. Close this disposable tab with confirmation. Open a new tab. Verify the count increased by one.
3. Search Google for Swift programming language. Check the query and actual results.
4. Scroll down the page. Check that the top result moves out of view. Scroll up again and check it returns. Switch to the Swift programming language tab.
5. Say or type “Do not close this tab”. The tab count must stay the same.
6. Close this tab. Review the selected disposable tab before confirming and verify exactly one closes.
7. Open Calculator. Start from zero. Say “Insert one plus one”. Verify the expression, then say “Equals”. Expect 2 without a review. Repeat with “Calculate one plus one”. In a disposable browser tab, say “Close this tab”, wait for the approval prompt and say “Cancel”. Repeat with “Confirm”. Check that only the disposable tab closes.
8. End chat and check the mic remains off.

## Realtime preflight

Run `make realtime` with a private checkout .env and API access. This sends generated questions to OpenAI, plays the replies through a silent mixer, validates an unsaved draft against a simulated browser and opens Calculator. No microphone is used. Choose **… → Test microphone locally**. Speak while the meter is visible. If the level stays flat or buffers stop, select another device in **… → Microphone** and repeat. Then click **Start voice**, ask a question, interrupt the answer, then ask to open Calculator. Confirm the foreground window. Check **Mute** stops both playback and listening. The speech bubble shows recent turns until muted. Use the calendar conversation below without opening a real draft on stream.

## Before going live

1. Build and verify with `make check` and `make benchmark`. Run `make voice` on macOS 26 to open Calculator from generated speech. Run `make rehearsal` with a signed-in Codex CLI. It uses generated audio, a simulated browser and synthetic requests to OpenAI. It cannot verify the microphone, Accessibility or the website.
2. Quit older copies and run `make run`. Use **Show app** to identify the running bundle. Grant Accessibility to that copy if you want to use scrolling, keys or clicks. Reopen Skyfall. Check that the permission warning has cleared.
3. Use a clean, disposable browser window with two tabs. Avoid private pages. Mute site playback, keep the microphone away from speakers and disable unrelated notifications. Do not share an active stream dashboard or account page with the model.
4. Try **Start voice** or **Unmute**, wait for **Listening**, say “Open Calculator” and pause. Verify the app opens, then mute. If the mic or English speech assets are unavailable, use the text box.
5. In the disposable browser, type “Scroll down the page” on a page with enough content. Check that it actually moves. Try “Close this tab” on a disposable tab and confirm only after checking the browser. Verify the correct tab closes. A dispatch message alone does not establish success.

## Run the sequence

| Say or do | Expected result |
| --- | --- |
| Start voice or unmute, then “Open browser” | The default browser comes forward. Wait for the listening indicator before each follow-up |
| “Go to YouTube” | The YouTube site loads. Check the browser profile |
| “Search for Claude videos” | The YouTube results page loads. To override context, use “Search YouTube for Claude videos” |
| “Scroll down the page” | The page scrolls and listening resumes |
| Mute | The microphone closes and context clears |
| Start voice or use dictation with Terra AI. Ask “Tell me about the piano” | A short answer appears. Wait for Listening before the next question |
| “How many keys does it usually have?” | The answer refers to a piano |
| “Open Chrome and create an event in my calendar” | One question asks for the missing details. Keep the current app active |
| “Tomorrow at ten thirty AM, call it Project check-in” | Check the Chrome draft, date and 30-minute duration. Mute to cancel without sending to Google |
| “Open VS Code” | Review the proposed app name if Terra resolves an alias. Only approve an installed app you recognize |
| Focus a static public page and ask “What can you see?” | Check the app and contents, then share the window once. Verify the answer against the page |
| “Click the first one” | Approve a fresh observation. Inspect the marker. Approve only a harmless, correct link |

If the preview changes, retry on a static window with video paused. A changing page, a focus change or a popover can invalidate an approval. If a step fails, use **Control + Option + Escape**, reopen with **Control + Option + K** and type the request. Do not demonstrate a protected action that failed preflight. Stop cannot undo delivered input or recall shared data.
