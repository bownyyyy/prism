# Changelog

All notable changes to Prism are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Android dock icons, drag-to-switch tabs, directional page transitions, interactive back gestures and swipe dismissal for voice and history. Pull down in Today or Notes to sync a paired device.

### Fixed
- Windows sidebar icons and labels stay in place when switching sections. Selection, keyboard highlights, dialogs, the narrow sidebar, Today focus mode and the Notes assistant pane now ease into position and respect reduced motion.

## [2.0.0] - 2026-12-29

### Added
- Flutter 3.41+ cross-platform Windows x64 and Android client following the 92/5/3 paper-and-ink design system and 6 bundled typography faces.
- Local SQLCipher v4 + FTS5 trigram encrypted vault in a persistent background Isolate, with lossless non-destructive migration from 1.3 Windows DPAPI and Android `Vault.java` databases.
- Adaptive dual-platform shells: collapsible Windows desktop rail, framed panes, full keyboard shortcuts, Command Palette, History Drawer; Android floating 4-tab pill dock and Voice Orb.
- Complete workspaces: Today (daylight axis, schedule proposals, main conversation), Notes (local FTS5 + explicit semantic recall, 3-pane Ask Assistant, focus writing, warm echo quotes), Collections (all 12 declarative dynamic views + QuickJS computed columns + extension lifecycle), Knowledge Graph (verified-only <=6 neighborhood), AI Assistant (4-tier tasks, Soul/Memory/15-tool Policy matrix, conditional activity undo), Settings (5 presets + custom Hex accents, device pairing, side-by-side conflict resolver).
- Deep native bridges: Windows frameless chrome + Snap, DPAPI, single-instance, DWM privacy thumbnails, headless `--alarm` reminders, tray, lightweight Win32 desk-corner widget; Android Keystore, exact/approximate `AlarmManager` notifications, 4x2 `AgendaWidgetProvider`, `ACTION_SEND` share ingestion, `FLAG_SECURE`.
- Unified iFlytek IAT v2 streaming voice input (`wss://iat-api.xfyun.cn/v2/iat`) via native WinMM / Android `AudioRecord` PCM capture, backed by server-issued signed tickets (`/api/voice/status`, `/api/voice/xfyun/ticket`) with encrypted local credential fallback.

### Removed
- All local OS speech recognition implementations (`SpeechRecognizer`, Windows `Win+H` dictation injection) and legacy bundled Node/WebView runtimes.
