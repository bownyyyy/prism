# Agent & Contributor Guide

This repository supports **solo long-term development** and **parallel multi-Agent execution** (e.g., Codex / Antigravity / Orca Git worktrees). Keep changes small, verifiable, and conflict-free.

## Non-Negotiable Rules

1. **Branch / Worktree Isolation**: Never do feature or refactor work directly on `main`. Always create a dedicated short-lived branch (`feat/<slug>`, `fix/<slug>`, `refactor/<slug>`, `chore/<slug>`) — in a separate Git worktree when working in parallel with other agents.
2. **Zero Secrets or Personal Data**: Never commit API keys, signing keystores (`.p12`/`.jks`/`.dpapi`), `.env`, `.secrets/`, server IPs/domains, or personal SQLite files. Always run `python scripts/check_secrets.py` before committing.
3. **Design System Discipline (`client/`)**:
   - Use `context.prism` tokens only — zero hardcoded `Color(0xFF...)` outside `prism_tokens.dart` and `prism_accents.dart`.
   - Keep `uses-material-design: false`, 92/5/3 restraint, and `MediaQuery.disableAnimationsOf(context)` support on every new animation.
   - Maintain `python client/tool/check_ui_glyphs.py` at `missing = 0`.
4. **Conventional Commits**: Use `feat(client): ...`, `fix(win): ...`, `feat(android): ...`, `feat(ota): ...`, `chore(ci): ...`, `docs: ...`. Keep each commit atomic and revertible.
5. **Context Handoff**: When finishing a task or handing off to another agent, leave the working tree clean (no untracked temp logs), update `CHANGELOG.md` under `[Unreleased]` for user-visible changes, and record exact verification commands + outcomes in the PR or handoff summary.

## Required Verification Gates Before Merging to `main`

```bash
# 1. Secret & hygiene guard
python scripts/check_secrets.py

# 2. Server tests (when server/ changed)
cd server && npm test

# 3. Client static & test gates (when client/ changed)
cd client
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
python tool/check_ui_glyphs.py
flutter test
dart test test/integration -r expanded
```
