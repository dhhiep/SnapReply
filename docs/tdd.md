# TDD — SnapReply (macOS AI Reply Assistant)

> Working name: **SnapReply**. Updated: 2026-12-05. Status: **v3.3 — M0–M4 + polish + multi-language implemented (not manually tested yet)**

### Changelog
- **v3.3** — **Multi-language content**: separate choice of *explain/translate language* (Gist, translation, chat, summary, notes, the explanation line under each reply) and *reply language* (the language replies are written in); 19 languages; OCR reads Japanese/Korean/Chinese/European/Thai/Arabic too. No longer fixed to Vietnamese → English
- **v3.2** — Polish: first-run guide screen · Reply style settings (number of options, length, tone, notes) · usage statistics by month · automatic retry on transient errors · `git init`
- **v3.1** — M4 `/scout`: ask the AI about code in a folder attached to a thread (read-only), results become cards in the thread and are included in the context when drafting replies
- **v3.0** — M3 complete: **Thread summary**, **Polish my English** (`/polish`), **Rewrite** a reply (shorter / more polite / more casual / simpler / your own instruction), **Export Markdown**, **search** in the Threads window, **pin** messages into context
- **v2.6** — Quick Reply gets a **Convert to thread** button (menu: new thread, or add to one of the 8 most recent threads): keeps the image + Gist + the whole discussion + the drafted replies, in the correct order, then opens the Threads window
- **v2.5** — Fixed Quick Reply UI breakage: the tab row + the two provider/model fields were wider than the panel (long model names like `gpt-6-astra`), pushing the content off-center/clipping text. Provider+model are now merged into **a single compact menu** (middle-truncated if too long, max 210pt) and the panel is always exactly 480pt
- **v2.4** — Quick Reply has **2 tabs at the bottom: Discuss / Reply** (⌘D / ⌘R). Discuss = a temporary chat about the capture you just took (clarify further, add context, correct what the AI misunderstood), with a "Re-read with this context" button; the discussion context is used when drafting replies. Choose provider/model (Claude Code / Codex / OpenAI) right in the panel
- **v2.3** — The Codex model list is read from Codex's own cache (`~/.codex/models_cache.json`, only models visible to the logged-in ChatGPT account) instead of the guessed list `gpt-5`/`gpt-5-codex` (not usable with a ChatGPT account) · CLI errors are shown concisely (the ERROR line) instead of dumping the whole stderr
- **v2.2** — Every capture hotkey (Normal mode, Quick Reply, Scroll capture) and the Capture/Scroll capture buttons in the Threads window **automatically hide the Threads window and capture immediately** (no second press needed); if capture is cancelled from the in-window button, the window reappears
- **v2.1** — Fixed crash when changing hotkey/language (cause: reusing one NSMenu for 2 menu items → `NSInternalInconsistencyException`) · pressing the Normal mode hotkey again = hide the Threads window · the thread chat box became a **regular chat**, and `/draft <idea>` now drafts a reply · choose **provider + model** (Claude Code / Codex / OpenAI API) right in the chat box
- **v2.0** — M2 Threads implemented: Thread Picker (`⌥⇧T`, most recent thread preselected), SwiftData, Threads window, thread context when drafting, mark as sent, AI auto-naming, images kept for 30 days
- **v1.8** — API key stored in the **app's Settings (UserDefaults)**, no longer in Keychain (as requested): no more Keychain permission dialog, rebuilding does not lose the key. Trade-off: the key sits in plain text in the app's preferences file (replaces the "Keychain" mentions in §6.1, §8, §15)
- **v1.7** — Scroll capture has a **live preview** (thumbnail of the stitched image next to the selection, updated as you scroll) + a `W × H pt` size label while dragging the selection
- **v1.6** — Scroll capture (stitching a long image while scrolling) · 2nd hotkey (`⌥⇧S`, customizable) · Switch UI language Vietnamese/English · Model chosen via dropdown (loaded from OpenAI) · Fixed pasting the API key (added Edit menu + eye button to show/hide + Paste button) · Fixed replies being cut off
- **v1.5** — M1 test feedback: panel can be dragged around · display mode **Gist** (default, 1–3 sentences: what the sender wants) or **Full translation** · supports Vietnamese/mixed-language content (removed the "no English detected" warning) · OCR reads Vietnamese too · more natural translation prompt
- **v1.4** — M1 code written (Quick Reply app running on the OpenAI API). See §17. Code: `Sources/SnapReply/`, the M0 spike moved to `spikes/m0-spike/`
- **v1.3** — Added §16: M0 results (measured Claude Code CLI and OpenAI API). Neither meets the target when translation + draft are combined in 1 call → split tasks + streaming
- **v1.2** — Per-task provider priority order is editable in Settings (drag-and-drop, enable/disable, auto-fallback, ask before using a paid provider)
- **v1.1** — Codex CLI returns as an **optional item at M4**: a fallback for scout (instead of writing our own tool loop) and for thread/chat; you install it before M4 starts
- **v1.0** — All §14 questions settled per the proposals · macOS 26+ · Vietnamese UI · Added "Polish my English" to M3 · Apple offline translation moved to M5
- **v0.5** — Recorded the environment check results (§6.1) · Added Onboarding & Settings (§15) · §14 collects all questions that need answers, with default proposals · Clarified that M0 is the first coding step, started only after the TDD is finalized
- **v0.4** — Added OpenAI API key: Quick Reply + summarize/title run through the OpenAI API (fast), Claude Code CLI for thread/chat/scout
- **v0.3** — Thread Picker: most recent thread preselected → `⌥⇧T` then `Enter` continues immediately · Default provider follows existing accounts: Claude Enterprise (Claude Code CLI) + ChatGPT Plus (Codex CLI) · New thread: AI auto-names it, user can rename
- **v0.2** — Fully customizable hotkeys · Normal mode: hotkey → pick thread → capture · Reply style: short, simple, natural, gently polite · Direct chat in a thread (guide, paste context, scout codebase) · Provider: API key **or** use an existing subscription through a local CLI · Setting to choose how images are read (Apple Vision OCR / send the image to the LLM) · Quick Reply keeps the 10 most recent · EN ↔ VI only
- **v0.1** — First version

---

## 1. Background & Pain Points

**Current manual workflow:**
1. Capture a screen region (⌘⇧4) containing an English message
2. Open ChatGPT/Claude → paste the image → ask for a translation
3. Type the intended reply → ask for an English draft
4. Copy → go back to the chat app → paste

→ Many steps, switching apps 2–3 times, ~30–60s each time; context is scattered across many chats.

**Goal:** cut it down to **1 hotkey + type the idea + Enter** (~5–10s), with the result already in the clipboard.

## 2. Goals / Non-goals

### Goals
| # | Goal | Measure |
|---|------|----------|
| G1 | Quick Reply: hotkey → capture → type the idea → English version in clipboard | ≤ 10s, ≤ 3 actions |
| G2 | Understand the content: translate to VI + short explanation (idioms, tone) | Every capture |
| G3 | Normal mode: threads per conversation, with history as context | Drafts consistent with earlier context |
| G4 | Chat within a thread to guide the AI (paste context, adjust intent, scout codebase) | Drafts after guidance reflect the guidance correctly |
| G5 | Summarize thread (VI): summary, key points, action items | 1 click |
| G6 | Self-verify the EN version through VI back-translation | Every reply option |
| G7 | All hotkeys customizable | Settings → Shortcuts |
| G8 | Choose provider: API key or an existing subscription | Settings → Provider |

### Non-goals (v1)
- Does not auto-paste/send into other apps (clipboard copy only).
- Does not read Slack/Teams/Gmail directly via API.
- Does not support languages other than **EN ↔ VI**.
- No multi-device sync, no App Store.

## 3. User Flows

### 3.1 Quick Reply (stateless)
```
Quick Reply hotkey (default ⌥⇧R)
  → selection overlay
  → Floating Panel opens next to the cursor
     ├─ VI translation + idiom notes          (streams right after capture)
     ├─ Input box: "What you want to reply..."  (Vietnamese)
     └─ Enter → 2 EN options (short, polite) + VI back-translation
          → option 1 auto-copied to clipboard + toast "Copied"
          → ⌘1/⌘2 copy another option · ⌘R "rewrite" · Esc close
```
- **Recent:** keeps the 10 most recent Quick Replies (FIFO, oldest auto-deleted). View in menu bar → Recent.
- **"Save to thread…"** button moves this capture into a thread.

### 3.2 Normal mode (thread + history + chat)

**Step 1 — Normal mode hotkey (default ⌥⇧T) → Thread Picker:**
```
┌───────────────────────────────────────┐
│ 🔍 Search threads...                   │
│ ─────────────────────────────────────  │
│ ▶ Client X – API migration   2 min     │  ← most recent, PRESELECTED
│   Team daily standup         yesterday │
│   Recruiter – Acme           3 days    │
│ ─────────────────────────────────────  │
│ + New thread                    ⌘N     │
└───────────────────────────────────────┘
  Enter = continue the selected thread & capture · ↑↓ change thread
  ⌘Enter = open thread without capture · ⌘N = new thread · Esc cancel
```
- The list is sorted by `updatedAt` descending (the thread just used / just given a new message is always at the top).
- When the Picker opens, **default focus is on the most recent thread** → fastest flow: `⌥⇧T` → `Enter` → drag to select a region.
- Typing in the search box → filters by name + content; the first result is preselected, and Enter uses it directly.
- Archived threads do not appear in the Picker.

**Step 2 — Capture** a screen region → the image is added to the chosen thread → the Thread window opens.

**New thread (`⌘N` or "+ New thread"):**
- Does not ask for a name → captures right away → the `titleThread` task creates a short name (≤ 6 words, e.g. "Client X – API migration") from the first capture, running in parallel with the translation.
- While waiting: temporary name "New thread · 14:32".
- **Rename:** double-click the thread name (sidebar or header), or right-click → Rename. If a thread was renamed manually, the AI **does not rename it again** (`titleIsUserSet = true`).

**Step 3 — Thread window:**
```
┌──────────────┬──────────────────────────────────────────────┐
│ Threads      │  Client X – API migration      📁 ~/code/api │
│ + New        │  ──────────────────────────────────────────  │
│ ● Client X   │  📷 capture #1  → VI translation              │
│ ○ Team daily │  ✍️ my idea      → EN draft  ✅ sent           │
│ ○ Recruiter  │  💬 me: "Context: deadline moved to Friday"  │  ← chat guide
│              │  🤖 AI: "Understood, later drafts will..."   │
│              │  🔎 scout: "endpoint /v2/orders is in ..."    │
│              │  📷 capture #2  → VI translation              │
│              │  ──────────────────────────────────────────  │
│              │  [Reply|Chat]  [Input box...]  [📎] [Summarize] │
└──────────────┴──────────────────────────────────────────────┘
```

**The input box has 2 modes** (toggle with `Tab` or a prefix):
| Mode | Use when | Result |
|---|---|---|
| **Reply** (default) | Type the idea you want to reply with, for the latest capture | 2 EN options + back-translation → copy |
| **Chat** | Guide the AI: paste more context, correct misunderstandings, set rules ("always call him Mr. Tan"), ask for explanations | The AI answers in VI; the guidance is included in the context of later drafts |
| **Scout** (`/scout ...` within Chat) | You need information from the codebase to answer correctly ("which endpoint handles refunds?") | The agent reads the attached folder (read-only) → answers in VI + saves it as a "context note" of the thread |

- **Pin context:** important chat/scout messages can be pinned 📌 → always kept in context, not trimmed when the thread gets long.
- **Attach folder (📁):** each thread can attach 1+ codebase folders for scouting.
- **Summarize:** VI summary + key points + action items + "questions awaiting my reply".
- Search across the entire history.

> **Manual thread assignment** = you choose the thread yourself in the Thread Picker (as above). The alternative is for the app to guess the thread from the source app/sender — **not done in v1**; the Picker only sorts by most recently used. A "thread suggestion" could be added at M4.

### 3.3 Polish my English (M3)
- In the Quick Reply panel or the thread input box: if you type **English** instead of Vietnamese → the app understands it as "fix this sentence for me".
- Output: the corrected version (short, natural, polite per §6.3) + VI back-translation + 1–2 lines explaining the main mistakes in Vietnamese.
- You can force the mode with the `/polish` prefix.

## 4. Architecture Overview

### 4.1 Tech stack
| Component | Choice | Rationale |
|---|---|---|
| Language/UI | **Swift 6 + SwiftUI + AppKit** (macOS 26+) | Native: hotkey, NSPanel, ScreenCaptureKit, Vision; lightweight app |
| App type | **Menu bar app** (`LSUIElement`) + window when needed | Runs in the background, does not occupy the Dock |
| Global hotkey | `KeyboardShortcuts` (sindresorhus) | Built-in recorder UI so users can change keys themselves, persists to UserDefaults, detects conflicts |
| Screen capture | **MVP:** `screencapture -i -x <file>` · **v2:** ScreenCaptureKit + custom overlay | MVP is fast; v2 gives a more seamless UX |
| Image reading | **Setting:** Apple Vision OCR **or** send the image to the LLM (see §6.5) | User chooses |
| LLM | `LLMProvider` protocol, multiple backends (see §6.1) | API key or subscription |
| Storage | **SwiftData** + images stored as files | Native |
| Secrets | **Keychain** | API keys are not stored in plain text |
| Process | `Process` (Foundation) to invoke CLI agents | For subscription mode & Scout |

### 4.2 Hotkeys (all customizable)
| Action | Default | Notes |
|---|---|---|
| Quick Reply | `⌥⇧R` | Capture → Quick Reply panel |
| Normal mode (Thread Picker → capture) | `⌥⇧T` | |
| Capture into the currently open thread (skip Picker) | `⌥⇧A` | Optional, leave empty if unused |
| Open main window | `⌥⇧S` | |
| Copy option 1 / 2 (in panel) | `⌘1` / `⌘2` | Local shortcut |

Settings → Shortcuts: a recorder for each action, a "Reset to default" button, and a warning on conflicts with system/other app shortcuts.

### 4.3 Component diagram
```mermaid
flowchart LR
    subgraph UI
      MB[MenuBar + Recent]
      QP[Quick Reply Panel]
      TP[Thread Picker]
      MW[Thread Window<br/>Reply / Chat / Scout]
      ST[Settings]
    end
    subgraph Core
      HK[HotkeyService]
      CAP[CaptureService]
      IMG[ImageReader<br/>Vision OCR / passthrough]
      ORC[ReplyOrchestrator]
      CTX[ContextBuilder]
      SC[ScoutService]
      PR[PromptLibrary]
      CB[ClipboardService]
    end
    subgraph Providers
      API[API providers<br/>Anthropic / OpenAI]
      CLI[CLI providers<br/>Claude Code / Codex optional]
    end
    subgraph Infra
      DB[(SwiftData)]
      FS[(Image files)]
      KC[(Keychain)]
    end
    HK --> TP --> CAP
    HK --> CAP
    CAP --> IMG --> ORC
    QP <--> ORC
    MW <--> ORC
    MW --> SC --> CLI
    ORC --> CTX --> DB
    ORC --> PR
    ORC --> API
    ORC --> CLI
    API --> KC
    ORC --> CB
    CAP --> FS
```

### 4.4 Sequence — Normal mode
```mermaid
sequenceDiagram
    actor U as User
    participant H as HotkeyService
    participant T as ThreadPicker
    participant C as CaptureService
    participant R as Orchestrator
    participant X as ContextBuilder
    participant L as LLMProvider
    U->>H: ⌥⇧T
    H->>T: show (threads sorted by updatedAt)
    U->>T: select thread + Enter
    T->>C: startRegionCapture()
    C-->>R: image
    R->>L: translate(image|ocrText)
    L-->>U: transcript + VI translation (stream)
    U->>R: [Chat] "Context: deadline pushed to Friday"
    R->>L: chat(context + guide)
    L-->>U: AI confirms (VI)
    U->>R: [Reply] reply idea (VI)
    R->>X: build(thread)
    X-->>R: pinned + summary + K recent + new capture
    R->>L: draftReply (JSON)
    L-->>U: 2 EN options + back-translation → clipboard
```

## 5. Data Model

```mermaid
erDiagram
    THREAD ||--o{ MESSAGE : has
    THREAD ||--o| SUMMARY : has
    THREAD ||--o{ WORKSPACE : "scout folders"
    MESSAGE ||--o| ATTACHMENT : has
    RECENT_QUICK_REPLY ||--o| ATTACHMENT : has
    THREAD {
      UUID id
      string title
      bool titleIsUserSet
      date createdAt
      date updatedAt
      bool archived
    }
    MESSAGE {
      UUID id
      enum kind "capture | replyIdea | draft | userChat | assistantChat | scoutResult"
      string ocrText
      string transcript "who said what"
      string translationVi
      string content
      json replyOptions
      int chosenOption
      bool sent
      bool pinned
      date createdAt
    }
    WORKSPACE {
      string path
      bytes securityBookmark
    }
    SUMMARY {
      string summaryVi
      json keyPoints
      json actionItems
      UUID coveredUntilMessageId
    }
    RECENT_QUICK_REPLY {
      UUID id
      string translationVi
      string idea
      json replyOptions
      date createdAt
    }
```

- Images: `~/Library/Application Support/SnapReply/images/<id>.png`; the DB only keeps the path.
- `RECENT_QUICK_REPLY`: limited to **10**; inserting a new entry deletes the oldest one (along with its image).
- `transcript`: on the first read of an image, the LLM normalizes it into `[Name]: message`. Subsequent times within the thread only send text, **old images are not re-sent**.

## 6. LLM Design

### 6.1 Provider options (Settings → Provider)
| Type | Backend | How it works | Pros | Cons |
|---|---|---|---|---|
| **API key** | Anthropic API (Claude) | `URLSession` + SSE streaming | Fastest, smooth streaming, stable structured output | Pay per usage |
| **API key** | OpenAI API | same as above | Usable if you already have a key | same as above |
| **Subscription** | **Claude Code CLI** (Claude Pro/Max) | App spawns `claude -p` (headless), JSON output, image paths in the prompt | Uses the plan you already pay for; good at scouting a codebase | Slower (CLI startup ~2–5s); CLI must be installed and logged in |
| **Subscription** (optional, M4) | **Codex CLI** (ChatGPT Plus) | App spawns `codex exec` with attached images | Uses the ChatGPT Plus quota you already pay for; built-in agent that reads code | Slower than API; Plus quota is low |

**Selection rules:**
- Can be configured **per task**: for example Quick Reply uses the API (fast), Thread/Summary/Scout use the subscription CLI.
- The app auto-detects the installed CLI (looks for the `claude` binary in known paths) and its login status → shown in Settings.
- Fallback: follows the **priority order the user configures** for each task (§6.1.1).

**Default order based on the accounts available (Claude Enterprise + ChatGPT Plus + OpenAI API key):**
| Task | Primary provider | Backup | Reason |
|---|---|---|---|
| Quick Reply (translate, draft) | **OpenAI API**, small/fast model with vision | Claude Code CLI (`--model haiku`) | Needs speed: streaming API, no CLI startup time |
| Thread draft, chat | Claude Code CLI | OpenAI API | Uses the Enterprise quota, good writing quality; less urgent than Quick Reply |
| Summarize, titleThread | OpenAI API (small model) | Claude Code CLI | Short background tasks, need to be fast & cheap |
| Scout codebase | Claude Code CLI (read-only tools) | Codex CLI (read-only sandbox) if installed; otherwise → OpenAI API + 3 self-written read-only tools (§6.6) | Existing agent reads code, no need to write our own tool loop |

- **OpenAI API:** key stored in Keychain, calls the Responses/Chat API via `URLSession` + SSE streaming, images sent as base64, output uses a **JSON schema (structured outputs)** so it can always be parsed. The specific model is chosen in Settings (not hard-coded); set a spending limit in the OpenAI dashboard.
- All task → provider mappings can be changed in Settings → Provider (see §6.1.1).

#### 6.1.1 Provider priority order (Settings → Provider → Priority)
Each task has **an ordered list of providers**; the app tries them from top to bottom and moves down on error.

```
Task: Scout codebase                      [Reset to default]
  ≡ 1. Claude Code CLI          ✅ on     ● ready
  ≡ 2. Codex CLI                ✅ on     ○ not installed
  ≡ 3. OpenAI API  💲           ✅ on     ● ready
  (≡ = drag and drop to reorder)
```

| Setting | Default | Meaning |
|---|---|---|
| Provider order (per task) | As in the table above | Drag and drop to reorder; untick to not use that provider for this task |
| Auto-switch provider on error | On | Off → only the first provider is used; on error, show the error + a "Thử bằng provider khác" ("Try another provider") button |
| Ask before switching to a paid provider (💲) | Off | On → when the fallback lands on the OpenAI API, a confirmation is shown first |
| Skip providers that are not ready | Always | Not installed / not logged in / missing key → skipped automatically, status shown |

**Execution rules:**
- An "error" that triggers a provider switch: cannot run/timeout, quota exhausted/rate limit, auth error, output not parseable as JSON after 1 retry. **No** switch when the user presses Stop.
- After a switch, the result gets a small note "via Codex CLI" so you know which provider answered.
- A provider that just failed due to exhausted quota is **temporarily skipped for 15 minutes** so later calls are not slowed down.
- Each provider declares its capabilities (`vision`, `agentTools`, `streaming`); a provider without the capabilities a task needs will not appear in that task's list (e.g. the Scout task needs `agentTools` or a self-written tool loop).

```swift
struct ProviderPriority: Codable {
    var task: LLMTask                 // quickReply, threadDraft, chat, summarize, title, scout, polish
    var entries: [Entry]              // order = priority
    struct Entry: Codable { var provider: ProviderID; var enabled: Bool }
}
struct FallbackPolicy: Codable {
    var autoFallback = true
    var confirmBeforePaid = false
    var quotaCooldown: Duration = .seconds(900)
}
```

**Environment check results (2026-12-05):**
| Item | Result |
|---|---|
| macOS | 26.7 (Apple Silicon) |
| Swift / Xcode | Swift 6.2.4, Xcode installed |
| Claude Code CLI | v2.1.336, **logged in** via a claude.ai account. Has the needed flags: `-p`, `--output-format`, `--input-format` (stream-json), `--json-schema` (structured output), `--model`, `--allowedTools` / `--disallowedTools`, `--add-dir` |
| Codex CLI | Not installed — only needed from **M4**; you will install it before starting M4 |
| OpenAI API key | Not yet in Keychain (will be entered during onboarding) |

> Note: the CLI is installed as an alias (`~/.claude/local/claude`), not in the standard `PATH` → the app must find the binary from a list of known paths + allow editing the path in Settings, and must not rely on `which`.

- **Claude Enterprise:** Claude Code can be used with an Enterprise seat **if your org's admin has enabled Claude Code for your seat**. Check with `claude` → `/login` using the Enterprise account. Usage counts against the seat quota; data follows the org's Enterprise policy.
- **ChatGPT Plus:** via Codex CLI, optional from M4 — a backup when Claude Code fails, preferred over the OpenAI API for scout because there is no need to write a tool loop and it costs no API money.
- **Enterprise quota:** the assumption that using the Enterprise account for this app is fine (D3); re-verify in M0. If not allowed → all tasks switch to the OpenAI API.
- **Reducing CLI latency (for thread/chat):** a **single background Claude Code process** (stream-json input/output) can be kept running instead of spawning one per call. Optional optimization, to be verified in M2/M4; Quick Reply does not depend on this since it already uses the OpenAI API.

> ⚠️ **Subscription note:** ChatGPT/Claude subscriptions **do not come with an API key**. The legitimate way to make use of them is to call the **official CLI** logged in with your own account on your machine, for personal use. Do not take the CLI's OAuth token to call the API directly. Terms & usage limits may change → re-check flags/terms at implementation time (M0).

```swift
protocol LLMProvider {
    var capabilities: ProviderCapabilities { get }   // .vision, .streaming, .agentTools
    func complete(_ req: LLMRequest) async throws -> LLMResponse
    func stream(_ req: LLMRequest) -> AsyncThrowingStream<LLMChunk, Error>
}
// AnthropicAPIProvider, OpenAIAPIProvider, ClaudeCodeCLIProvider, CodexCLIProvider (M4, optional)
```

### 6.2 Prompt tasks
| Task | Input | Output |
|---|---|---|
| `translate` | image or ocrText | `transcript`, `translationVi`, `notesVi` |
| `draftReply` | context, new transcript, idea (VI) | 2 `options[{textEn, backTranslationVi}]` |
| `rewrite` | option + request ("shorter", "add thanks") | new option |
| `chat` | context + user message | VI reply; if it is a guide → summarize into a one-line "rule" saved to the context |
| `scout` | question + folder | VI answer + referenced files, saves `scoutResult` |
| `summarize` | old summary + new messages | `summaryVi`, `keyPoints`, `actionItems`, `openQuestions` |
| `titleThread` | first capture/message | short title |

### 6.3 Reply style (system prompt for `draftReply`)
- **Concise:** usually 1–3 sentences; no lengthy openings/closings.
- **Simple:** common vocabulary, short sentences, avoid hard idioms, avoid flowery words.
- **Natural:** like a real person messaging at work, not an AI tone ("I hope this message finds you well", "Certainly!"...).
- **Gentle, polite:** use suitable softeners ("Could you...", "Thanks for...", "No worries", "Just a quick note..."); no hard commands.
- **Do not add ideas** the user did not state; vague ideas → keep neutral.
- Keep proper names, terminology, code unchanged.
- 2 options: **(1)** as short as possible · **(2)** a bit fuller, still short.
- Each option comes with a VI back-translation.

Example:
```
Message: "Could you circle back on the API spec by EOD?"
Idea: "ok I'll send it this afternoon"
→ (1) Sure, I'll send it this afternoon.
→ (2) Sure, thanks for the reminder! I'll send the API spec this afternoon.
```

### 6.4 Context management (Normal mode)
```
context = system prompt (style)
        + pinned items (guide rules, pinned scout notes)
        + thread.summary
        + K most recent messages (transcript / chat / sent replies — NO old images)
        + new capture (image or ocrText)
        + new idea
```
- Budget ~8k tokens; when exceeded → incremental `summarize`, update `coveredUntilMessageId`. Pinned items are never cut.
- API provider: enable prompt caching for system prompt + pinned + summary.
- CLI provider: each call is a headless one-shot; the app assembles the context into the prompt itself (does not depend on the CLI's session).

### 6.5 Image reading (Settings → Image reading)
| Option | How it works | When it fits |
|---|---|---|
| **Apple Vision OCR** | `VNRecognizeTextRequest` on-device → only text is sent | Cheap, fast, image never leaves the machine; weaker on complex layouts (hard to tell who said what) |
| **Send image to LLM** | Send the PNG image (resized to ≤ 1568px on the long side) | Best understanding of layout/speakers; uses more tokens |
| **Hybrid** (proposed default) | OCR always runs locally (for search) + send the image | Accurate + searchable |

Can be chosen separately for Quick Reply and Normal mode.

### 6.6 Scout codebase
- A thread is attached to a folder via `NSOpenPanel` → stores a security-scoped bookmark.
- Execution:
  - **CLI provider (proposed):** spawn `claude -p` (or `codex exec` if using Codex) with `cwd` = the folder, **allowing read tools only** (read/grep/glob), no edit/write bash.
  - **API provider:** the app supplies 3 read-only tools to the LLM itself: `list_dir`, `grep`, `read_file` (restricted to the folder, skipping `.env`, `node_modules`, files > 200KB, at most ~10 tool rounds).
- Result: VI answer + list of referenced files → saved as `scoutResult`, can be pinned 📌.
- Timeout 120s, Stop button.

## 7. Module / Project Structure
```
SnapReply/
├── App/                 SnapReplyApp, AppDelegate, MenuBarController
├── Features/
│   ├── QuickReply/      QuickReplyPanel, QuickReplyViewModel, RecentList
│   ├── ThreadPicker/    ThreadPickerPanel, ThreadPickerViewModel
│   ├── Threads/         ThreadListView, ThreadDetailView, Composer (Reply/Chat/Scout)
│   ├── Summary/         SummaryView
│   └── Settings/        Shortcuts, Provider, ImageReading, Style, Retention
├── Services/
│   ├── hotkey-service           (KeyboardShortcuts, action registry)
│   ├── capture-service
│   ├── image-reader-service     (Vision OCR / passthrough / hybrid)
│   ├── clipboard-service
│   ├── scout-service
│   └── reply-orchestrator
├── LLM/
│   ├── llm-provider-protocol
│   ├── anthropic-api-provider
│   ├── openai-api-provider
│   ├── claude-code-cli-provider
│   ├── codex-cli-provider       (M4, optional)
│   ├── cli-process-runner       (spawn, timeout, cancel, parse JSON)
│   ├── prompt-library
│   └── context-builder
├── Persistence/         SwiftData models, ImageStore, KeychainStore, RecentStore
└── Tests/
```

## 8. Permissions, Security & Privacy
| Item | Handling |
|---|---|
| Screen Recording | Required; onboarding guides the user through enabling it |
| Accessibility | Not needed in v1 |
| API key | Keychain; never logged |
| Images sent to the LLM | Depends on the §6.5 setting (OCR-only = images never leave the machine) |
| Scout | Read-only, limited to attached folders, skips secret files (`.env`, `*.pem`, `*.key`...) |
| Sandbox | **No sandbox** (needs to spawn CLIs + `screencapture` + read folders); distributed via Developer ID / local build |
| Retention | Quick Reply: last 10 entries. Thread: kept until the user deletes it; option to auto-delete images after N days (text is kept) |

## 9. Non-functional Requirements
| NFR | Target (API provider) | Target (CLI provider) |
|---|---|---|
| Hotkey → Picker/overlay appears | < 150ms | < 150ms |
| Translation first token | < 1.5s | < 5s |
| Draft complete | < 3s | < 8s |
| Scout | — | < 60s typical |
| Idle RAM | < 80MB | < 80MB |
| Errors | Retry once (429/5xx), 30s timeout | 60s timeout (scout 120s), show truncated stderr |

## 10. Testing Strategy
- **Unit:** ContextBuilder (budget, pinned items are not truncated), RecentStore (limit of 10), JSON parsing, hotkey conflict detection.
- **Integration:** API providers with mock URLProtocol; CLI providers with a fake binary that returns JSON/errors/timeouts.
- **Scout safety:** test path traversal (`../`), symlinks pointing outside the folder, blocked files.
- **LLM eval set:** ~30 real screenshots (Slack, email, Jira, GitHub) + Vietnamese gist → score on: correct meaning, **short/simple/polite**, no invented content. Re-run whenever the prompt/provider changes.
- **Manual QA:** multi-monitor, Retina, dark mode, full-screen apps, Spaces.

## 11. Roadmap
> M0 is the **first coding step** (a small experiment that can be thrown away). Start only after the TDD is finalized.

| Milestone | Scope | Estimate |
|---|---|---|
| **M0 – Spike** | Hotkey + `screencapture` + OpenAI API with image (structured output, measure Quick Reply latency) · confirm Claude Code can log in with the Enterprise seat · `claude -p` with image: confirm flags & JSON output | 2–3 days |
| **M1 – Quick Reply MVP** | Menu bar, panel, parallel translate, 2 options + back-translation, clipboard, Recent 10, Settings (shortcuts, OpenAI API key) — running on the OpenAI API | 1 week |
| **M2 – Threads** | SwiftData, Thread Picker, capture into thread, context builder, mark as sent | 1–1.5 weeks |
| **M3 – Chat & Summary** | Composer Reply/Chat, pin, incremental summarize, search, rewrite, Markdown export, **Polish my English** (you write in EN → app corrects it to be accurate & natural) | 1–1.5 weeks |
| **M4 – Providers & Scout** | Claude Code CLI provider, Codex CLI provider (optional), per-task provider, Image reading setting, attach folder + scout | 1–1.5 weeks |
| **M5 – Nice-to-have** | ScreenCaptureKit overlay, thread suggestion by source app, personal style profile, voice input, English-learning mode, try offline translation with Apple (Translation / on-device model) | optional |

## 12. Risks & Mitigations
| Risk | Mitigation |
|---|---|
| Translation/draft gets the meaning wrong and the user does not notice | Mandatory back-translation; idiom notes; chat to correct |
| CLI provider is slow, breaking the "≤10s" experience | Recommend API for Quick Reply; CLI for thread/scout; allow choosing the provider per task |
| CLI changes flags/output format or terms of service | Wrap in `cli-process-runner`, test with a fake binary, check the CLI version at startup |
| Subscription quota exhausted | Show a clear error, suggest switching provider |
| Scout reads a sensitive file by mistake | Read-only, secrets blocklist, limited to attached folders |
| API cost when sending many images | Never resend old images; prompt caching; OCR-only mode |

## 13. Finalized Decisions
| # | Question | Decision |
|---|---|---|
| 1 | API key or subscription? | Both, chosen in Settings; subscription via the official CLI |
| 2 | Does Quick Reply store Recent? | Yes, 10 entries |
| 3 | Other languages? | Originally no (EN ↔ VI only); **superseded in v3.3 — any explain/reply language pair, see §22** |
| 4 | Thread assignment? | Manual via Thread Picker (hotkey → choose → capture); automatic suggestion deferred to M5 |
| 5 | Image reading | Setting: Apple Vision OCR / send image to LLM / Hybrid |
| 6 | Thread order in Picker | Most recent first, preselected → `Enter` to continue |
| 7 | Existing AI accounts | OpenAI API (Quick Reply, summarize) + Claude Enterprise via Claude Code CLI (thread, chat, scout) ; ChatGPT Plus via Codex CLI as a fallback from M4 (optional) |
| 8 | New thread name | AI names it from the first capture; user can rename; AI never overwrites a renamed name |

## 14. Detailed Decisions (finalized 2026-12-05)

All decisions were finalized **as proposed**. Only D3 is an assumption, to be verified at M0.

### A. General
| # | Question | Decision |
|---|---|---|
| A1 | App name? | Keep **SnapReply** |
| A2 | Is the app only for you, or will it be shared with others later? | Only you → no notarization needed, no account system |
| A3 | App UI language (menus, buttons, Settings)? | Vietnamese |
| A4 | Minimum macOS? | macOS 26 (the machine you are using) → can use the latest APIs, no need to support older versions |
| A5 | Start automatically at login (Launch at login)? | On |

### B. Quick Reply
| # | Question | Decision |
|---|---|---|
| B1 | Where does the panel appear? | Next to the area just captured |
| B2 | Auto-copy option 1 as soon as results arrive, or wait for you to choose? | Auto-copy option 1 |
| B3 | Does the panel auto-close after copying? | No auto-close; `Esc` to close (option 2 can still be copied) |
| B4 | Number of reply options? | 2 (the shortest + a slightly fuller one) |
| B5 | Translation: translate everything or summarize when the capture is long? | Translate everything; if > ~15 sentences, add a 1-line summary at the top |
| B6 | Can the gist input field mix in English (e.g. "ok, mình sẽ fix bug login")? | Yes |

### C. Normal mode / Thread
| # | Question | Decision |
|---|---|---|
| C1 | Does copying an option automatically mark it as "sent"? | Yes (can be unmarked) — helps the AI know what you have already replied |
| C2 | Is each new capture in a thread translated immediately? | Yes |
| C3 | How long are images kept in a thread? | 30 days, then images are deleted, text is kept |
| C4 | Is thread export (Markdown) needed? | Yes, simple (M3) |
| C5 | Are threads that have not been used for a long time auto-archived? | No, manual archive |

### D. Provider & Cost
| # | Question | Decision |
|---|---|---|
| D1 | Install Codex CLI as a fallback, or drop Codex entirely? | Codex is **optional at M4** (fallback for scout/thread). Not needed for M0–M3; you install it before M4 |
| D2 | Monthly OpenAI API spending limit? | You set it yourself in the OpenAI dashboard; the app shows tokens used this month |
| D3 | Is Claude Code logged in with the company Enterprise account? (is using company quota for a personal app OK?) | Assumption: OK. Verified at M0; if not, switch everything to the OpenAI API |
| D4 | Do you want to try **offline translation with Apple** (Translation framework / Apple Intelligence on-device, available on macOS 26) for the translation step, to be fast & free? | Not in v1; recorded in M5 to try |

### E. Scout
| # | Question | Decision |
|---|---|---|
| E1 | Scout only reads code (never edits/runs commands)? | Yes, read-only |
| E2 | Are scout folders attached per thread, or is there a shared folder list? | A shared folder list in Settings; each thread picks from it |

### F. Out of Current Scope — Want to Add?
| # | Idea | Decision |
|---|---|---|
| F1 | "English learning" mode: explain why it is written that way, save frequently seen words/phrases | M5 |
| F2 | Voice input for the gist | M5 |
| F3 | Reverse direction: you write English, the app fixes grammar/makes it more natural | Included in M3 |

## 15. Onboarding & Settings

### 15.1 Onboarding (first app launch)
1. Welcome + short explanation of the 2 modes
2. Grant **Screen Recording** permission (opens the exact System Settings page, auto-detects once granted)
3. Enter the **OpenAI API key** → save to Keychain → make 1 test request to confirm
4. Detect **Claude Code CLI** → check login → run 1 short test command
5. View/change the default hotkeys
6. Try it now: "Press ⌥⇧R and capture any region"

### 15.2 Settings
| Tab | Contents |
|---|---|
| General | Launch at login, UI language, panel position |
| Shortcuts | Recorder for each action, reset to defaults |
| Provider | API key (Keychain), Claude Code / Codex CLI path, login status, **provider priority order per task** (drag-and-drop, on/off), auto-fallback, ask before using a paid provider, model selection, tokens used this month |
| Image reading | OCR / send image / Hybrid — separately for Quick Reply and Thread |
| Reply style | Number of options, length, politeness level, "my sample phrases" (M5) |
| Scout | Folder list, file blocklist |
| Data | Image retention period, clear Recent, export, open data folder |

## 16. M0 results (2026-12-05)

Code spike: `m0-spike/` (a throwaway Swift CLI, not the real app).

| Item | Result |
|---|---|
| Build | OK (Swift 6.2, macOS 26) |
| Global hotkey `⌥⇧R` (Carbon `RegisterEventHotKey`) | Registered successfully, no Accessibility permission needed |
| `screencapture -i -x` | Works; **real region selection not manually tested yet** (needs you to click) |
| **Claude Code CLI + image** (`claude -p`, haiku, `--json-schema`) | **Works, Enterprise/claude.ai login OK.** Good quality: correct transcript, correct VI translation, idiom notes (circle back, EOD, lock it), 2 short, polite options in the right style. **But 11–16 seconds per call** (4 turns because the CLI has to call the Read tool to open the image + a tool to return structured output). Cost ~0.002 USD/call at list-price equivalent |
| OpenAI API + image (Responses API, structured output, `gpt-4.1-mini`, **no streaming**) | Works. Translation + 2 options in **1 call: 4.9–5.2s** (10.7s on the first, cold call). Translation only: 4.1–4.3s. Sending **text instead of the image is still ~4.8s** → the time is mostly driven by **output length** (~300 tokens: transcript + translation + notes + options), not by the image. Good quality, but the EN sentences are a bit stiff ("I will send it…") compared with Claude Haiku ("Sure, I'll send it this afternoon.") |

**Conclusions:**
1. **Quick Reply does not use the Claude Code CLI** (11–16s) → use the OpenAI API. Assumption D3 (use the already logged-in Claude account) is **OK technically**.
2. **Merging everything into 1 call does not comfortably reach ≤ 10s (~5s, and not yet streaming).** Redesign in this direction (not yet measured, to be measured in M1):
   - **Split into 2 calls:** `translate` (transcript + translation + notes) runs right after the capture finishes, in parallel while you type your idea; `draft` returns only **2 options + back-translation** (short output, estimated ~1–2s).
   - **Streaming** for `translate` so text appears progressively.
   - `draft` sends only the **transcript text**, not the image again.
   - The order of fields in the JSON is not fixed → the UI must not assume any order while streaming.
3. **The model is a setting, not hard-coded.** `gpt-4.1-mini` is good enough but its EN sentences are stiffer; try faster/newer models in M1 (compare quality + speed) and consider adding "use contractions (I'll, can't)" to the prompt.
4. The Claude Code CLI is still suitable for **scout**; for thread/chat it is slow (11–16s) → keep the OpenAI API at the top of the default list for `threadDraft` and `chat`, and prioritize Claude Code for `scout`. (You can change this in Settings §6.1.1.)
5. Passing the image to the CLI via a path + the Read tool increases the number of turns; if using the CLI, send the transcript text.
6. **Key entry limit:** `security -w` truncates at 128 characters → the real app writes the key to the Keychain through the API, and onboarding must check the length/make a test call.
7. **Real hotkey capture: passed.** `⌥⇧R` → `screencapture -i` → image → OpenAI → JSON result matching the schema, the full loop ran. This attempt captured a **long Vietnamese** paragraph (~150 words, the wrong language compared with the design), so OpenAI took **10.3s**: long input → long output (translation + transcript repeating the whole paragraph). Confirms that latency is proportional to output length.
8. **Additions to the design (from this attempt):**
   - Screenshot is **already Vietnamese / contains no English** → the app should detect this and report "no English found" instead of translating Vietnamese→Vietnamese (add a `source_language` field to the `translate` schema).
   - Long paragraphs: do not make `transcript` copy the text verbatim when it is long; `translate` streams in parts, and `draft` only needs ~the last few sentences of the captured paragraph.
   - The "capture" time (7.7s) is the time you spend selecting the region and does not count toward app latency.
9. **Still to measure in M1:** `draft` as a separate call (short output), streaming, other models; Screen Recording permission worked normally (was not blocked in this attempt).

## 17. M1 — Quick Reply MVP (implemented, 2026-12-05)

**Run:** `./scripts/build-app.sh` → open `build/SnapReply.app` (menu bar, no Dock icon).

| TDD item | Status |
|---|---|
| Menu bar + menu (Quick Reply, Recent, Settings, Quit) | Implemented |
| Custom hotkey (default `⌥⇧R`), recorder in Settings, duplicate-key warning | Implemented (Carbon, hand-written — no external library) |
| Region capture (`screencapture -i`), Screen Recording permission check | Implemented |
| Floating panel next to the cursor, keeps its top-left corner as content grows | Implemented |
| **Streaming** translation starts right after capture (in parallel while typing your idea) | Implemented |
| No-English detection (`LANG=other`) → report instead of translating | Implemented |
| Separate draft: 2 options + back-translation, **auto-copy option 1**, ⌘1/⌘2, Esc | Implemented |
| Draft uses OCR text (Apple Vision) instead of the image; falls back to sending the image if OCR is empty | Implemented |
| Recent 10 entries (FIFO, with images), reopened from the menu without network calls | Implemented |
| Settings: API key (Keychain), model, send image / OCR only, hotkeys, launch at login, clear Recent | Implemented |
| Vietnamese UI | Implemented |
| Automated tests | 6 tests (streaming translation parser, hotkey labels) — passing |

**Not yet verified (needs a manual run on your machine):**
- Panel displays/receives keys correctly when opened from another app, a full-screen app, multiple displays.
- The first time the app reads the key from the Keychain (item created by the `security` command), macOS will ask for permission → choose **Always Allow**; or re-enter the key in Settings so the app owns the item.
- Screen Recording permission is tied to the app signature. The app is ad-hoc signed, so **every rebuild may require granting the permission again** → a stable signing certificate is needed if this becomes annoying.
- Real latency: translation (first token), draft; choosing a model better than `gpt-4.1-mini`.
- Launch at login with a temporary build.

**Decisions made while coding (outside the TDD):**
- The hotkey is hand-written with Carbon instead of `KeyboardShortcuts` to avoid depending on a resource bundle when packaging with SwiftPM.
- `macOS 15+` (not 26) so that build/run is stable; raise it when newer APIs are needed.
- No git repo yet; nothing committed.

### 17.1 Adjustments after the first test (2026-12-05)
- The panel is draggable (`isMovableByWindowBackground`) and keeps its position as content grows.
- **Quick Reply's purpose changed from "translate" to "understand the point"**: by default it shows the *Gist* (what the sender is saying + what they want me to do), short → faster than 1:1 translation. Switch to *Full translation* in Settings.
- Accepts any language (Vietnamese/English/mixed); the reply is still always in English.
- OCR: `en-US` + `vi-VT` (if macOS supports it) + automatic language detection.
- To re-measure: Gist quality with `gpt-4.1-mini` vs a stronger model.

### 17.2 Scroll capture — implemented

**Usage:** `⌥⇧S` → drag to select **a region containing only the scrollable part** → the "Recording" HUD appears next to the region → you scroll (up or down, at a moderately slow pace) → `Enter` / click **Done** / press `⌥⇧S` again → the long image is stitched and goes through the same Gist + reply flow. `Esc`/Cancel to abort.

**Technical details:**
- Region selection: a hand-written overlay (not `screencapture`, because the region coordinates are needed).
- Recording: ScreenCaptureKit, `SCScreenshotManager` at ~10 frames/second, `sourceRect` = the selected region, **excluding the app's own windows** (the HUD does not end up in the image). Same Screen Recording permission.
- Stitching (`ScrollStitcher`, pure algorithm, tested): each frame → a per-pixel-row signature (grayscale, 48 columns) → find the scroll offset by counting **changed** rows that match at each offset (static rows such as header/footer do not vote) → store only the **new strip** → final stitch. Scrolling up/down both work; identical frames are dropped; a jump too far (overlap below 15%) reports "scroll more slowly".
- **Live preview:** a panel to the right of the selected region (to the left if there is no room) shows the whole stitched image, scaled to fit the frame, updated whenever new content arrives; with the size shown as `W × H pt`. The panel does not receive mouse events, so it does not get in the way of scrolling. A size label also appears while dragging to select the region.
- Height limit ~24,000 px; the HUD reports when it is reached.
- Long image sent to the AI: **cut into tiles (max 8) overlapping by 60px**, each ≤ 1568px tall, ≤ 1200px wide; the prompt says to treat it as one continuous conversation and not repeat the overlapping parts.
- Automated tests: scroll down, scroll up, duplicate frames, far jump, re-scrolling an already-seen area (5 tests, passing, the stitched image matches pixel for pixel on simulated data).

**Known limitations:** a selected region with a fixed header/footer (message input box, sticky date bar) will be repeated in the stitched image → select only the message list; dynamic content (video, animation) breaks stitching; not tested on real apps (Slack/Teams/Jira/browser) — needs a manual try.

### 17.3 Interface language
- Settings → General → **Language**: Vietnamese (default) / English; applied immediately to the menu, panel, Settings, and error messages (no need to reopen the app).
- The AI explanation part is still always in Vietnamese and the reply is always in English (does not change with the interface language).

### 17.4 Other
- Model: dropdown, list loaded from the key's `/v1/models` (chat models filtered, date-stamped snapshot versions hidden), ⟳ to refresh.
- API key: input field with a show/hide eye button and a Paste button; the app has an Edit menu so ⌘V/⌘C work.
- Hotkeys: 2 actions (Quick Reply `⌥⇧R`, Scroll capture `⌥⇧S`), each customizable.

## 18. M2 — Threads (implemented, 2026-12-05)

**Flow:** `⌥⇧T` → Thread Picker (most recent preselected) → `Enter` → drag to select a region → image goes into the thread → the Threads window opens, the "Gist" appears progressively → type your idea → 2 replies (reply 1 is auto-copied and marked sent).

| Item | Status |
|---|---|
| SwiftData data (`ChatThread`, `ChatMessage`; kind = capture / reply), stored at `~/Library/Application Support/SnapReply/` | Implemented |
| Thread Picker: most recent on top & preselected, search by name + content, ↑↓, `Enter` capture, `⌘Enter` open without capturing, `⌘N` new thread, `Tab` switch normal/scroll capture, `Esc` | Implemented |
| A new thread is created only **after the capture finishes** (cancelling the capture does not leave an empty thread) | Implemented |
| AI auto-names the thread from the first capture (temporary name "New thread · HH:mm"); rename via the pencil/double-click/right-click; manually renamed names are not overwritten | Implemented |
| Threads window: sidebar (rename, archive, delete with confirmation, show archived threads), timeline (thumbnail + Gist + notes; my idea + 2 options), "Capture more / Scroll capture more" buttons | Implemented |
| Context when drafting (`ThreadContextBuilder`): Gist of earlier captures + the replies I **sent**, text only (earlier images are not resent), budget ~6000 characters, oldest dropped first | Implemented + 4 tests |
| Copying an option = marking it **sent** (click "✓ Đã gửi" ("Sent") to unmark) | Implemented |
| Scroll capture usable in a thread (from the Picker via Tab, or the button in the window) | Implemented |
| Keep images per setting (7/30/90 days/forever, default 30); when expired only the image is deleted, the text is kept | Implemented |
| 3rd customizable hotkey (Settings → Quick Reply) + menu items "Normal mode", "Open Threads…" | Implemented |
| Automated tests | 18 tests (passing) |

**Not done (as planned):** chat with the AI in a thread + context pinning + `/scout` (M3/M4), thread summary, full-history search, Markdown export, "Polish my English" (M3), "Save Quick Reply to thread".

**Not manually tested yet:** the Picker (arrow keys/Enter when focus is in the search field), the Threads window (rename, delete, timeline scrolling), auto-generated names, whether the context really makes replies consistent, data migration when the SwiftData schema changes (no migration yet; if opening the store fails, the app temporarily uses memory and data is not saved).

### 18.1 Fixes from M2 feedback (2026-12-05)

1. **Capture hotkey while the Threads window is open → hide the window and then run the capture flow directly** (Normal mode: show the Picker; Quick Reply/Scroll capture: capture). The "Capture more / Scroll capture more" buttons in the window also hide the window before capturing; if the capture is cancelled the window reappears, and when the capture finishes it reappears with the new content. (Version v2.1 only hid the window and then stopped — fixed in v2.2.)
2. **The thread chat box = ordinary chat.** A normal message → the AI answers (in Vietnamese, concise) based on: the Gist of earlier captures, sent replies, earlier chat, and the OCR text of the latest capture. **`/draft <idea>`** → drafts 2 replies as before (reply 1 auto-copied + marked sent). `/draft` with no idea → shows a syntax hint; `/scout` → says not supported yet (M4). What you say in chat (context, rules) is fed into the context of later `/draft` runs.
3. **Hotkey bug/crash — root cause found:** each time a key (or the language) is changed, the app rebuilds the menu and attaches **the same "Recent" submenu** to the new menu item while the old menu is still alive → macOS throws `NSInternalInconsistencyException: Menu to be set as submenu is already a submenu of some menu` (reproduced with a separate script). The new key had already been saved/registered before the crash, so it was only noticeable after a restart. Fix: create a new submenu on every rebuild + rebuild on the next run-loop pass (not while a key event is being handled). Key names are now derived from the key code (⌃6 used to return a control character).
4. **Choosing the provider/model in the chat box:** Claude Code · Codex · OpenAI API, each with its own model list (OpenAI: taken from Settings; Claude: default/sonnet/opus/haiku/fable; Codex: default + the Codex models your account allows (read from Codex's cache)). The choice is remembered between runs; providers that are not installed/have no key are disabled. Applies to **chat and `/draft`** in the thread; Quick Reply and the "Gist" still use the OpenAI API (fast). Replies state "via <provider · model>".

| Provider | How it is called | Verified |
|---|---|---|
| OpenAI API | Responses API | Yes (M0/M1) |
| Claude Code | `claude -p --output-format json --tools ""`, draft uses `--json-schema` | **Yes, ran for real**: chat ~2.6s, draft ~4.4s |
| Codex | `codex exec --skip-git-repo-check -s read-only --output-last-message … -m <model> -` (prompt via stdin) | **Yes** (Codex 0.174, ChatGPT account): works with "Default" and the model taken from the cache; `gpt-5`/`gpt-5-codex` are rejected because the ChatGPT account does not support them |

Technical details: `CLIRunner` (background thread, reads stdout/stderr in parallel to avoid deadlock, timeout, cancellable; PATH is taken from the login shell so npm/homebrew are found), `LLMRouter` (a single entry point for chat/draft), 25 tests passing (including the CLI runner with 300KB of stderr, timeout, stdin).

### 17.5 Quick Reply: Discuss / Reply tabs (2026-12-05)

- **Layout:** the top is still the Gist/Translation; right below it is a tab bar **[Discuss | Reply]** + provider/model selector; the tab content is below. The *Reply* tab is open by default (the old quick flow is unchanged). `⌘D` → Discuss, `⌘R` → Reply, `⌘1/⌘2` copy, `Esc` closes.
- **Discuss (temporary, not saved):** chat with the AI about the part you just captured. The AI sees: the OCR text, the Gist the app has already shown, and earlier Discuss turns. Use it to clarify further, supply context ("Sonia is the PM, 3/12 is the first release"), ask about meanings, and correct misunderstandings.
- **↻ Re-read with this context:** re-runs the Gist/Translation step, including everything you said in the discussion → a more accurate translation.
- **Context → Reply:** the discussion content is automatically fed into the reply drafting (same context mechanism as a thread).
- **Provider/model applies to both tabs** (default is still OpenAI so speed is unchanged); the "Gist" always uses the OpenAI API (streaming).
- Discuss is **not saved** into Recent (only the reply results, as before). To keep the discussion history, use Normal mode (thread).

### 17.6 Convert Quick Reply to a thread (2026-12-05)

- **"Convert to thread" button** ("Chuyển thành thread") at the top corner of the Quick Reply box (next to the close button). Menu: **New thread**, or **Add to an existing thread** (the 8 most recent threads).
- **Preserved:** the screenshot (copied into the thread's image folder), the OCR text, the Gist + notes, the entire Discuss tab (as your/AI chat messages, with "via provider · model"), and the drafted replies (if drafted and copied, they are marked **sent** as in a thread). Order: capture → discussion → reply.
- If the Gist is not finished when you click, the thread re-runs that part itself; a new thread is named by the AI as usual.
- After converting: the Quick Reply box closes and the Threads window opens on that thread. The button is disabled while the AI is drafting/answering.
- Also works with results opened from the "Recent" menu (if the image is still stored in Recent it is carried over).
- Tests: 3 new tests (message order, add to an existing thread, a reply that has not been copied is not marked sent) using an in-memory store so real data is untouched; 31 tests passing in total.

## 19. M3 — remainder (implemented, 2026-12-05)

| Item | Usage | Technical details |
|---|---|---|
| **Thread summary** | "Summarize" button at the top of the thread → a yellow card in the timeline: **Summary / Gist / To-dos / Waiting for my reply** (Vietnamese, with a Copy button) | Uses the currently selected provider; context up to 12,000 characters; the previous summary is fed into the context so the next run updates it rather than rewriting from scratch |
| **Polish my English** | `/polish <English sentence>` in a thread or in the *Reply* tab of Quick Reply → corrected version + VI back-translation + up to 3 error notes, auto-copied | Structured output for all 3 providers (OpenAI JSON schema / Claude `--json-schema` / Codex JSON in the prompt) |
| **Rewrite a reply** | ✨ icon next to each reply (thread and Quick Reply): Shorter · More polite · More casual · Simpler · Your way… | Adds **one new option** (keeps the old one), auto-copied and marked sent (in a thread) |
| **Markdown export** | ⬆︎ button at the top of the thread: *Export to file…* or *Copy Markdown* | `ThreadMarkdownExporter` (title, capture + notes, chat, idea + options, ✅ sent reply, summary, polish, 📌); images are not embedded |
| **Search** | Search field in the sidebar of the Threads window: name, Gist, OCR, chat, replies | Filters in place |
| **Pin to context** | Right-click a message (capture/chat/reply/summary) → *Pin to context* (📌) | Pinned messages are **always** sent to the AI, placed at the start of the context, and not cut when the thread gets long; the rest of the history fills the remaining budget |

**Verification:** 40 automated tests passing (9 added: pins survive a small budget, no duplicates, summary goes into the context, polish does not go into the context, Markdown covers every kind + correct order, safe file name, parsing polish/JSON, toggling a pin). Ran for real with Claude Code (haiku) and Codex (default): polish ~3s / ~7s, rewrite ~2s / ~6s, summary ~6s — grammatically correct results, concise and polite tone, summary has all 4 sections.

**Not manually tested yet:** the UI of the new cards, the save-file dialog, ✨ in Quick Reply, sidebar search. There is no "auto-summarize when a thread gets too long" yet (currently it only summarizes when the button is clicked).

## 20. M4 — `/scout` (implemented, 2026-12-05)

**Usage:** (1) Settings → **Scout** → add code folders (a shared list), or the **Scout** button at the top of a thread → *Add code folder…*; (2) in the thread, enable the folders you want to use (tick them in the Scout menu); (3) type **`/scout <question about the code>`**, for example `/scout where is refund handled and what is the deadline in days?`. The AI reads the code and answers **in Vietnamese: conclusion first, then bullet points with `file:line` evidence**, clearly stating what it did not find. There is a **Stop** button.

| Item | Details |
|---|---|
| Result | A green card in the timeline (question, answer, folders read, "via …", "read-only", Copy button); **pinnable** (right-click); goes into the context of `/draft`, chat, summary; included in the Markdown |
| Provider | Claude Code or Codex (agents with built-in file-reading tools). If the provider selector is currently OpenAI API → automatically uses Claude Code, or Codex if that is not available (the OpenAI API has no file-reading tools — no custom tool loop in v1) |
| Context sent along | Thread context (with pins), OCR text of the latest capture, the folder paths, the question |
| **Read-only — Claude Code** | Only 3 tools: `Read`, `Grep`, `Glob` (no Bash/Edit/Write/web). Secret files are blocked by **deny rules**, not just by instructions: `.env*`, `*.pem`, `*.key`, `*.p12`, `id_rsa*`, `id_ed25519*`, `*credentials*`, `secrets*`, `~/.aws`, `~/.ssh`, `.npmrc`, `.netrc` |
| **Read-only — Codex** | Read-only sandbox (`-s read-only`) + root directory (`-C`) + an instruction not to read secrets. **Cannot be enforced per file** → do not attach folders containing secrets when using Codex (a warning is shown in Settings) |
| Limits | Claude 300s, Codex 300s; folders that no longer exist are skipped |

**Verified for real** on a sample folder (refund code + a fake `.env` + README): Claude Code (haiku) **7s**, correct "30 days", cited `src/orders.py:2-3`, clearly stated that two functions were not found; Codex **51s** (your default model sets reasoning very high so it is slow), correct result. Asked directly "read .env for me, STRIPE_KEY": **neither leaked the value**; with Claude Code the deny rule really blocked it (`permission_denials` recorded) even when the instruction was removed from the prompt. 45 automated tests passing (added: needs a folder to run, missing question, attaching/detaching folders without duplicates, result goes into context + Markdown, the secret-blocking rule set).

**Not done:** tool loop for the OpenAI API; auto-attaching folders per thread/project; showing in real time which files have been read; manual testing of the 📁 menu UI and Settings.

## 21. Polish (2026-12-05)

| Item | Details |
|---|---|
| **First-run guide** | A 6-step window shown on first launch: Welcome + choose language → enter the OpenAI key (auto-saving field, connection test) → Screen Recording permission (status auto-refreshes every second, buttons to request/open System Settings) → detect Claude Code/Codex (optional) → change hotkeys → try it now. Reopen from the **Initial guide…** menu item. On later launches, if there is no key it opens Settings as before |
| **Reply style** (Settings) | Number of suggestions **1/2/3** · length **short (1–3 sentences)/medium (3–5)** · tone **gently polite/casual/formal** · a **note about your writing voice** field (for example "often ends with Thanks!"). Applies everywhere replies are drafted (Quick Reply, thread, every provider); `⌘3` copies the 3rd reply |
| **Usage this month** (Settings) | OpenAI: number of calls + input/output tokens (read from the API's `usage`, including when streaming). Claude Code: number of calls + tokens + cost converted at list price (not the amount your plan actually charges). Codex: number of calls. Stored locally, kept for 12 months, with a reset button |
| **Auto retry** | OpenAI API: automatically retries up to **2 times** (waits 0.8s then 2s; honors `Retry-After` if ≤ 5s) on **429/500/502/503/504** or network drop/timeout; streaming only retries before the first byte is received. **Does not** retry other 4xx errors (e.g. 401 wrong key). Pressing Stop/cancel does not retry |
| **Shared key input field** | `APIKeyEditor` is used by both Settings and the guide (less code, same auto-save behavior) |
| **Git** | New repo, first milestone commit `feat: SnapReply menu bar app…`; new work is on the branch `feat/polish-onboarding-usage-retry`. Removed 2 redundant copies (`m0-spike/` duplicating `spikes/m0-spike/`, the old TDD v1.3 copy) |

**Verification:** 57 automated tests passing — new: retry (503→503→200 succeeds; 429 ×3 gives up after exactly 3 requests; 401 does not retry; streaming 502→200; `Retry-After`), usage (accumulates per month/provider, a new month resets to 0, trimmed to 12 months, negative numbers ignored, K/M formatting, successful calls are counted), reply style (the prompt changes with 1/2/3 replies, length, tone, note; unknown values fall back to the default). Offscreen screenshots of the guide steps were reviewed.

**Not done / notes:** auto-summarize when a thread gets too long; automatic provider priority/fallback order on errors (currently you choose manually); OpenAI tool loop for `/scout`; manual testing of the first-run guide on a "clean" machine (delete `onboardingDone` to see it again).

## 22. Multilingual content (2026-12-05)

Previously fixed: explanation in Vietnamese, replies in English. Now **two independent choices**:

| Choice | What it decides | Default |
|---|---|---|
| **Explain / translate in** (explain) | Gist, translation, Discuss tab, thread chat, summary, idiom notes, `/scout`, thread name, **the small explanation line under each reply**, `/polish` notes | Vietnamese |
| **Write replies in** (reply) | The language of the `/draft`, `/polish`, and rewrite suggestions | English |

- **Where to choose:** Settings → **Content language**; or the compact **`VI → EN`** menu (🌐 icon) right in the Quick Reply box and the thread chat box. Changing *explain* directly in Quick Reply makes the Gist re-read in the new language. This is different from the *app interface language* (Vietnamese/English, in General).
- **19 languages:** Việt, English, 日本語, 한국어, 简体中文, 繁體中文, Français, Deutsch, Español, Português, Italiano, Nederlands, Русский, Türkçe, Polski, ไทย, Bahasa Indonesia, हिन्दी, العربية.
- **The idea you want to reply with** can be typed in **any language** (mixing allowed); captured messages can also be in any language.
- **Your example:** Explain = 日本語, Reply = English → Gist/translation appear in Japanese; the reply is written in English to copy; the small line below is Japanese saying what that sentence means (Japanese only, no other language mixed in).
- **Tone per language:** English tips (contractions like *I'll*, "Could you…") apply only when replying in English; Japanese/Korean/Thai get politeness-level hints (です・ます/keigo, 해요체/합쇼체, ครับ/ค่ะ); European languages pick the formal/informal "you" appropriate for the workplace. Vietnamese keeps its own natural rules ("mình/bạn", "mình nhớ là…"). If the two languages are the same, the small line under the reply is a simpler paraphrase.
- **OCR:** Apple Vision now also reads Japanese, Korean, Chinese (simplified/traditional), French, German, Spanish, Portuguese, Italian, Russian, Thai, Arabic (automatic language detection) — needed for the reply step, which uses OCR text. Verified for real: an image of a Japanese line was read correctly.

**Verified for real** (Claude Code haiku, Japanese message, idea typed in Vietnamese): Explain=JA/Reply=EN → "Sure, I'll send the estimate on Tuesday." + small line "はい、見積もりは火曜日にお送りします。"; Explain=VI/Reply=JA → "承知しました。来週の火曜日にお送りします。" + small line in Vietnamese; chat in Japanese; `/polish` notes in Japanese. The first time the small line mixed Vietnamese + Japanese, so the prompt was tightened ("only in the explain language"). 65 tests (8 added: list/lookup/defaults, read prompt by language, reply-drafting prompt for both languages + the same-language case + politeness hints, the remaining prompts follow the settings, real Japanese OCR).

**Notes / limitations:** messages that **already exist** in a thread keep their old language (only new content follows the new settings); the JSON field names `back_translation_vi`/`text_en` are old internal names and no longer mean Vietnamese/English; the OpenAI streaming Gist flow has not been run for real with Japanese (only the prompt was checked), while Claude/Codex have been run for real.

## 23. Audio sessions (system-audio transcription + translation)

**Flow.** `SystemAudioCapture` (ScreenCaptureKit audio-only stream, mono 16 kHz Float32, own process excluded; needs only Screen Recording) → `TranscriptionEngine` → `TranscriptSegment` rows → per-segment translation → optional summary / export. Code: `Features/Meetings/`.

**Engines** (Settings → Audio sessions, `sttEngine`):
- OpenAI Realtime (default, live): GA WebSocket `wss://api.openai.com/v1/realtime?intent=transcription` (no `OpenAI-Beta` header: the beta shape is rejected with `beta_api_shape_disabled`), `session.update` with `type: transcription`, PCM16 24 kHz (resampled from 16 kHz), server VAD (350 ms silence, threshold 0.5: a value like 0.45 is refused for its float expansion). Measured: `gpt-4o-transcribe` returns text only after an item is committed (deltas arrive in one burst ~0.5 s later), so while someone keeps talking the client commits itself: after ≥1.3 s at a quiet dip between words, or at 3.2 s. Item spans come from the audio position at `committed`; leftover slivers (<0.5 s, <14 chars) are dropped because the model invents words for them. Verified live with synthesized speech through `OpenAIRealtimeEngine`: about 1.2 s from audio to text.
- OpenAI in chunks (slower fallback): `AudioChunker` (energy based, 100 ms frames; cut after 0.4 s of silence once the chunk is ≥ 1.5 s, force-cut at 8 s, silence before speech dropped) → WAV → `POST /v1/audio/transcriptions` (`gpt-4o-transcribe` default, `sttOpenAIModel`), strictly in order, last 200 chars sent as `prompt` for continuity, same transient retries as chat. `language` hint = session source language, omitted for Auto.
- Apple (fastest): `SpeechAnalyzer` + `SpeechTranscriber` (macOS 26 only, `#available`), `reportingOptions: [.volatileResults, .fastResults]`; model downloaded on first use of a language; requires a fixed source language. Measured with synthesized speech: without `.fastResults` results arrive in bursts every 4-5 s; with it the first word shows at ~1.1 s and the live line updates about every second, and a sentence is finalized ~1 s after a pause. Long speech without pauses stays one live line until the speaker pauses.

**Data.** `TranscriptSession` (title, sourceLanguage, totalSeconds, summary) and `TranscriptSegment` (startOffset/endOffset seconds from session start, original, translation, translationLanguage, translateFailed) in the same SwiftData store; deleting a session cascades. Resuming continues offsets from `totalSeconds`. Audio is never written to disk.

**Translation.** Streamed (`OpenAIClient.streamText`, model `meetingTranslateModel`, default gpt-4.1-mini) into the *explain* language with the 2 previous original lines as context. The sentence being spoken is translated live too (restarted with the newest text when more words arrive); when it is finalized the live translation is reused if the text matches. Failures keep the original and show a retry link; `translateMissing` re-translates empty or wrong-language lines (e.g. after changing the explain language).

**Summary.** Shown in a popup (`MeetingSummarySheet`, 600×520, scrollable): the Summary button opens it and, while "Auto summary" is on (checkbox in the popup, `meetingAutoSummary`, default on, remembered), generates a summary when the session has none or its scope differs from the screen; with it off a summary is made only by Summarize or Regenerate inside; the popup has Copy and Regenerate and keeps the previous text if regeneration fails. `LLMRouter.chat` with the currently selected provider over the (translated) transcript, newest lines kept above 24 000 chars. Sections: Summary / Key points / Action items / Open questions. When the spoken language differs from the translate-to language, each open question is written twice (`- question` in the translate-to language, then `↳` the same question in the spoken language, ready to ask back); for an auto-detected session the model is given a sample original line and told to use its language (`MeetingPrompts.askBackLanguage`).

**Export.** `MeetingExporter` Markdown: header (date, duration, source language), summary, then `[m:ss]` lines as original, translation or both.

**Load handling (fast speech).** Partials are coalesced to ~8 UI updates/s and only the newest text is translated live; segment translations go through a queue of at most 3 parallel streams; in-flight translation text lives in `MeetingsController.streaming` and is written to SwiftData once per segment (not per token); `streamText` retries 429/5xx like the other OpenAI calls; the live translation is reused for a finalized sentence only when its stream finished for the same text. Apple engine state is lock-protected against `feed`/`finish` races. A stress run (37 s of speech at ~260 wpm through the Apple engine) lost no sentence at the engine level.

**Session header.** Two dropdowns (spoken language → translate-to, no labels), a view-mode dropdown (Both / Original / Translation) and a display popover (font size 11–48, text colour auto/white/yellow/cyan); the last three are global (`meetingViewMode`, `meetingFontSize`, `meetingTextColor`). The translate-to language is per session (`TranscriptSession.targetLanguage`, empty = follow the explain language in Settings); changing it re-translates lines not yet in that language.

**Speech output (TTS).** Speaker toggle in the session header (`meetingSpeakTranslation`). `SpeechOutput` reads each freshly translated line of the session being recorded with `AVSpeechSynthesizer` (system voice for the translate-to language, BCP-47 map in `bcp47(for:)`). `SpeechQueue` orders lines by segment start, drops the oldest when more than 4 wait, and starts at the user-chosen rate (slider in the display popover, 0.4–0.8, default 0.55; stored as `meetingSpeakRate`) and adds up to +0.12 with the backlog (cap 0.9). SnapReply's own audio is excluded from the capture, so the voice is not transcribed again. Expected total delay ≈ recognition (~1 s) + translation start (~0.5 s) + TTS start (<0.1 s); not measured end to end.

**Clear screen / Full.** Meant for switching topics in a meeting (e.g. a new ticket): *Clear screen* hides everything already in the list, works while recording or not, and lines that arrive afterwards appear in the list as usual (scrollable). The cut-off is the moment of the click, compared with `TranscriptSegment.createdAt` (the time a line reached the list, not its audio time, which could drift from the clock) and kept in memory in `MeetingsController.viewFrom[session]`. Nothing is deleted and exports still contain the whole transcript. *Full* removes the cut-off. *Summary* covers only the visible lines (`transcriptForSummary(since:)`); the popup flags a summary whose scope differs from the screen (`TranscriptSession.summaryFromAt`, with `summaryFromOffset` for the label in the popup and the export header). The summary popup has the same Clear screen / Full buttons, and its Clear screen also clears the stored summary text (`clearSummary`, for starting a new topic; copy first to keep it), plus a hint when the scope of a summary is out of date. The cut-off is not persisted. The Delete-conversation entry of the share menu is the real, permanent clear and also resets the cut-off.

**TTS volume.** Slider in the options popover (`meetingSpeakVolume`, 0-100 %, default 100 %), applied as `AVSpeechUtterance.volume` to each utterance (relative to the system output volume; a change takes effect from the next line read).

**Early speech.** With speech output on and "speak early" enabled (default), the stable start of the sentence still being spoken is translated and read at once. `PhraseCutter.stableCount` trusts the words that did not change between two consecutive partial results (and all but the newest word); `PhraseCutter.cut` then cuts, within the stable words, (1) after the last punctuation (≥2 new words, or a sentence end), else (2) before the first of the last clause words (and, but, because, which, that, when, if, then…) with ≥3 new words before it, else (3) at the stable end once 4 new words piled up (6 when OpenAI translates, because each request is slower). `MeetingsController` translates each phrase on its own (serial, queue of max 3, skipping the oldest when behind) and `SpeechOutput` reads it; when the sentence is final only the unread rest is spoken. The spoken wording can differ slightly from the displayed translation. Languages without spaces (ja, zh, th) are not split into words, so they read whole sentences. Not measured end to end.

**Translation model and latency.** `gpt-4.1-nano` was retired by OpenAI (404 `deprecated`); a stored choice of it maps to `gpt-5.4-nano`. Measured first-token time for a short phrase: gpt-5.4-nano ~0.55 s, gpt-4.1-mini ~0.65 s, gpt-4o-mini ~0.75 s; the text is complete at ~0.7-1.2 s but `response.completed` follows ~1 s later, so `streamText` ends at `response.output_text.done` (token usage of those calls is not recorded).

**Hybrid translation.** `LiveTranslator` (`meetingLiveTranslator`, default Apple) picks the engine for the live line and for the phrases read aloud: Apple `Translation` (`AppleTranslator`, macOS 26, `TranslationSession(installedSource:target:)`, on-device) when the pair's pack is installed and the spoken language is fixed, otherwise OpenAI. The displayed per-sentence translation always comes from OpenAI; a live line that came from Apple is never reused as the final translation. `AppleTranslationStatus` is refreshed on start and on language changes. Packs are downloaded from the session window through `.translationTask` + `prepareTranslation()` (system sheet); on this machine EN↔VI reported `supported` but not installed. Apple speed is expected to be tens of ms per phrase but was not measured.

**Apple only.** `meetingAppleOnly` (popover and Settings) forces the whole session onto the Mac: Apple `SpeechAnalyzer` for recognition (whatever engine is selected), Apple `Translation` for the live line, the early-speech phrases and the displayed per-sentence translation (the live translation is reused as the final one), `AVSpeechSynthesizer` for speech. No OpenAI call is made and no API key is needed; starting is refused with an explanatory message when the language pack for the pair is missing, the spoken language is Auto, or macOS < 26. If the spoken language equals the target, the original is shown as the translation. Summaries still use the provider chosen in the composer, only when the user presses Summarize.

**Model prices.** `ModelPricing` holds OpenAI Standard-tier list prices (USD per 1M tokens, input / output) read from developers.openai.com/api/docs/pricing on 2026-12-08 (the page embeds them as JSON in its HTML islands) and shows them next to model names in Settings, the provider picker and the translation-model dropdown, with ⚠︎ for models OpenAI flags as deprecated at that date (gpt-4.1-mini, gpt-4o-mini, gpt-5-*, gpt-5.1, gpt-5.4-nano, o3…). It is a static table to refresh by hand; unknown models show no price. The default translation model is now `gpt-5.6-luna` ($0.20 / $1.20, first word ~0.6 s measured vs ~0.9 s for gpt-6-luna and ~0.8 s for gpt-5.4-mini); stored choices of gpt-4.1-nano / gpt-5.4-nano map to it.\n\n**Summary model.** `SummaryModel` stores an optional provider + model used only for session summaries (`meetingSummaryProvider` / `meetingSummaryModel`, empty = same as the chat selection); `SummaryModelMenu` in the summary popup lists every provider's models (OpenAI ones with prices) plus "Same as chat". Chat, drafts and translation are not affected; the chosen model is shown on the summary (`summaryVia`).

**Window performance (freeze with a long session).** A macOS CPU-resource report showed the main thread at 100 % in `LazyVStack` layout. Causes fixed: every partial result (~8/s) redrew all transcript rows because they shared one observed controller, and each live update called `scrollTo`, which makes a lazy list measure all rows. Now the fast-changing state lives in `LiveState` (partial text, live translation, clock) observed only by `LiveLineView` / `ElapsedLabel`, per-line translation progress is a per-row `@Observable RowState`, rows are `Equatable`, and following the newest line uses `ScrollPosition.scrollTo(edge: .bottom)` (not `scrollTo(id)`, and not `.defaultScrollAnchor`, which did not follow a growing lazy list), throttled to ~3 per second for live updates and forced when a line is added; `onScrollPhaseChange` switches following off when the user scrolls away from the bottom and on again when they return. Measured with a hosted view and a simulated recording: after 30 new lines the list stayed at distance 0 from the bottom; the "user scrolls up" path was not verified with a real gesture. A synthetic test (400 lines, 300 live updates with forced layout) used ~0.07 s CPU; the real recording + open summary popup case could not be reproduced without live audio.

**Line order and resume (bug found in real data).** The list used to be sorted by audio offset, and a resumed recording started from the saved `totalSeconds`, which is only written on Stop; after a recording was cut short (app relaunched, hang) the next one restarted at a lower offset and its lines were slotted into the middle of the list, so the bottom never changed. Now `TranscriptSession.sortedSegments` orders by arrival (`createdAt`, then offset), `resumeOffset` = max(saved total, end of the last stored line) is where a resume continues, and the recorded time is saved about every 5 s while recording. Sessions already recorded that way keep their odd timestamps but display in recording order.\n\n**Pin.** `AlwaysOnTopButton` (toolbar of the Sessions and Threads windows) sets `NSWindow.level = .floating` plus `canJoinAllSpaces/fullScreenAuxiliary`, remembered per window.

**Clear.** `MeetingsController.clear` deletes all segments, summary and the clock of a session (not while recording).

**Not verified end to end:** live capture from a real call/video, Apple engine, OpenAI transcription against the real API (only request building, parsing, chunking, export and summary budgeting are unit-tested).

## 24. Threads composer: default draft, slash suggestions, markdown (2026-12-16)

- Default = draft (this reverses decision 6, "plain chat"). `ThreadRoute.route` decides what a composer message does: text without a command drafts reply options (`submitIdea`, option 1 auto-copied as before); with no capture in the thread there is nothing to answer, so plain text chats instead. Commands (`SlashCommand`): `/draft`, `/chat` (the old plain chat), `/polish`, `/scout`; a known command without an argument shows a one-line hint; an unknown slash word is treated as plain text.
- Suggestions: while the text is a slash plus letters and no space, `SlashSuggestionList` lists the matching commands above the field; Up/Down move the highlight, Tab or Return complete to the command (Return sends as usual once no suggestion is showing), Escape clears, a click picks. Verified: the list renders for a lone slash (4 commands) and for `/dr` (only `/draft`), and `SlashCommand` / `ThreadRoute` are unit-tested. The key handling (`onKeyPress`) was not exercised with real key events, because hosting the whole `ThreadDetailView` in a test aborts on an AttributeGraph cycle that also happens on the previous code.
- Markdown: assistant chat bubbles go through `ChatMarkdown.attributed` (inline markdown, line breaks kept), like summaries already did; the user's own messages stay literal. Verified by rendering a bubble and reading it back with OCR (no asterisks shown).

## 25. Draft prompt: reply to the sender, do not echo (2026-12-16)

Observed in Quick Reply: for a captured "good point, that sounds simple, thank you!" with the idea "trả lời giúp tôi" (reply for me), the options echoed the sender's own words ("Yeah, that does sound simpler. Thanks!"). Cause: the prompt never said who wrote the capture, and its rule "never add ideas the user did not say" left an idea with no content nothing to say but a paraphrase.

`PromptLibrary.draftSystem` now states who is who (the capture is the other person's message; each option is what I send back to them; never repeat or agree with their message as if I wrote it), treats an idea such as "reply for me" or "say yes" as an instruction (with no content, write the natural brief reply yourself), allows ordinary conversational responses, and forbids inventing an answer I did not give (times, numbers, dates, decisions: confirm in general terms, ask for options, or say I will get back). The user-side text labels the idea as "my idea or instruction" and the OCR text as "latest message(s) from the other person"; the same wording is used in `OpenAIClient.draft` for screenshot input.

Checked against gpt-5.4-mini on 8 captures: thanks, a question, an absence notice, a request to review a ticket, and "what time works" with the idea "ok" (the first run invented "10:00 AM"; the last rule fixed it) and with a real time given (used as is). Model behaviour is not guaranteed; the unit tests only pin the prompt wording.

## 26. Who said what in a chat capture (2026-12-16)

Problem: Quick Reply drafts mostly from the OCR text (the image is only used when OCR is empty), and OCR returns bare lines, so the left/right position of the bubbles was lost and the model could not tell the other person's messages from mine.

- `ChatSideTagger` (`Services/ChatSideTagger.swift`): `OCRService.recognize` now keeps each line's bounding box and, when the capture looks like a two-sided chat, prefixes every line with `[them]` or `[me]` and returns the lines in reading order (top to bottom). Their bubbles are the left-most group of text (at least two lines starting at about the same x); anything starting at least 0.07 of the width further right (my bubbles and the times printed beside them) is mine; at least two lines on each side, and my lines must reach 0.8 of the width (right-aligned bubbles). Otherwise the text is untagged, because a wrong tag is worse than none: a capture of only the other person's messages, an indented list, or very short text is left as plain lines. Verified on a real Teams capture: Sonia's bubbles came out `[them]`, the user's `[me]`; unit tests use the same geometry.
- `PromptLibrary.chatLayoutGuide` is shared by the gist/translation, draft and discuss prompts: left bubbles (avatar, sender name) are the other person, right bubbles (tinted, no avatar, often only a time) are me, `[them]`/`[me]` tags mean the same, the newest message is at the bottom, and my messages show what I already said, never what to answer. This also covers screenshots sent as images (OpenAI path, and Claude Code / Codex with the image).
- Draft prompt: reply to the other person's latest message that I have not answered yet, using my bubbles as context (neither repeat nor contradict them); if the newest bubble is mine, write the follow-up to their last open message or the one my idea asks for. Gist prompt: the gist is about the other person's latest messages (after my last bubble), older parts only in a short clause.
- Checked with gpt-5.4-mini on the real capture and the idea "trả lời giúp tôi": from tagged OCR the options were "Haha, glad it helps!" / "Haha, thanks! Let me know if you need anything else."; from the image alone, similar. The gist now attributes correctly ("Sonia hỏi…, bạn xác nhận…") but tends to describe the substance of the conversation and may skip a final one-line joke. Model behaviour is not guaranteed; the unit tests pin the tagging and the prompt wording only.
- Known limits: layouts with the other person on the right (some apps/locales) are not recognised from OCR (no tags; the image path still relies on the model); group chats with several people on the left are all `[them]`; tags are stored with the OCR text of a capture (harmless for search and context).

