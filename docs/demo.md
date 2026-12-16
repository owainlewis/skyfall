# Live rehearsal

Run this on the same Mac, build, microphone and browser profile you will use on stream. Keep the app bundle in one place. Updating an ad hoc signed build may invalidate privacy grants.

## Before going live

1. Build and verify with `make check` and `make benchmark`. Run `make voice` on macOS 26 to open Calculator from generated speech. Run `make rehearsal` with a signed-in Codex CLI. It uses generated audio, a simulated browser and synthetic requests to OpenAI. It cannot verify the microphone, Accessibility or the website.
2. Quit older copies and run `make run`. Use **Show app** to identify the running bundle. Grant Accessibility to that copy if you want to use scrolling, keys or clicks. Reopen Skyfall. Check that the permission warning has cleared.
3. Use a clean, disposable browser window with two tabs. Avoid private pages. Mute site playback, keep the microphone away from speakers and disable unrelated notifications. Do not share an active stream dashboard or account page with the model.
4. Try **Unmute**, wait for **Listening**, say “Open Calculator” and pause. Verify the app opens, then mute. If the mic or English speech assets are unavailable, use the text box.
5. In the disposable browser, type “Scroll down the page” on a page with enough content. Check that it actually moves. Try “Close this tab” on a disposable tab and confirm only after checking the browser. Verify the correct tab closes. A dispatch message alone does not establish success.

## Run the sequence

| Say or do | Expected result |
| --- | --- |
| Unmute, then “Open browser” | The default browser comes forward. Wait for the listening indicator before each follow-up |
| “Go to YouTube” | The YouTube site loads. Check the browser profile |
| “Search for Claude videos” | The YouTube results page loads. To override context, use “Search YouTube for Claude videos” |
| “Scroll down the page” | The page scrolls and listening resumes |
| Mute | The microphone closes and context clears |
| Turn on Terra AI and optionally the speaker. Unmute and ask “Tell me about the piano” | A short answer appears. Wait for Listening before the next question |
| “How many keys does it usually have?” | The answer refers to a piano |
| “Open Chrome and create an event in my calendar” | One question asks for the missing details. Keep the current app active |
| “Tomorrow at ten thirty AM, call it Project check-in” | Check the Chrome draft, date and 30-minute duration. Mute to cancel without sending to Google |
| “Open VS Code” | Review the proposed app name if Terra resolves an alias. Only approve an installed app you recognize |
| Focus a static public page and ask “What can you see?” | Check the app and contents, then share the window once. Verify the answer against the page |
| “Click the first one” | Approve a fresh observation. Inspect the marker. Approve only a harmless, correct link |

If the preview changes, retry on a static window with video paused. A changing page, a focus change or a popover can invalidate an approval. If a step fails, use **Control + Option + Escape**, reopen with **Control + Option + K** and type the request. Do not demonstrate a protected action that failed preflight. Stop cannot undo delivered input or recall shared data.
