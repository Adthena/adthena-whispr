<p align="center"><img src="logo.png?v=2" width="200" alt="Adthena Whispr"></p>

<p align="center">
  <a href="https://github.com/Adthena/adthena-whispr/releases/latest/download/AdthenaWhispr-macOS.zip"><img src="docs/download-mac.svg?v=2" width="220" alt="Download Adthena Whispr for Mac (ZIP)"></a><br>
  <sub>macOS 14 or later · Apple silicon and Intel</sub>
</p>

<p align="center">
  <strong>A Wispr Flow clone for Mac. Free for <a href="LICENSE.md">noncommercial use</a>.</strong><br>
  No Adthena Whispr login or tracking. Just bring your own OpenAI API key.
</p>

<p align="center"><strong>Hold Fn. Speak. Release to paste.</strong></p>

<p align="center"><img src="docs/screenshots/dictating.png?v=2" width="680" alt="Dictating an email. Live text and a recording meter appear at the bottom of the screen."></p>

Adthena Whispr turns your voice into text wherever you’re typing on your Mac. Dictate an email, reply to a message, or talk through a coding prompt without leaving the app you’re using.

## How it works

1. Click any text field, in any app.
2. Hold **Fn** and speak. Your words appear at the bottom of the screen as you talk.
3. Let go. The finished text is pasted where your cursor is.

Press **Esc** to cancel. Press **Control + Option + V** to paste your last dictation again. If you don’t want to use Fn, choose another key in Settings.

## Features

### Everything in one place

Adthena Whispr lives in your menu bar. Open it to see your word count, speaking speed, estimated cost and last dictation.

<img src="docs/screenshots/overview.png?v=2" width="760" alt="Overview page with words today, total words, average speaking speed, estimated cost and the last transcript">

### Fewer mistakes

Tell Adthena Whispr what you usually talk about, which language you speak and what accent you have. English speakers can choose from accents including British, Scottish, Irish, American, Australian and Indian. Your accent also sets UK or US spelling.

Use the slider to choose between seeing live words sooner and giving OpenAI more time to get them right.

<img src="docs/screenshots/accuracy.png?v=2" width="760" alt="Accuracy page with a speed or accuracy slider, topics, language and accent">

### Names and jargon, spelled your way

- **My words** helps OpenAI recognise names, companies and technical terms.
- **Replacements** swaps one phrase for another. Say “my work email” and get the full address.

<img src="docs/screenshots/dictionary.png?v=2" width="760" alt="Dictionary page with a list of words to listen for and a list of replacements">

### Your recent dictations

Copy any of your last five dictations. Only the latest is kept after you quit, and you can turn that off.

<img src="docs/screenshots/transcripts.png?v=2" width="760" alt="Transcripts page with recent dictations and copy buttons">

### Know what you’re spending

See your estimated cost for each dictation, each day and the last 30 days, and work out what a longer piece would cost. At OpenAI’s current rate of $0.017 a minute, an hour of talking costs about $1.02.

<img src="docs/screenshots/costs.png?v=2" width="760" alt="Costs page with a daily chart, totals and a cost calculator">

<sub>All names, text and figures in these screenshots are made up.</sub>

## Install

1. [Download the latest ZIP](https://github.com/Adthena/adthena-whispr/releases/latest/download/AdthenaWhispr-macOS.zip), unzip it, drag **Adthena Whispr** into **Applications**, then open it.
2. Adthena Whispr isn’t notarized by Apple. If macOS blocks it and you trust this download, go to **System Settings → Privacy & Security → [Open Anyway](https://support.apple.com/en-us/102445)**.
3. In **Setup**, add your own OpenAI API key and allow Microphone and Accessibility access. Click a text field, hold **Fn**, and speak.

## Privacy

- Your audio goes straight from your Mac to OpenAI, along with your accuracy settings and My words. There is no Adthena Whispr server, account or tracking.
- Adthena Whispr never saves your audio. Statistics, settings and your last dictation stay on your Mac.
- An API key added in Setup is stored in your Mac’s Keychain.
- Once a day, Adthena Whispr checks GitHub for updates and OpenAI’s public pricing page for the current rate. Neither check includes your key or anything you’ve dictated.

You’ll need an internet connection, and OpenAI charges your API account for what you use.

## Updates

Adthena Whispr tells you when a new version is available. You can also choose **Check for Updates** in the menu bar, or turn off the daily check in **Settings**. Downloaded copies link to the latest ZIP.

## Build from source

You’ll need Xcode or Apple’s Command Line Tools.

```bash
git clone https://github.com/Adthena/adthena-whispr.git
cd adthena-whispr
./build.sh
open "Adthena Whispr.app"
```

Run `./test.sh` to run the checks. If you run Adthena Whispr from this folder, **Update and reopen** in Settings pulls the latest code, builds it and restarts the app.

## License

Adthena Whispr is licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE.md). Commercial use requires separate permission.
