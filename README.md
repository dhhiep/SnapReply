# SnapReply

A macOS menu bar app that helps you read and answer messages in a language you are less comfortable with.

Capture any region of the screen, get the **gist** of the message, type what you want to say in your own words, and receive short, natural, polite reply options. The first option is copied to the clipboard automatically.

> Built for a Vietnamese speaker working in English, but not tied to it: you choose the language the AI **explains** in and, separately, the language **replies** are written in (19 languages). Defaults: explain in Vietnamese, reply in English. The app's own interface (menu, settings) is available in Vietnamese and English.

## Features

**Any language pair**
- Pick the *explain* language (gist, translation, chat, summaries, notes, and the small line under each reply that says what it means) and the *reply* language in Settings, or with the `VI → EN` menu inside Quick Reply and thread chat. Example: explain in Japanese, reply in English.
- Type your own idea in any language. Vision OCR reads Japanese, Korean, Chinese, European languages, Thai and Arabic as well as English and Vietnamese.

**Quick Reply** (`⌥⇧R`)
- Drag over a message → the gist appears right away (streamed), with short notes on idioms and tone. Switch between the gist and a full translation with the toggle in the panel header (each result is kept, so switching back is instant; your choice becomes the default).
- **Discuss** tab: chat about the capture, add background or corrections, then re-read it with that context.
- **Reply** tab: type your idea → reply options with a translation back into your language, option 1 auto-copied (`⌘1`–`⌘3` to copy another).
- Rewrite any option (shorter, more polite, more casual, simpler, or your own instruction), or `/polish <text>` to fix your own writing.
- **Convert to thread** keeps the whole session in a thread.

**Scroll capture** (`⌥⇧S`)
- Select a scrolling area, scroll it (up or down), and the frames are stitched into one tall image with a live preview.

**Normal mode / Threads** (`⌥⇧T`)
- Pick a thread (the most recent one is pre-selected, so `⌥⇧T` → `Enter` → drag is the fast path), capture into it, and keep a history.
- Plain chat with the AI about the thread, plus slash commands: `/draft <idea>`, `/polish <text>`, `/scout <question about code>`.
- Summaries (key points, to-dos, questions waiting for your reply), Markdown export, full-text search, pinned messages that always stay in the AI context, "sent" marking, AI-generated thread titles.
- **/scout**: attach code folders to a thread and ask questions; the AI reads the code **read-only** and answers with `path:line` evidence.

**Audio sessions** (menu bar → *Audio sessions…*)
- Create a session (e.g. "1:1 with my lead"), press **Start**, then play a video or join a call: SnapReply captures what the Mac plays (not your microphone, not its own sound), transcribes it live and translates each line into your *explain* language, side by side with the original and with timestamps.
- Speech recognition: OpenAI Realtime (live words while people speak, auto-detects the language), OpenAI in chunks, or Apple on-device (macOS 26, fixed spoken language, audio stays on the Mac). Choose in Settings.
- **Summarize** the conversation (summary, key points, action items, open questions), **Resume** a session later, and **export** to Markdown as original only, translation only, or both, all with timestamps.

**AI providers** (pick per conversation, remembered)
- OpenAI API (fast; used for the streamed gist)
- Claude Code CLI (uses your existing subscription)
- Codex CLI (uses your existing ChatGPT plan; the model list comes from your own Codex account)

**Reply style** (Settings): 1–3 options, short or medium length, gentle / casual / formal tone, and a free-text note about your own writing style.

**Everyday polish**: first-run guide (API key, Screen Recording permission, optional CLIs, shortcuts), usage counters for the current month (OpenAI tokens, Claude Code tokens and list-price cost, Codex calls), automatic retry on transient errors (429 / 5xx / dropped connections), configurable shortcuts.

## Requirements

- macOS 15 or later (developed and tested on Apple Silicon)
- Xcode / Swift 6 toolchain to build from source
- An OpenAI API key for Quick Reply and the streamed gist (optional if you only use Claude Code or Codex for chat, drafts and scout)
- Optional: [Claude Code](https://claude.com/claude-code) and/or [Codex](https://github.com/openai/codex) CLIs, logged in once from a terminal

## Build and run

```bash
./scripts/build-app.sh      # builds build/SnapReply.app
open build/SnapReply.app
```

The script signs the app with the first valid **Apple Development** identity on your Mac (override with `SIGN_IDENTITY="<name or hash>"`). A stable signature lets macOS keep the Screen Recording permission across rebuilds; without any identity it falls back to ad-hoc signing and the permission resets on every build.

First launch: the welcome guide walks you through it (you can reopen it from the menu bar icon):
1. Paste your OpenAI API key (saved automatically; use **Test connection**).
2. Grant **Screen Recording** when macOS asks, then reopen the app.
3. Press `⌥⇧R` and drag over some text.

## Privacy and security

- Audio sessions send short speech chunks to OpenAI for transcription (unless the Apple on-device engine is selected) and the text to OpenAI for translation. Audio is never stored on disk; only the text is kept.
- Captures are sent to the provider you choose. Turn off **Send the screenshot to the AI to read** in Settings to send only text recognised on-device by Apple Vision.
- The OpenAI API key is stored in the app's own preferences on your Mac, **unencrypted** (a deliberate choice to avoid Keychain prompts after rebuilds). Don't share that preferences file.
- Threads live in `~/Library/Application Support/SnapReply/` (SwiftData store + screenshots). Screenshots are deleted after a configurable number of days; text is kept.
- `/scout` is read-only. With Claude Code only `Read`/`Grep`/`Glob` are available and secret files (`.env*`, `*.pem`, `*.key`, `*credentials*`, `~/.ssh`, `~/.aws`, …) are blocked by deny rules. Codex only has its read-only sandbox plus an instruction, so avoid attaching folders that contain secrets when using Codex.

## Development

```bash
swift build          # debug build
swift test           # 65 unit tests (mock network, in-memory store; no real data touched)
```

Layout:

```
Sources/SnapReply/
  App/            menu bar app, global hotkeys, flows
  Features/       QuickReply, ScrollCapture, Threads, Onboarding, Settings, Shared UI
  LLM/            OpenAI client, prompts, provider router, Claude Code / Codex runners
  Persistence/    SwiftData models and the thread store
  Services/       capture + OCR, clipboard, hotkeys, settings, languages, reply style, usage, context builder, exporters
Tests/SnapReplyTests/
docs/tdd.md       technical design document
spikes/           throwaway experiments
```

See [docs/tdd.md](docs/tdd.md) for the design, decisions and measurements.
