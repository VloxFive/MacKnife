<img src="docs/icon.png" width="128" alt="Sidelight icon">

# Sidelight

Control your Mac by text or voice, right from the menu bar. Simple commands run instantly on your Mac, everything else is handled by Claude.

> **Language:** English by default. For German, open the settings and choose **Deutsch** under **Language / Sprache**. Typed commands work in both languages at any time, and speech recognition can be set separately.

[Ausführliche deutsche Anleitung](docs/README.de.md)

## Features

- **Launcher and command bar:** press ⌥Space, type the first letters of an app or a whole request. Apps you open often move to the top (learned only on your Mac).
- **Voice:** hold ⌥Space and speak. Speech is recognized on your Mac. An optional wake word (default "Jarvis") works hands-free.
- **Instant commands without AI:** open apps and websites, volume, dark mode, notes, timers, move a file to the Trash.
- **AI for everything else:** Claude can click, type, scroll and use menus in your apps to finish multi-step tasks.
- **Follow-up questions:** if Sidelight asks something back, type your answer right below the question or speak it. It remembers the conversation for up to 10 minutes, or until you close the answer.
- **Questions and web search:** answers appear in a small overlay, with sources when it searched the web.
- **Ask about your screen:** press ⌥S, select an area, ask a question about it.
- **FaceTime calls and translation:** "Call Mom", "Good morning in German".
- **Works with Claude and Claude Code:** an included plugin lets Claude send tasks to your Mac, protected by Touch ID.

## Examples

| Say or type | What happens |
|---|---|
| `Open Safari and go to YouTube` | Opens YouTube in Safari |
| `Set a timer for 5 minutes` | Starts a timer |
| `Create a note with milk and bread` | Creates a note in Apple Notes |
| `This is too loud` | Lowers the volume (AI) |
| `Play the newest MrBeast video` | Finds and plays it (AI) |

## Updates

Sidelight looks for a new version once a day and asks before installing it. You can also choose **Check for Updates …** in the menu, or turn the automatic check off in the settings. Updates are signed; Sidelight rejects anything that was changed on the way. Your settings and permissions stay. macOS may ask once per update for access to your saved API key.

Versions before 0.5 cannot update themselves: install the current DMG by hand once.

## Requirements

- A Mac with Apple silicon and macOS 26 or later
- Apple's Command Line Tools with Swift 6.2 or later (Xcode is not needed): `xcode-select --install`
- For AI features, one of these (instant commands need neither):
  - your own [Anthropic API key](https://console.anthropic.com), billed to your Anthropic account, or
  - the built-in local AI: free, no key, see [Local AI](#local-ai).

## Installation

1. Download this repository (green **Code** button → **Download ZIP**) and unzip it, or clone it with Git.
2. Open Terminal in the project folder, then build and start the app:

   ```sh
   ./build.sh
   open ~/Applications/Sidelight.app
   ```

3. The settings window opens. Go through the permissions from top to bottom and restart Sidelight after allowing Screen Recording.
4. Paste your Anthropic API key and click **Save**. It is stored in your macOS Keychain. Or choose **Local AI** as the model.

**If you received the app as a DMG:** it is not notarized by Apple, so macOS blocks the first launch. If you trust the source, open System Settings → Privacy & Security, scroll down and click **Open Anyway**.

### Permissions

| Permission | Why |
|---|---|
| Accessibility | Read windows, click and type |
| Microphone | Voice commands |
| Screen Recording | Screen selections, and screenshots when the AI cannot read a window |
| Automation | Control Notes, System Events and other apps |
| Contacts | Find the number for a call (asked on the first call) |
| Files and Folders | Move a file to the Trash (asked when needed) |

Without a signing certificate of your own, macOS may ask for these again after every build. Use your own with `SIGN_ID="Certificate name" ./build.sh`.

## Local AI

No API key and no other software needed: in the settings, set **Model** to **Local AI** and click **Download**. Sidelight downloads Qwen 3.5 9B (6.6 GB) once, checks its SHA-256 checksum and runs it with [llama.cpp](https://github.com/ggml-org/llama.cpp).

- **Memory:** about 7 GB while it runs. Sidelight stops it after 10 minutes without a request. 16 GB of RAM or more is recommended.
- **Storage:** `~/Library/Application Support/Sidelight/KI`. The settings show the size and status, and **Delete** removes everything again.
- **Limits:** no web search, and more mistakes than Claude in multi-step tasks. The first request takes longer because the model has to load.

Models from [LM Studio](https://lmstudio.ai) or [Ollama](https://ollama.com) (untested) also work: click **Search** and pick one.

## Shortcuts

| Action | Default |
|---|---|
| Command bar | ⌥Space (short press) |
| Speak | ⌥Space (hold) |
| Ask about a screen area | ⌥S (fixed) |
| Confirm an action | ⌘↩ |
| Stop everything | Esc |

## Privacy and safety

- With **Local AI** selected, Sidelight only talks to a program on your Mac. There is no fallback to the cloud, not even after errors.
- Otherwise AI requests go to the Anthropic API. Depending on the task they can include text from your windows, screenshots or the area you selected.
- Sidelight asks before risky actions it recognizes, such as deleting, sending, buying, installing or changing system settings. It judges by labels and context, so a misleading button can slip through. Keep an eye on it.
- Password fields are never read or filled, and there is no tool for running shell commands. AppleScript written by the AI always needs your confirmation.
- The update check contacts GitHub. It sends no commands, texts or keys.
- A log of your commands and results is kept only on your Mac, in `~/Library/Application Support/Sidelight/protokoll.jsonl`.

## Claude plugin (optional)

Run this in the project folder:

```sh
claude plugin marketplace add .
claude plugin install sidelight@sidelight-lokal
```

Claude can then send tasks with the `run_on_mac` tool. The first task of a session needs Touch ID and unlocks it for 10 minutes; risky actions need Touch ID every time.

## Development

```sh
swift test   # run the tests
./dmg.sh     # build dist/Sidelight.dmg
./release.sh 0.2 "What is new"   # test, build, scan for private data, publish the update
```

The safety rules are in [`Sources/SidelightCore/Safety.swift`](Sources/SidelightCore/Safety.swift).
