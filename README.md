# WhisprKai

**Hold Fn. Speak. Release to paste.**

WhisprKai turns your voice into text wherever you’re typing on your Mac. Dictate an email, reply to a message, or talk through a coding prompt without leaving the app you’re using.

WhisprKai lives in your menu bar. Use **Fn** or choose another key that suits you.

- **See your words as you speak** with a live preview.
- **Get names right** with a personal dictionary for tricky spellings and phrases.
- **Paste your last dictation again** with Control + Option + V, even after restarting.
- **Track your usage** with word counts, speaking speed, and estimated costs over 7 or 30 days.

## Install

You’ll need macOS 14 or later and Xcode with Swift 6. Dictation uses your own OpenAI API key and requires an internet connection. API charges apply.

1. Download the project using **Code → Download ZIP** on GitHub and unzip it.
2. Open Terminal in the unzipped folder and run these two commands.

   ```sh
   ./build.sh
   open ./WhisprKai.app
   ```

3. Follow **Setup** in WhisprKai. Then click any text field, hold **Fn**, and start talking.
