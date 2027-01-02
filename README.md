<img src="docs/icon.png" width="128" alt="MacKnife icon">

# MacKnife

Control your Mac by text or voice, right from the menu bar. Simple commands run instantly on your Mac, everything else is handled by the AI you choose: Claude, ChatGPT, Gemini, Grok, DeepSeek, Perplexity, Muse or a local model.

> **Language:** English by default. For German, open the settings and choose **Deutsch** under **Language / Sprache**. Typed commands work in both languages at any time, and speech recognition can be set separately.

> **MacKnife was called Sidelight up to version 0.9.** Updates, settings, API keys and the local AI carry over. After an update from Sidelight the file in your Applications folder keeps its old name. Some internal names, such as the data folder and the app id, also stay `Sidelight`, because updates, settings and saved keys depend on them.

[Ausführliche deutsche Anleitung](docs/README.de.md)

## Features

- **Launcher and command bar:** press ⌥Space, type the first letters of an app or a whole request. Apps you open often move to the top (learned only on your Mac).
- **Voice:** hold ⌥Space and speak. Speech is recognized on your Mac. An optional wake word (default "Jarvis") works hands-free.
- **Instant commands without AI:** open apps and websites, volume, dark mode, notes, timers, move a file to the Trash.
- **AI for everything else:** the AI can click, type, scroll and use menus in your apps to finish multi-step tasks.
- **Follow-up questions:** if MacKnife asks something back, type your answer right below the question or speak it. It remembers the conversation for up to 10 minutes, or until you close the answer.
- **Questions and web search:** answers appear in a small overlay, with sources when it searched the web.
- **Ask about your screen:** press ⌥S, select an area, ask a question about it.
- **Calls and messages in the background:** "Call Mom", "Message Mom: I'll be late". Your current app stays in front. By default MacKnife asks first; you can turn that off separately for calls and messages.
- **Discord and Root:** "Message Max on Discord: On my way" opens the chat and types the text. You press Return yourself. The settings hold your main messenger for messages without a named service.
- **Menu bar values and overview:** CPU, GPU, memory, temperatures, battery, network, disk, power, fan and more, as numbers or colored bars. Click them for an overview with an internet speed test.
- **Your own menu:** choose what the menu shows and in which order: readings, speed test, Keep Awake, AI limits, copy history, volume mixer, file converter, timers.
- **Dynamic Notch:** live activities next to the camera, your tools when you point at it, and, if you want, all notifications in one place. See [Dynamic Notch](#dynamic-notch).
- **Keep Awake:** for 15 minutes up to without end, on request also with the lid closed. The menu bar icon then is an orange coffee cup.
- **File converter:** images, RAW photos, video, audio, documents, e-books, tables, archives, 3D models and subtitles. See [File converter](#file-converter).
- **Copy history, volume mixer and Cleaning Mode:** find what you copied earlier, set the volume of each app, turn the keyboard off to wipe it.
- **AI limits and approvals:** see how much of your Claude Code limits is used, answer its questions and approve its actions. See [AI limits and approvals](#ai-limits-and-approvals).
- **Styles:** the black gradient, your own gradient colors, or Classic, which looks like the older Spotlight.
- **Translation:** "Good morning in German".
- **Fake Sleep:** press ⌃⌥⌘F to turn all screens black and block keyboard and mouse while the Mac keeps working. Unlock with Touch ID or your own password.
- **Works with Claude and Claude Code:** Claude can control your Mac through MacKnife without an API key, protected by Touch ID.

## Examples

| Say or type | What happens |
|---|---|
| `Open Safari and go to YouTube` | Opens YouTube in Safari |
| `Set a timer for 5 minutes` | Starts a timer |
| `Create a note with milk and bread` | Creates a note in Apple Notes |
| `This is too loud` | Lowers the volume (AI) |
| `Play the newest MrBeast video` | Finds and plays it (AI) |

## Updates

MacKnife looks for a new version once a day and asks before installing it. You can also choose **Check for Updates …** in the menu, or turn the automatic check off in the settings. Updates are signed; MacKnife rejects anything that was changed on the way. Your settings and permissions stay. macOS may ask once per update for access to your saved API key.

Version 0.4.2 and older cannot update themselves: replace them by hand once with the current DMG. From 0.5 on, updates come inside the app.

## Requirements

- A Mac with Apple silicon and macOS 26 or later
- Apple's Command Line Tools with Swift 6.2 or later (Xcode is not needed): `xcode-select --install`
- For AI features, one of these (instant commands need none of them):
  - your own API key from one of the [supported providers](#ai-providers), billed to your account there, or
  - the built-in local AI: free, no key, see [Local AI](#local-ai).

## Installation

1. Download this repository (green **Code** button → **Download ZIP**) and unzip it, or clone it with Git.
2. Open Terminal in the project folder, then build and start the app:

   ```sh
   ./build.sh
   open ~/Applications/MacKnife.app
   ```

3. The settings window opens. Go through the permissions from top to bottom and restart MacKnife after allowing Screen Recording.
4. Under **AI**, choose your **Provider**, paste its API key and click **Save**. It is stored in your macOS Keychain. Or choose **Local AI** as the provider.

**If you received the app as a DMG:** it is not notarized by Apple, so macOS blocks the first launch. If you trust the source, open System Settings → Privacy & Security, scroll down and click **Open Anyway**.

### Permissions

| Permission | Why | Without it |
|---|---|---|
| Accessibility | Read windows, click, type and press the call button, Cleaning Mode, notifications in the notch, window previews | No control inside apps, no calls, no Discord and Root, no Cleaning Mode |
| Microphone | Voice commands | Typing works |
| Screen Recording | Screen selections, window previews, the lid animation, and screenshots when the AI cannot read a window | Everything else works |
| Automation | Control Notes, Messages, System Events and other apps | No notes, messages or Dark Mode |
| Contacts | Find the number for a call or message (asked the first time) | A number or email address works |
| Files and Folders | Convert files or move them to the Trash (asked when needed) | Everything else works |
| Sound of other apps | Volume mixer (asked when you turn it on) | Only the overall volume |
| Calendar | Your events in the notch (asked when you allow it there or in the settings) | No events in the notch |

Without a signing certificate of your own, macOS may ask for these again after every build. Use your own with `SIGN_ID="Certificate name" ./build.sh`.

## AI providers

Choose one under **Settings › AI**. All of them can operate your Mac, look at screenshots and search the web. Risky actions need your confirmation with every provider.

| Provider | Models | API key |
| --- | --- | --- |
| Claude (Anthropic) | claude-haiku-5-5, claude-sonnet-5-6 | [platform.claude.com](https://platform.claude.com/settings/keys) |
| ChatGPT (OpenAI) | gpt-6-luna, gpt-6.1-terra, gpt-6.2-sol | [platform.openai.com](https://platform.openai.com/api-keys) |
| Gemini (Google) | gemini-helium, gemini-4-neon, gemini-4-carbon | [aistudio.google.com](https://aistudio.google.com/apikey) |
| Grok (xAI) | grok-4.7, grok-4.3 | [console.x.ai](https://console.x.ai) |
| DeepSeek | deepseek-flash | [platform.deepseek.com](https://platform.deepseek.com/api_keys) |
| Perplexity | GPT-6 Luna and Sol, Claude Sonnet, Gemini Helium | [console.perplexity.ai](https://console.perplexity.ai/project/keys) |
| Muse (Meta) | muse-ember-1.1, muse-spark-1.3, muse-wonder-1.0 | [dev.meta.ai](https://dev.meta.ai) |

- **An API key is not a subscription.** ChatGPT Plus, Gemini, Claude Pro and similar plans normally do not include API access. The provider bills each request; web searches usually cost extra.
- Gemini has a limited free tier for gemini-helium, without web search. In the EEA, Switzerland and the UK, [Google’s terms](https://ai.google.dev/gemini-api/terms) require a paid key for apps like this.
- **Experimental:** all providers except Claude and Local AI are marked this way in the settings. They were built from the official documentation and checked with simulated answers, not yet with real keys.

## Calls and messages

- `Call Mom`, `FaceTime Mom`, `Message Mom: I'll be late`. If several contacts match, MacKnife does nothing and asks.
- For calls, MacKnife presses the call button that macOS shows. This needs the Accessibility permission.
- Messages go out through the Messages app. "Sent" means that Messages accepted the text, not that it was delivered.
- **Settings › Calls and messages** has one switch each to skip the question. MacKnife still asks when the request comes from the Claude app, or when the AI has read your screen or the web.

## Discord and Root

- `Message Max on Discord: On my way`, `Write on Root to Max: hi`, `Message #general on Discord: Hello`. This needs the Accessibility permission.
- MacKnife opens the app, searches for the name, checks that this chat is open and only then types. If it is not sure, it types nothing.
- **It never presses Return in this step.** Discord [does not allow programs to act for normal accounts](https://support.discord.com/hc/en-us/articles/115002192352-Automated-User-Accounts-Self-Bots), and accounts can be closed for it. Typing through the app is not mentioned there, so a small risk remains.
- Without a named service, **Settings › Calls and messages** decides. A second messenger can step in when the person is not found in the first.
- If two people are shown with the same name in Discord, use the user name: `Message @max_99 on Discord: Hi`.
- Tried by hand in both apps on one Mac in December 2026: the right chat opened and the text was typed, not sent. In Root this works for people you already have a direct chat with, and always as one line. An app update can break it; MacKnife then types nothing.

## Menu bar values

Turn them on under **Settings › Menu bar**. Bars are available for CPU, GPU, memory and disk; they change color at 65% and 85% unless you choose other limits. Left-click opens the overview, right-click the menu. Values that your Mac does not provide are shown as missing, never estimated.

The speed test uses Apple's `networkQuality` tool and Apple's servers. It only runs when you click it, takes about 12 seconds and can use several hundred megabytes, so avoid it on a mobile hotspot.

## Fake Sleep

Press ⌃⌥⌘F, use the menu or type `Fake Sleep`. Press any key and use Touch ID or your password to get back. Set a password in the settings in case Touch ID fails. It does not replace the real screen lock: restarting the Mac gets around it.

## Keep Awake

Turn it on in the menu, or choose a duration under **Options**. It ends by itself at 10% battery without a power supply and when the Mac gets too warm.

**Keep going with the lid closed** works without an administrator password. A closed Mac gets rid of its heat more slowly, so do not put it into a bag while this is on. When MacKnife quits or crashes, closing the lid works normally again.

## Cleaning Mode

Turns the keyboard off so that you can wipe it. Hold the button on the screen for a second, with trackpad or mouse, to finish. It also ends by itself after two minutes. Do not hold the Touch ID key down: after a few seconds the Mac turns off, and no app can prevent that.

## Dynamic Notch

Turn it on under **Settings › Dynamic Notch**. It has the same style as the search window, and it grows out of the real notch when you point at it.

- **Arrange it:** stacked or side by side. Drag the tiles in the preview, make them narrow or wide, drag the edge for the width. You also set the height.
- **Transparency:** from solid to see-through, with frosted or clear Liquid Glass. It applies to the search window, the answer window and the notch.
- **Other screens:** choose a notch, a floating island or nothing for screens without a notch.
- **Terminal:** type a short command and see its output. The notch stays open for a while after you type (adjustable). Programs that need a whole window or your password, such as vim or sudo, belong in the Terminal app, one button opens it in the same folder. Only your own keyboard can run commands there, no AI. Commands and output are not stored.
- **Calendar:** the month and your next events from the Calendar app on your Mac. Click a day to see its events. They are only shown, never stored or sent.
- **Live activities:** AI questions, AI at work and done, music and videos, also from the browser, timers, Keep Awake, conversions, downloads, speed test, next event, charging, sound output, drives, internet, microphone in use.
- **Notifications:** macOS offers no official way to redirect the notifications of other apps. MacKnife reads the banner through Accessibility, moves it off the screen and shows it in the notch. It can flash up for a moment and it stays in Notification Center. Banners MacKnife cannot read remain visible. A macOS update can break this.
- If you use another app for the notch, turn one of the two off.

## File converter

Drop files on the notch or the converter window, or choose them in the menu, and pick a format. Everything happens on your Mac, the original stays as it is.

- **Built in:** images including RAW, SVG, HEIC, AVIF, PSD and icons, PDF, Word, RTF, HTML, Excel, CSV, JSON, archives, 3D models, subtitles, common audio and MP4/MOV.
- **With FFmpeg** (28.6 MB, optional download): MP3, Ogg, Opus, WebP, MKV, AVI, WebM and other video and audio formats.
- **With Pandoc** (46.5 MB, optional download): Markdown, EPUB, LaTeX, PowerPoint and other documents.
- **Not possible:** protected files (DRM), Pages, Numbers and Keynote, MOBI, glTF, fonts.

## Window previews

Off until you turn them on under Settings › Window previews: at the Dock, for Cmd+Tab, or both.

- **Dock:** hold the pointer over an app to see its windows.
- **Cmd+Tab:** replaces the app switcher of macOS and shows every window. Keep Cmd held and move with Tab, the arrow keys or the mouse, then let go. Esc cancels.
- **Colored buttons** on each preview: quit the app, close, minimize, fill the screen, and bring the window to this screen if it is on another one. You choose which ones appear and in which order.
- Limits: windows on other desktops have no preview, pick the app and macOS takes you there. A minimized window shows its last picture or the app icon. While you type in a password field, the macOS switcher is used. macOS asks from time to time whether MacKnife may keep recording the screen.
- The pictures stay in memory and are never stored or sent.

## Trackpad edges

Off until you turn it on under Settings › Trackpad edges. Put one finger on an edge and slide along it to change the volume, the screen brightness or the keyboard brightness. The pointer stays still meanwhile.

- You choose what each of the four edges controls, how wide its area is and where it begins and ends. The picture in the settings shows your fingers live.
- Scrolling with two fingers, clicking and moving the pointer across an edge change nothing. Right after typing, the edges wait a moment.
- Screen brightness changes the display the pointer is on. An external monitor must allow it (DDC), and only one can be connected.
- macOS has no official way to read the trackpad. MacKnife uses an internal part of macOS, so a macOS update can break this feature. Finger positions are never stored or sent.

## Liquid Glass

MacKnife uses Liquid Glass everywhere: search and answer window, menu, notch, settings, converter, window previews and the trackpad meter, including cards and buttons. Under Settings › Style and glass you choose frosted or clear, transparency, corners and a tint color, and you can turn the glass off for single areas. The notch, the menu and the settings window can each get their own look.

- The closed notch and the strip next to the camera stay black, so they blend with the hardware. The Classic style stays matte on purpose.
- If “Reduce transparency” is on in macOS, settings and converter stay solid.

## Lid animation

Off until you turn it on under Settings › Lid animation. Like on a folding iPhone, the desktop tilts, blurs and fades while you close the MacBook, and comes back as you open it. It follows the real angle of the lid.

- Two styles, Glass and Crease. Start angle, depth, blur, darkness, smoothness and background color are adjustable, and you can try everything in the settings without moving the lid.
- If the lid rests half open, the picture returns to normal after two seconds. The lock screen and external monitors stay as they are, so after opening the animation plays once you have unlocked.
- Needs Screen Recording and a MacBook with a lid angle sensor. The picture is only redrawn, never stored or sent.

## Copy history

Off until you turn it on. It stays on your Mac, readable only for your user account and not part of backups. MacKnife skips what apps mark as confidential and everything copied in known password managers. A password you copy from a web page or a note carries no such mark and would be saved.

## Volume mixer

Sets the volume of each app that is playing sound. macOS asks once whether MacKnife may route the sound of other apps. Nothing is recorded or stored.

## AI limits and approvals

- **Limits:** for Claude Code, MacKnife shows what `/usage` reports. Codex is experimental. API providers show limits only if they send them with an answer; the others stay empty, MacKnife does not estimate.
- **Questions and approvals:** under **Settings › AI**, click **Connect**. This adds a hook to the settings of the AI program and keeps a backup of the old file next to it. You can still answer in the program itself.
- **MacKnife never approves anything on its own.** Only a real click counts; a click made by another program needs Touch ID.

## Local AI

No API key and no other software needed: in the settings, set **Provider** to **Local AI** and click **Download**. MacKnife downloads Qwen 3.5 9B (6.6 GB) once, checks its SHA-256 checksum and runs it with [llama.cpp](https://github.com/ggml-org/llama.cpp).

- **Memory:** about 7 GB while it runs. MacKnife stops it after 10 minutes without a request. 16 GB of RAM or more is recommended.
- **Storage:** `~/Library/Application Support/Sidelight/KI`. The settings show the size and status, and **Delete** removes everything again.
- **Limits:** no web search, and more mistakes than the online models in multi-step tasks. The first request takes longer because the model has to load.

Models from [LM Studio](https://lmstudio.ai) or [Ollama](https://ollama.com) (untested) also work: click **Search** and pick one.

## Shortcuts

| Action | Default |
|---|---|
| Command bar | ⌥Space (short press) |
| Speak | ⌥Space (hold) |
| Ask about a screen area | ⌥S (fixed) |
| Start or unlock Fake Sleep | ⌃⌥⌘F (fixed) |
| Confirm an action | ⌘↩ |
| Stop everything | Esc |

## Privacy and safety

- With **Local AI** selected, requests to MacKnife stay on your Mac. There is no fallback to the cloud, not even after errors.
- Otherwise AI requests go to the provider you chose, and only there. MacKnife contacts it only when a request needs the AI, not when you open the command bar or speak. Depending on the task they can include text from your windows, screenshots or the area you selected.
- DeepSeek stores data on servers in China. Perplexity passes requests on to the maker of the chosen model. Outside the EEA, Switzerland and the UK, Google may use content sent with a free Gemini key to improve its products.
- Each provider’s key is stored separately in the Keychain and only sent to that provider.
- MacKnife asks before risky actions it recognizes, such as deleting, sending, buying, installing or changing system settings. It judges by labels and context, so a misleading button can slip through. Keep an eye on it.
- Password fields are never read or filled, and there is no tool for running shell commands. AppleScript written by the AI always needs your confirmation.
- If you use the Claude plugin, the window texts and screenshots Claude asks for go to Claude, even if Local AI is selected.
- Apple: the speech model for voice commands, and the speed test when you start it. huggingface.co, GitHub and ffmpeg.martin-riedl.de: only when you download the local AI or a tool for the converter.
- The update check contacts GitHub. It sends no commands, texts or keys.
- The log holds only the kind of action, app, result and duration, no commands, texts, names, numbers or web addresses. It is kept only on your Mac, in `~/Library/Application Support/Sidelight/protokoll.jsonl`. Entries are deleted after 30 days; **Settings › Privacy** shows or deletes it. Entries from versions before 1.2 are removed on the first start.

## Claude app and plugin (optional)

For Claude Code, run this in the project folder:

```sh
claude plugin marketplace add .
claude plugin install macknife@macknife-lokal
```

The plugin was called `sidelight` before 1.0. The old one keeps working after the update; remove it when you install the new one, otherwise Claude sees every tool twice.

For the Claude app, add the entry from `claude-plugin/.mcp.json` under `mcpServers` in `~/Library/Application Support/Claude/claude_desktop_config.json` and restart Claude.

Claude then uses MacKnife's single tools (open an app, click, send a message, …) and needs no API key. The older `run_on_mac` tool hands a whole task to the AI you chose in MacKnife. The first call of a session needs Touch ID and unlocks it for 10 minutes; risky actions, calls and messages need Touch ID every time.

## Development

```sh
swift test   # run the tests
TESTLAUF=1 ./build.sh   # separate test app, does not touch the installed one
./dmg.sh     # build dist/MacKnife.dmg
./release.sh 0.2 "What is new"   # test, build, scan for private data, publish the update
```

The safety rules are in [`Sources/SidelightCore/Safety.swift`](Sources/SidelightCore/Safety.swift).

Before a release, go through [`docs/release-checklist.md`](docs/release-checklist.md). The public download page is in [`public/`](public).

## License

© 2026 VloxFive. MacKnife is licensed under the [GNU General Public License, version 3](LICENSE).

| Component | License | How it gets to you |
|---|---|---|
| [Sparkle 2.11.1](https://github.com/sparkle-project/Sparkle/blob/2.11.1/LICENSE) | MIT-style, with further components listed in its license | Part of the app |
| [llama.cpp](https://github.com/ggml-org/llama.cpp/blob/b13745/LICENSE) | MIT | Downloaded with the local AI |
| [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) | BSD 3-Clause | Part of the app |
| [FFmpeg 9.1](https://ffmpeg.org/legal.html), [build by Martin Riedl](https://ffmpeg.martin-riedl.de/) | GPL 3 | Downloaded for the converter, if you want it |
| [Pandoc 3.15](https://github.com/jgm/pandoc/blob/main/COPYRIGHT) | GPL 2 or later | Downloaded for the converter, if you want it |
| [Qwen 3.5 9B](https://huggingface.co/Qwen/Qwen3.5-9B), [converted by Unsloth](https://huggingface.co/unsloth/Qwen3.5-9B-GGUF) | Apache 2.0 | Downloaded with the local AI |
