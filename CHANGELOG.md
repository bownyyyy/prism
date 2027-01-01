# Changelog

All notable changes to Prism are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.6.0] - 2027-01-01

### Added
- Manage personal skills in Settings on Windows and Android. Preview text from a Markdown file or the clipboard, edit, enable, archive, restore, and review previous versions. Imported and assistant-created skills start disabled.
- Browse and copy the server's read-only guides for record design, views and follow-up questions. The assistant can look up relevant personal skills without loading unrelated instructions into each chat.

### Changed
- Select multiple short options directly in record forms. Existing field definitions and saved entries stay intact.
- Put record books in the phone dock and moved the knowledge graph to the Notes menu. The desktop sidebar keeps its shortcuts.
- Show color swatches when creating a collection. Offer list, table and gallery first when creating a view, with other layouts and field selection available on demand.
- Ask the assistant to reuse existing record books, start new tables empty, and ask only for missing decisions that affect the result.
- Show selected answers first in long assistant forms. Expand a field to compare choices and use the pencil to enter a custom answer. Simplified note and schedule proposals.
- Show short choices inline and group consecutive yes-or-no fields in desktop record forms. Add a custom record title on demand.
- Keep the main chat above a collapsible side chat list in the desktop sidebar. Show one line per chat, using the opening message for untitled chats. Search and history still show message previews.

### Fixed
- Let users answer a yes-or-no question with no default in one tap. Hide the previous version in the activity log when an item has no earlier version.
- Open desktop record and view menus beside the control that was clicked.

## [2.5.4] - 2026-12-31

### Fixed
- Tolerated bounded device-to-server clock drift when validating server-issued Xfyun voice tickets (anchoring remaining lifetime to the authenticated HTTPS `Date` header within Xfyun's ±5 min HMAC window, with a 30 s fallback without `Date`), and surfaced a dedicated system-clock hint instead of misreporting excessive clock skew as a pairing or Xfyun config failure.

## [2.5.3] - 2026-12-31

### Fixed
- Prevented adopting or dismissing a `note_proposal` (or adopting a schedule `plan`) while a chat turn is still streaming from tripping `guard()` stale-ref aborts, discarding in-flight SSE deltas, or failing explicit delivery checks, and preserved assistant replies in conversation history after proposal adoption/dismissal while keeping underlying source revocation and content-tamper guards intact.

## [2.5.2] - 2026-12-31

### Added
- Ships the complete v2.5.0 Agent UX, tool reliability, and four-layer desktop/home-screen widget synchronization release to GitHub Releases & OTA (structured multi-field elicitation forms, `propose_schedule`/`commit_schedule` tools, automatic Android/Windows IANA timezone detection, cross-device action-only undo receipts, and 7-day rolling UTC-instant widget sync with exact boundary alarms and low-power `WorkManager`).

### Fixed
- Prevented unrelated isolated test fixtures from triggering the 03:00 UTC nightly `tidy` reflection job during live wall-clock runs by adding an opt-out `tidy` option on `createRuntime`/`schedule` (defaulting to `true` in production).

## [2.5.1] - 2026-12-31

### Added
- Ships the complete v2.5.0 Agent UX, tool reliability, and four-layer desktop/home-screen widget synchronization release to GitHub Releases & OTA (structured multi-field elicitation forms, `propose_schedule`/`commit_schedule` tools, automatic Android/Windows IANA timezone detection, cross-device action-only undo receipts, and 7-day rolling UTC-instant widget sync with exact boundary alarms and low-power `WorkManager`).

### Changed
- Parallelized Windows and Android release builds alongside CI checks in `.github/workflows/release.yml` while keeping full CI + artifact audits mandatory before `publish-release`.

### Fixed
- Tightened Android/Windows release archive file-extension checks in `client/tool/release_package.py` so database files (`.sqlite`, `.sqlite3`, `.sqlite-wal`, `.db`) remain strictly blocked without falsely rejecting AndroidX WorkManager's `META-INF/androidx.sqlite_*.version` metadata entries.

## [2.5.0] - 2026-12-31

### Added
- Structured multi-field elicitation cards (`request_wait` form mode) allowing single-choice, multi-choice, toggle, and text inputs with smart defaults and one-click submission in a single turn.
- First-class schedule tools (`propose_schedule` and `commit_schedule`) compressing draft conflict checking, creation, update, and adoption into single-hop calls with structured error recovery (`reason`, `field`, `hint`, `retryable`).
- Automatic native IANA timezone detection across Android (`TimeZone.getDefault().id`), Windows (live system ICU mapping + `WM_TIMECHANGE` updates), and Dart (`PrismClock.resolveZoneId` + `SetZone`), eliminating manual timezone confirmation turns.
- Persisted authoritative `adoption` action receipts on adopted schedule plans, enabling guarded action-only undo across peer devices and after app restarts.
- Four-layer desktop and home-screen widget synchronization: default-visible non-local schedules (including AI-adopted and AI-committed items with per-schedule opt-out), direct event-driven publishing with pause/exit flush, 7-day rolling UTC-instant public snapshots supporting ongoing/overnight/all-day/DST/offline timezone rollover, Android exact boundary & midnight alarms with boot recovery and low-power `WorkManager` cross-device sync (including attached-paused handoff), and Windows tray low-frequency sync.

### Changed
- Assistant interaction prompt now follows an autonomy gradient: reuses known context and timezone, proactively proposes editable drafts with sensible defaults for reversible actions, batches multi-dimensional clarifications into one form, and removes redundant per-turn `get_work` calls.
- Schedule proposal cards display full local date, start–end time ranges, durations, and modification indicators for existing actions; chat tool summaries now map all current tool names and distinct error reasons instead of generic fallbacks.
- `discover` now indexes built-in tool IDs, usage guidance, and bilingual keywords; `commit_schedule` / `prism:decision` supports natural confirmation phrases and explicit multi-draft `artifactId` targeting while strictly blocking form-generated text from authorizing schedule writes.

### Fixed
- Eliminated the `stale` self-abort race condition during concurrent `poll()` and transactional writes by committing `run.refs` and run state atomically via `t.onCommit`, and guarded SSE stream writes against disconnected clients.
- Fixed cross-device plan adoption sync so UI adoption updates `artifact.status = 'adopted'`, reconciles pinned work and moved-action references atomically, settles only explicitly bound confirmation waits (`confirmArtifactId`), preserves unrelated waits, and clears optimistic conflict state.
- Preserved assistant waiting questions in conversation history without duplicating the card header, routed single-wait chat replies cleanly, and ensured collection-based privacy revocations clear public widget snapshots immediately.

## [2.4.0] - 2026-12-30

### Added
- Ask AI from Today, a note, a collection, the graph or search. After dictating, review the text and choose whether to save a note or ask AI.
- Android has four home screen widgets. Quick Bar opens capture or chat, Today shows up to four upcoming items, Daily Card shows the next one, and Sticky Note shows the latest note you’ve chosen to share.

### Changed
- Today, Notes, Graph and Assistant share headers, search fields, cards and menus. Notes keeps the same controls as you switch between list, calendar and timeline.
- Pin notes to the top of lists and local search, edit appointments and reminders, and manage collection membership. Undo deletions or recover deleted notes from Trash.
- On phones, Assistant opens directly in chat. The dock shows when a reply is due and clears space for the keyboard and detail screens. Swipe back to return to your previous position.

### Fixed
- Settings keeps the selected tab in view, including Update on narrow screens and at larger text sizes.

## [2.3.0] - 2026-12-30

### Added
- Assistant now keeps separate, searchable conversations. Pin, rename or archive a chat, ask questions in a dedicated note or topic thread, and save selected turns through an editable note proposal.
- Notes now includes calendar reviews, dated backfill and a timeline by recording, event or creation time. Settings can help classify older notes, move them out of the library and restore them later.
- The graph now opens on connected groups of notes, AI knowledge and themes. Filter layers, inspect a source, add a verified link or focus on one neighborhood.
- Review core memories, topics and retrieval clues in Assistant. Personal principles can be locked, corrected or archived. Nightly reflection uses cited sources and respects recent dismissals.

### Changed
- Today puts the schedule and today's personal notes together. Quick capture saves a note, and the voice sheet offers sending to AI as a separate action.
- Chat, note reading and editor previews share Markdown formatting, including tables, task lists and code blocks. Wide writing windows can show editing and preview side by side.
- Global search groups personal notes, schedules and collections separately from chat history. Archived notes stay out of active search.

## [2.2.0] - 2026-12-29

### Added
- Settings → Appearance now previews font size as you adjust it. Follow the system or choose one of five sizes from 90% to 150%. Prism remembers your choice on this device.

### Changed
- Larger Android text makes conversations and notes easier to read. Windows keeps compact controls with clearer titles, body text and captions.
- Navigation, editors, collections and dialogs now adapt to larger text on Android and Windows, including accessibility sizes up to 200%.

## [2.1.2] - 2026-12-29

### Fixed
- Mobile input boxes and blank writing paper now reopen the keyboard after dismissal. Tapping outside or dragging a conversation dismisses it, and the composer stays clear of Android's gesture bar.
- Rapid tab changes and dock scrubbing now keep one page visible throughout the switch, without blank frames or overlapping content. Swiping back from a detail still reveals the retained parent.
- Android Recents now shows the current screen when screenshot protection is off. Protected sessions block screenshots and task snapshots and cover private content when leaving the app.

## [2.1.1] - 2026-12-29

### Fixed
- Fixed hosted GitHub Actions CI & release compatibility for Visual Studio 18 / MSVC 14.52 (`<experimental/coroutine>`), Android `sdkmanager` path and license acceptance, CRT/build-tools selection, and Windows SQLCipher/golden test execution.
- First automated GitHub Release carrying the complete Prism 2.1 Windows motion polish, Android gesture navigation, and verified cross-platform OTA updater.

## [2.1.0] - 2026-12-29

### Added
- Quiet daily in-app OTA update checks in Settings with an optional HTTPS mirror, release notes, and resumable SHA-256 verified downloads.
- Windows incremental file-level delta updates with automatic fallback to the full installer, guarded exit, and boot-crash rollback; Android pre-install validation of package ID, version code, and signing certificate via scoped `FileProvider`.
- GitHub Actions CI (`ci.yml`) and tag-driven release pipeline (`release.yml`) publishing signed Windows/Android releases, file-level deltas, `release-manifest.json`, and `SHA256SUMS`.
- Android floating dock icons, horizontal dock drag-scrubbing, directional tab & detail page transitions, interactive swipe-back gestures, finger-following swipe-to-dismiss sheets (VoiceSheet and HistoryDrawer), and pull-to-sync on Today and Notes.

### Fixed
- Eliminated Windows sidebar navigation icon and label flicker by keeping nav elements mounted with stable keys and smooth selection/hover continuity.
- Refined desktop transition rhythm across workspace panes, keyboard command highlights, dialogs, narrow overlay sidebar, Today focus mode, and the Notes assistant pane while respecting reduced motion.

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
