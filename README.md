<p align="center">
  <img src="docs/app-icon.svg" width="140" alt="AI Session Hub logo">
</p>

<h1 align="center">AI Session Hub</h1>

<p align="center">
  <b>A native macOS manager for your terminal AI coding agents</b><br>
  <sub>Monitor · Recycle · Revive & Restore your Claude Code / Codex / Gemini sessions</sub>
</p>

<p align="center">
  <a href="README.zh-CN.md">简体中文</a> · English
</p>

<p align="center">
  <a href="https://github.com/harrylianghuan/ai-session-hub/releases/latest"><img src="https://img.shields.io/github/v/release/harrylianghuan/ai-session-hub?color=D97757" alt="release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/harrylianghuan/ai-session-hub" alt="license"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B-lightgrey?logo=apple" alt="platform">
  <img src="https://img.shields.io/badge/arch-universal%20%28arm64%20%2B%20x86_64%29-blue" alt="arch">
  <img src="https://img.shields.io/badge/SwiftUI%20%2B%20Python-zero%20deps-8E8E93" alt="stack">
</p>

<p align="center">
  <img src="docs/screenshot-main.png" width="880" alt="Main window"><br>
  <sub>Main window · live sessions grouped by agent (demo mode capture)</sub>
</p>

---

## Why

If you work with Claude Code / Codex CLI all day, your terminal quickly fills up with a dozen agent sessions that:

- 🍴 **quietly eat memory** — a single claude session can take 100–300MB
- 💔 **break on restart** — after rebooting the terminal or machine, you have to `--resume` them back one by one
- 🫥 **are unrecognizable** — session UUIDs tell you nothing about what was being discussed

AI Session Hub rounds up those "stray" sessions into one lightweight native window: **see them, recognize them, never lose them**.

## Features

### 📊 Live resource monitoring
CPU / memory / uptime per session, refreshed every 5s. CPU > 30% turns red, memory > 200MB turns amber. Summary cards show totals.

### 🗂 Agent tabs
A row of agent chips (Claude Code / Codex / Gemini…) with official brand marks and session counts — click one to see only its sessions. Newly installed CLIs appear automatically.

### 💬 Session digests
The most recent message of every session is shown as a digest (🙋 you / 🤖 the agent), so you can tell at a glance which session is which.

### ♻️ Idle recycle
Sessions with no new messages for 24h+ are flagged idle. One click batch-terminates them to free memory — conversation history stays on disk and can be revived anytime.

### 📜 History launcher
The 40 most recent sessions (including finished ones) are listed with digests and last-activity time. **Double-click any entry to reopen it in iTerm2** with full context.

<p align="center">
  <img src="docs/screenshot-history-real.png" width="880" alt="History launcher"><br>
  <sub>History launcher — double-click any session to revive it</sub>
</p>

### 🔍 Full-text search
Search the **entire conversation content** of all sessions — not just digests. Keywords are highlighted in context snippets. Defaults to the last 14 days; `--all` for full history.

<p align="center">
  <img src="docs/screenshot-search.png" width="880" alt="Full-text search with highlighted keyword"><br>
  <sub>Searching "retry" — the keyword is highlighted in every hit</sub>
</p>

### 💾 Snapshots + one-click restore
Save `(agent, session_id, cwd)` as a snapshot before restarting; restore everything afterwards — into iTerm2 tabs (`claude --resume <id>` / `codex resume <id>`) or into tmux (nothing interrupted). Snapshots also auto-save every 10 minutes.

<p align="center">
  <img src="docs/restore-flow.svg" width="760" alt="Restore flow">
</p>

### 🗑 Trash & rename
Move finished sessions to a built-in trash, restore or empty them later. Rename frequently-used sessions for quick recognition.

<p align="center">
  <img src="docs/screenshot-trash.png" width="880" alt="Trash view"><br>
  <sub>Trash — restore or empty archived sessions</sub>
</p>

### 📌 Menu bar companion
A template-style menu bar icon (auto-adapts to light/dark menus) with totals and quick actions; flips to ⚠️ when agent memory exceeds the watermark.

## Performance

Measured on 1.2GB of real session data:

| Operation | Cost |
|---|---|
| 5s background refresh | 0.33s (UI rebuild skipped when nothing changed) |
| Search · repeated keyword | 0.035s |
| Search · new keyword | 0.28s |
| Resident memory | ~28MB |
| CPU while in background | ≈ 0% |

No index, no daemon, no network — grep + caching does all the work.

## Install

### Option 1: Download (recommended)

1. Grab `AI-Session-Hub-v1.1.0-universal-macos.zip` from [Releases](https://github.com/harrylianghuan/ai-session-hub/releases/latest) and unzip
2. Drag **AI Session Hub.app** into `/Applications`
3. First launch: **right-click → Open → Open** (no Apple notarization; allow once), or:

```bash
xattr -dr com.apple.quarantine "/Applications/AI Session Hub.app"
```

Requirements: macOS 13+; universal binary (Apple Silicon / Intel); system Python 3 only.

### Option 2: Build from source

```bash
git clone https://github.com/harrylianghuan/ai-session-hub.git
cd ai-session-hub
./build.sh && open AISessionHub.app
```

## Supported Agents

| Tier | Agents | Capabilities |
|---|---|---|
| **Deep** | Claude Code, Codex CLI | session matching + digest + precise `--resume` restore |
| **Standard** | Gemini CLI, OpenCode, Amp, Cursor Agent, Copilot CLI, Qwen Code, Aider, Crush, Goose | process detection (incl. `node`/`python` wrappers) + resource monitoring + snapshot restore (restart in place) |

Adding an agent is one line in the backend `AGENTS` registry.

## How it works

Conversation history is **already persisted** by the CLIs themselves (`~/.claude/projects/`, `~/.codex/sessions/` — appended on every message). So "saving" a session only records `(agent, session_id, cwd)`; restoring just replays `--resume` in the right directory.

Session↔process matching uses two heuristics: the `--resume <uuid>` in the process argv, and **process start time ≈ session-file birth time** alignment.

## Comparison

| Approach | Best for | One-liner |
|---|---|---|
| **tmux** | Planned setups | sessions in tmux never break; useless if you forgot to start one |
| **AI Session Hub** | Existing strays | manages the dozen sessions already scattered in your terminal |
| vibe-kanban / claude-squad | Multi-agent orchestration | heavyweight containers for new sessions |

They compose: new sessions in tmux, strays in Hub, heavy parallel work in orchestrators.

## Privacy

- Zero network, zero telemetry — everything stays local
- Snapshots store metadata only (paths / session IDs / 100-char digests), excluded from git by default
- ~1000 lines of auditable source (`ai_sessions.py` + `main.swift`)

## FAQ

**Q: "Cannot verify developer" on first launch?**
Individual developer, no Apple Developer account ($99/yr) for notarization. Right-click → Open to allow once.

**Q: Will in-flight tasks resume?**
No. Restore brings back full conversation context; running commands, terminal scrollback and input drafts are lost.

**Q: My agent isn't listed?**
11 common CLIs are covered. Special binary names: add one line to the backend `AGENTS` registry — PRs welcome.

**Q: Where does my data live? Does the tool touch it?**
History always stays in the official claude/codex directories. This tool only *reads* metadata and the last message for digests.

**Q: Is this a tmux replacement?**
They complement each other: tmux prevents breaks, Hub rescues what already broke — and Hub can restore *into* tmux.

## Roadmap

- [ ] Deep restore for standard-tier agents (Gemini session matching)
- [ ] Global hotkey
- [ ] Launch at login + auto-restore
- [ ] Apple notarization (if a developer account ever materializes)

## Contributing

Issues and PRs welcome — agent adaptations, UI polish, bug fixes. Before submitting:

```bash
python3 ai_sessions.py list          # backend self-check
./build.sh && open AISessionHub.app  # frontend build
```

## Acknowledgments

- Agent brand marks from [simple-icons](https://simple-icons.org); trademarks belong to their owners
- Personal local tool; not affiliated with Anthropic, OpenAI or Google

## License

[MIT](LICENSE) © harrylianghuan
