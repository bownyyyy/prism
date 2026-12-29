# Prism

A local-first personal knowledge, scheduling, and AI assistant workspace for **Windows** and **Android**, backed by a self-hosted **Node.js + PostgreSQL** personal server.

## Repository Structure

```text
prism/
├── client/                 # Flutter 3.41+ client (Windows x64 + Android API 26+)
│   ├── lib/                # Pure Dart domain, SQLCipher + FTS5 worker, 92/5/3 UI, OTA updater
│   ├── windows/runner/     # C++17 Win32 native bridge (frameless chrome, DPAPI, DWM, tray, corner widget, WinMM audio)
│   ├── android/app/        # Kotlin native bridge (Keystore, AlarmManager, Home Widget, AudioRecord, APK installer)
│   ├── packaging/          # Closed-manifest Inno Setup installer template
│   └── tool/               # Build, packaging, artifact purity, and glyph checks
├── server/                 # Self-hosted personal server (Node 24 + PostgreSQL 18 + QuickJS + iFlytek IAT v2 ticket signer)
│   ├── core/               # HTTP/NDJSON API, sync engine, E1 semantic index, voice ticket signing
│   ├── bot/                # Codex runner & assistant runtime
│   ├── deploy/             # Docker Compose overlays (E1 embedding, iFlytek voice secrets) & encrypted backup
│   └── tests/              # Automated backend & bot regression suites
├── docs/
│   ├── redesign-2.0/       # Visual design spec & interactive v3 HTML prototypes
│   ├── contracts/          # Object, sync, bot, and recovery contracts
│   ├── GIT-WORKFLOW.md     # Solo + multi-Agent Git workflow, versioning & release runbook
│   └── OTA-ARCHITECTURE.md # Cross-platform OTA update, delta patch & rollback architecture
├── scripts/                # Secret/PII guard & release helpers
└── .github/workflows/      # CI testing & tag-triggered Windows/Android release pipeline
```

## Quick Start

### Server (Node.js 24+)

```bash
cd server
npm ci
npm test
```

### Client (Flutter 3.41+ / Dart 3.11+)

```bash
cd client
flutter pub get
flutter analyze
flutter test
dart test test/integration -r expanded
```

Run an isolated QA profile on Windows (never touches personal data):

```powershell
flutter build windows --debug
.\build\windows\x64\runner\Debug\prism_client.exe --qa dev-local
```

## Security & Privacy Commitments

- Local database encrypted with **SQLCipher v4 (AES-256)**; master keys are sealed by Windows DPAPI / Android Keystore.
- `local: true` notes, unsent drafts, and local FTS5 text searches never emit outbound requests.
- No secrets, keystores, personal databases, or server endpoints are ever stored in Git (enforced by `scripts/check_secrets.py` in CI).

## Versioning & Releases

Prism uses Semantic Versioning (`MAJOR.MINOR.PATCH+BUILD`, where `BUILD = MAJOR * 10000 + MINOR * 100 + PATCH`). Pushing an annotated release tag `vX.Y.Z` triggers GitHub Actions to verify tests, build signed Windows & Android artifacts, generate `release-manifest.json` + `SHA256SUMS`, and publish a GitHub Release consumed by the in-app OTA updater. See [docs/GIT-WORKFLOW.md](docs/GIT-WORKFLOW.md).
