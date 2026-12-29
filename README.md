# WhisprKai

A native macOS menu bar app for push-to-talk dictation. Requires macOS 14 or later, a microphone, internet access and an OpenAI API project with access to GPT Live Transcribe. The included build targets Apple silicon.

## Start dictating

1. Double-click **WhisprKai.app**. New users land on **Setup**. You can reopen it from the waveform menu or the main window’s sidebar.
2. Select **Open API Keys** to sign in to the [OpenAI Platform](https://platform.openai.com/api-keys). Choose your project, select **Create new secret key**, and name it WhisprKai. Copy the full secret while the dialog is open. [OpenAI only displays it once](https://help.openai.com/en/articles/4936850-where-do-i-find-my-openai-api-key).
3. Paste the key into the masked field in **Setup** and choose **Test & Save**. This tests a live transcription session without sending microphone audio. After a successful test, WhisprKai saves the key in your macOS login keychain. No configuration file is needed.
4. Check [API billing](https://platform.openai.com/settings/organization/billing/overview) and project access to GPT Live Transcribe if the test fails. [API usage is billed separately from ChatGPT](https://help.openai.com/en/articles/9039756-billing-settings-in-chatgpt-vs-platform).
5. In **Setup**, click **Allow** for **Microphone** and **Accessibility**. In System Settings → Privacy & Security → Accessibility, turn on WhisprKai. Use **Quit & Reopen** if macOS asks you to restart.
6. Click a text field in TextEdit or another app. Hold **Fn / Globe**, speak, then release. Wait for the recording indicator to disappear before changing focus. **Esc** cancels during recording or transcription.

**Manage your key** in Setup. A failed replacement leaves the existing key in place. **Remove** deletes the saved entry from the login keychain. To revoke a key at OpenAI, delete it on the API Keys page. Use your own key and keep it private.

If Fn opens emoji or switches languages, open System Settings → Keyboard and set **Press 🌐 key to** to **Do Nothing**. You can also choose Right Command, Right Option, Right Control, Right Shift or F13–F19 in WhisprKai settings. Other keys pressed during a hold cancel the recording to preserve normal shortcuts. A hold ends automatically after five minutes.

## Update and repair permissions

If a previous version is still running, double-click **Restart WhisprKai.command** in Finder. This starts the updated app and asks the previous copy at this location to quit. Save any important text from the old version before switching. Subsequent restarts are available from the waveform menu or the bottom of the sidebar. Closing the main window keeps the menu bar app running.

The first two builds were signed ad hoc. [Apple explains why permissions can change between ad hoc builds](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). Version 1.2 uses a persistent local signing certificate. Grant permissions once for this new identity.

1. In WhisprKai → **Setup**, click **Repair…** next to Accessibility if the Mac says it is already enabled but the app cannot use it. Confirm **Reset and request access**. This uses [Apple’s app-specific permission reset](https://developer.apple.com/documentation/xcode/resetting-access-to-protected-resources-in-macos) only for the selected service and this bundle ID. macOS still requires your approval.
2. Turn on WhisprKai in System Settings → Privacy & Security → Accessibility. If an old entry remains, remove it with the minus button. Use **Show app in Finder** and drag this copy of WhisprKai.app into the Accessibility list, then enable it.
3. If Microphone also needs attention, click **Allow** or use its own **Repair…** action. Choose **Quit & Reopen** and try holding Fn in TextEdit.

## Settings and recovery

- **Personal dictionary** applies literal phrase replacements locally after transcription. Enter one pair per line, such as `whisper kai = WhisprKai`. Matching ignores case, prefers longer phrases and avoids partial words.
- **Transcripts** shows up to five recent final transcripts. To reuse the latest text, click the destination field and press **Control + Option + V** or choose **Paste Last Transcript** in the waveform menu. **Copy Last Transcript** leaves plain text on the clipboard for manual pasting.
- **Save the last transcript on this Mac** is on by default. It writes the newest completed transcript, time and estimate to an owner-only, unencrypted file at `~/Library/Application Support/WhisprKai/LastTranscript.json`. Switching it off deletes that file. **Transcripts → Clear** removes both the saved record and in-memory history. Cancelling a recording leaves the previous transcript intact. Earlier versions did not persist transcripts, so the first saved one is the next successful dictation.
- **Statistics** count words before dictionary replacements. Average WPM uses total words and captured audio duration, including pauses. The chart shows the last seven days. Use **Reset statistics** to clear the totals.
- **Show live text** controls the floating preview. **Launch at login** is optional. Keep the app in a stable location before enabling it.

## Transcription costs

Choose **Costs** in the sidebar or **View costs** on Overview. Switch between 7 and 30 days and hover over a bar for that day’s audio duration and estimated cost. Totals cover today, the calendar month and all recorded usage on this Mac. The recording indicator and recent dictations also show estimates. Enter a word count and speaking speed in the calculator to plan future usage.

The [OpenAI model page](https://developers.openai.com/api/docs/models/gpt-live-transcribe) lists GPT Live Transcribe at **$0.017 USD per audio minute** as checked on 29 December 2026. At 150 words per minute, 30,000 words take 200 minutes and cost about $3.40. Include any pauses in the time you estimate.

WhisprKai checks that public page daily while running. Click the refresh icon to check manually. Price checks send no API key or usage data. If verification fails, the app shows the last verified rate and date. Each session keeps the rate in effect when you began speaking.

Estimates use audio duration from the completion event when provided, or the duration of the PCM audio sent over the live connection. Cancelled or interrupted dictations can still contribute if audio was sent. OpenAI’s [usage dashboard](https://platform.openai.com/usage) includes other API activity and is the place to check actual charges.

The app stores daily cost and duration totals locally for up to 31 days plus lifetime totals. It assigns each dictation to its local start day. Earlier versions saved aggregate audio duration only. The upgrade includes those seconds in all-time costs at the original rate and assigns them to a day only when all recorded words came from that one day. Resetting statistics clears the local cost history too.

## How it works

The shortcut follows [Wispr Flow’s Mac controls](https://docs.wisprflow.ai/articles/6434410694-use-flow-with-cursor-vs-code-and-other-ides). Each hold opens one [OpenAI Realtime transcription session](https://developers.openai.com/api/docs/guides/realtime-transcription) using `gpt-live-transcribe`, minimal delay and 24 kHz mono PCM16. Release commits the audio once. Only the final transcript is pasted. There is no recording upload, alternate model or automatic retry. If a live connection fails, dictate the phrase again.

Audio streams to OpenAI while you speak. API usage is billed by OpenAI. Cancellation stops the session and prevents insertion, but cannot retract audio already transmitted. The app saves no audio files. Only the latest transcript is saved locally when enabled. Preferences, dictionary rules and usage totals are stored in macOS user defaults. The app does not send the contents of your clipboard, screen, dictionary or target field to OpenAI.

WhisprKai checks for secure input and compares the foreground app and any accessible focused window and control before sending Command-V. Some apps expose limited focus details or block simulated paste. The app temporarily places the transcript on the clipboard and restores the previous items after about half a second unless something else changes the clipboard. Clipboard managers may see the text, and some app-specific clipboard formats may not be restorable.

## Build and verify

Run these commands in this project folder with Xcode and Swift 6 installed. No third-party packages are required.

```sh
./test.sh
./build.sh
./WhisprKai.app/Contents/MacOS/WhisprKai --check-connection
open ./WhisprKai.app
```

The tests run without a microphone or network. The separate connection check uses the real OpenAI session handshake and sends no audio. For developers, `OPENAI_API_KEY` in the process environment or an optional `.env` beside the app still works. Choosing **Add personal key** and saving it in Setup takes precedence. Removing the saved key reactivates any existing environment key. Neither a key nor the original project path is packaged with the app. Never commit a real key.

The default build creates a dedicated local certificate in `.signing/WhisprKai/`. Keep this owner-only folder private, outside version control, and preserve it between builds. The key stays off the app bundle. No system trust or Keychain changes are made. The build helper uses Apple’s Security framework signing interface at build time. It is a private interface and may need updating with future macOS releases. This personal build is not notarized for distribution.

For a new installation with an existing Apple signing identity you can set `SIGN_IDENTITY` before the first build. Once a stable signature is present, the build refuses to replace the app with a different signing identity. To inspect the designated requirement run `codesign -d -r- WhisprKai.app`. A stable local build identifies the bundle and signing certificate across updates.
