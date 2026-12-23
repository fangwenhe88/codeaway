# CodeAway: AI Coding Remote

> Control the AI coding agent on your Mac from your iPhone — continue sessions, approve tool calls, and browse project files without being tied to your desk.

[![Swift](https://img.shields.io/badge/Swift-5.9-orange.svg)](https://swift.org)
[![macOS](https://img.shields.io/badge/macOS-15.0+-silver.svg)](https://developer.apple.com/macos)
[![iOS](https://img.shields.io/badge/iOS-18.0+-blue.svg)](https://developer.apple.com/ios)
[![License](https://img.shields.io/badge/Host%20License-MIT-green.svg)](LICENSE)

<p align="center">
  <img src="docs/screenshots/home.png" width="150" alt="Sessions">
  <img src="docs/screenshots/chat.png" width="150" alt="Chat with approval card">
  <img src="docs/screenshots/files.png" width="150" alt="Remote files">
  <img src="docs/screenshots/preview.png" width="150" alt="Syntax highlighted preview">
  <img src="docs/screenshots/hosts.png" width="150" alt="Add Host">
</p>

<p align="center">
  <img src="docs/screenshots/watch-approval.png" width="120" alt="Apple Watch approval">
  <img src="docs/screenshots/watch-sessions.png" width="120" alt="Apple Watch sessions">
  <img src="docs/screenshots/duo-outer.png" width="120" alt="Foldable iPhone">
</p>

## What is CodeAway?

CodeAway lets you keep shipping while you're away from your keyboard. A lightweight macOS **Host** app runs on your own Mac, talks to the coding agent CLIs you already use, and exposes a small local HTTP API. The **CodeAway** app on iPhone (plus Apple Watch and foldable iPhone layouts) connects over your local network: send prompts, watch replies stream in, approve tool calls, and browse the files the agent is editing.

- Works with **Codex**, **Claude Code**, **DeepSeek (`dsh`)**, **Gemini**, and **OpenCode**
- **Local network only** — no account, no cloud relay, no tracking
- Native SwiftUI, zero third-party dependencies

## Open source, on purpose

This repository publishes the parts that matter for **trust and interoperability**:

| Included here | Closed source |
|---|---|
| ✅ **CodeAway Host** for macOS (`MacHost/`) | ❌ iPhone / foldable iPhone app |
| ✅ Wire protocol, RPC envelope, shared models (`Shared/`) | ❌ Apple Watch app & Widgets |
| ✅ API documentation & build instructions | ❌ Marketing site / App Store assets |
| ✅ Product screenshots & roadmap | |

You can audit exactly what runs on your Mac and what data leaves it (nothing). You can also build your own client on top of the documented local API. The consumer apps remain closed source so the product design and App Store experience stay unique — please don't republish clones of the app itself.

## Features

- **Bonjour discovery** (`_codeaway._tcp`) on your LAN, plus manual IP connection
- **Streaming chat** over Server-Sent Events backed by real CLI subprocesses
- **Approval cards** (Allow once / Allow this turn / Deny) surfaced to iPhone and Apple Watch
- **Read-only file browser** with syntax-highlighted previews (1 MB preview limit)
- **Multi-engine** host: pick the engine and working directory in the Host window
- **Apple ecosystem**: iPhone, Apple Watch companion, Widgets + Live Activity, foldable split view
- **Try Demo** built into the app for a no-Mac preview

## Architecture

```
iPhone / Apple Watch app (SwiftUI, closed source)
        ↑
        │ HTTP JSON-RPC + SSE   {ok, value, error}
        │ Local network only (Bonjour _codeaway._tcp, port 18417)
        ↓
CodeAway Host (this repo, macOS 15+, SwiftUI)
├─ HTTPWSServer         Network.framework listener + Bonjour advertisement + SSE
├─ AgentProcessManager  spawns codex / claude / dsh / gemini / opencode, streams stdout
└─ HostConfig           engine, working directory, API key (stored locally)
```

## Host API

Base URL: `http://<mac-ip>:18417`

| Endpoint | Method | Body | Response |
|---|---|---|---|
| `/api/health` | GET | — | `{ok, value: {status, engine, running}}` |
| `/api/session/prompt` | POST | `{sessionID, text, engine?, workingDirectory?}` | SSE stream of `ChatMessage` deltas, ended by `data: [DONE]` |
| `/api/approval` | POST | `{callID, decision}` | `{ok, value: {received: true}}` |
| `/api/files/list` | POST | `{path}` (`~` supported) | folders first, hidden files skipped |
| `/api/files/read` | POST | `{path}` | UTF-8 text, max 1 MB |

Requests use the envelope `{"endpoint": "...", "args": {...}}`. The SSE payload is a `ChatMessage` JSON object encoded with ISO-8601 timestamps. Every chunk of one reply shares the same `id`; clients should append `content` to the existing message.

## Quick start

Requirements: macOS 15+, Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodegen generate
open CodeAwayHost.xcodeproj
# Select the CodeAwayMac scheme → Run
```

Or from the command line:

```bash
xcodegen generate
xcodebuild -project CodeAwayHost.xcodeproj -scheme CodeAwayMac -configuration Release build
```

The host will:

1. Start the HTTP + Bonjour server on port `18417`
2. Show its local address, Bonjour service name, and which CLI engines are installed
3. Wait for the iPhone app to connect (or for your own API client)

> The host is intentionally **not sandboxed** so it can spawn the installed CLI engines and read the project folders you browse. API keys stay in the local `UserDefaults` on your Mac.

### Use your own client

The protocol above is intentionally small and documented in [`Shared/Sources/Protocol/RPCProtocol.swift`](Shared/Sources/Protocol/RPCProtocol.swift). Point any HTTP+SSE client at the host to build your own automation, dashboard, or platform client. Pull requests that improve the host or protocol are welcome.

## Roadmap

- [x] macOS Host with real CLI streaming and file API
- [x] iPhone app with Bonjour discovery, chat, approvals, file preview
- [x] Apple Watch companion + Widgets / Live Activity
- [x] Foldable iPhone adaptive split view
- [ ] App Store release (in review)
- [ ] End-to-end encryption (Noise IK) and optional relay for remote access
- [ ] Android client
- [ ] StoreKit 2 Pro unlock

## Security & privacy

- No analytics, no accounts, no ads, no third-party SDKs
- Traffic stays on your LAN; the host only listens on your local network
- Review every endpoint in [`MacHost/Sources/HTTPWSServer.swift`](MacHost/Sources/HTTPWSServer.swift)

## License

The host code, protocol files, and documentation in this repository are released under the [MIT License](LICENSE). The **CodeAway** name, logo, and the closed-source iPhone / Apple Watch / Android apps are not covered by this license.

## Host API additions (v1.2)

- `GET /api/status` — engine, working directory, available CLI engines.
- `POST /api/settings` — update the active engine and project directory.
- `POST /api/session/cancel` — stop the running turn for a session.

## App 1.3 highlights

- Localized in English and Spanish (app, Apple Watch app, widgets, permission prompts, App Store listing, store screenshots).
- Voice input in the chat composer using Apple Speech framework.
- Generic ASO positioning without third-party trademarks; canonical Privacy Policy, Terms of Use and Support pages.
