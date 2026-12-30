<div align="center">

<img src="assets/icon.png" width="112" alt="">

# Kol

**Hold the right Option key, speak, let go. Your words appear wherever you're typing.**<br>
In your languages, even several in one sentence.

<a href="https://github.com/moshemishel/kol/releases/latest/download/Kol.dmg"><img src="https://img.shields.io/badge/Download-Kol.dmg-FF5A1F?style=for-the-badge&logo=apple&logoColor=white" alt="Download Kol.dmg"></a>

<img src="https://img.shields.io/badge/macOS-14%2B-1d1d1f?style=flat-square" alt=""> <img src="https://img.shields.io/badge/Apple_Silicon-M1%2B-1d1d1f?style=flat-square" alt=""> <img src="https://img.shields.io/badge/license-PolyForm_Strict-1d1d1f?style=flat-square" alt="">

<sub>[עברית](README.he.md)</sub>

<img src="assets/demo-en.gif" width="800" alt="Holding the right Option key, saying a sentence with filler words, and getting it pasted clean; then asking Pimo to make a message polite">

</div>

## What it does

- **Accurate dictation** in any app, punctuated, without the "um"s.
- **Your languages, mixed:** Kol picks them up from your Mac's keyboards and languages, and you can add more. Speak a language you can't type? Kol writes it.
- **Pimo:** say "Pimo" (PEE-mo) and a request anywhere in the sentence, and it rewrites, translates or summarizes. Works on selected text too.
- **What your Mac plays:** right Option + right Command, and a voice message or video turns into text. Say “Pimo, summarize it” while it plays, and that is done too.
- **WhatsApp voice messages:** save one to Downloads and its text appears.
- **No subscription:** runs on your own OpenAI key. An hour of speech costs about 27 cents.

<p align="center">
<img src="assets/window-en.png" width="400" alt="Kol's window: keys and instructions">
<img src="assets/pimo-en.png" width="400" alt="Pimo: a request inside the dictation">
</p>

## Install

1. Download [`Kol.dmg`](https://github.com/moshemishel/kol/releases/latest/download/Kol.dmg) and drag Kol to Applications.
2. Open it. A three-minute setup walks you through permissions and your key.

The first time, macOS shows a warning. That's expected, and it happens once:

<details>
<summary><b>Why macOS warns, and how to open Kol (30 seconds)</b></summary>
<br>

Apple charges $99 a year to vouch for an app, and Kol is a personal project that hasn't paid for it.
The warning means macOS doesn't know the developer, not that it found a problem. All the code is right here to read.

1. Open Kol, and click "Done" in the warning.
2. Open System Settings › Privacy & Security. Near the bottom it says Kol was blocked: click "Open Anyway".
3. Confirm with your password or Touch ID.

On macOS 14 you can also right-click Kol › Open. Or in Terminal: `xattr -dr com.apple.quarantine /Applications/Kol.app`

</details>

<details>
<summary><b>Privacy</b></summary>
<br>

- Your voice goes only to OpenAI, with your own key. No server in between.
- The key is kept in your Mac's Keychain and never shown again. Other programs you run as your user could read it
  there, so give Kol a key of its own, in an OpenAI project with a monthly spending limit.
- Each recording's file is deleted before it's sent. Only the last dictation, even a cancelled one, stays in memory, so you can replay or transcribe it, until the next one or until Kol quits. History, if you keep it, is text only, from the last week, on this Mac only.

</details>

<details>
<summary><b>Build from source</b></summary>
<br>

You need Apple's Command Line Tools (no Xcode). Run `./build.sh`: it builds, runs the checks and installs to Applications.

</details>

## License and contributing

Source available for personal, noncommercial use ([PolyForm Strict 1.0.0](LICENSE)). You may not distribute your own version or sell it.

Found a bug or have an idea? [Open an issue](https://github.com/moshemishel/kol/issues/new). Want to fix it yourself? Send a pull request, and I'll decide what goes in. [How](CONTRIBUTING.md)
