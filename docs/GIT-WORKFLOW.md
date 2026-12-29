# Git Workflow & Version Management

Designed for **single-owner long-term maintenance + parallel multi-Agent collaboration** without enterprise ceremony.

## 1. Branch Strategy (Trunk-Based with Worktrees)

- **`main`**: Always green, always releasable. Protected against direct messy experimentation; every merge passes CI (`ci.yml`).
- **Short-lived task branches**:
  - `feat/<topic>` — new user-facing features (e.g., `feat/ota-updater`, `feat/mobile-gestures`)
  - `fix/<topic>` — bug fixes (e.g., `fix/sidebar-icon-flicker`)
  - `refactor/<topic>` — internal cleanup with no behavior change
  - `chore/<topic>` — CI, tooling, dependency updates
  - `release/vX.Y.Z` (optional) — only when stabilizing a release candidate while `main` continues moving.
- **Parallel Multi-Agent Collaboration**:
  - Each Agent works in its own **Git worktree** (`git worktree add ../prism-wt-<slug> -b feat/<slug> main`, or Orca `--worktree new-child`).
  - Partition tasks by vertical ownership (e.g., UI shell vs. OTA engine vs. server) to avoid editing the same files concurrently.
  - Rebase short branches onto `main` before merging (`git fetch && git rebase origin/main`), squash noisy WIP commits into clean logical commits, and delete merged worktrees immediately.
  - Protect unfinished work via explicit WIP branch push (`wip/<topic>`) rather than unnamed stashes that other agents cannot inspect.

## 2. Versioning & Tags (Single Source of Truth)

- **Format**: Semantic Versioning `MAJOR.MINOR.PATCH+BUILD` in `client/pubspec.yaml` (and mirrored in `server/package.json` on server protocol/feature bumps).
- **Build Number Formula**: `BUILD = MAJOR * 10000 + MINOR * 100 + PATCH` (e.g., `2.0.0+20000`, `2.1.0+20100`, `2.1.3+20103`). Android `versionCode` and OTA monotonicity checks rely strictly on `BUILD`.
- **Pre-releases**: `v2.1.0-beta.1` (GitHub Release marked `prerelease: true`, `channel: "beta"`).
- **Stable Releases**: Annotated tag `v2.1.0` on `main` (GitHub Release `channel: "stable"`).

## 3. Commit Discipline

Follow concise Conventional Commits:

```text
<type>(<scope>): <imperative summary>
```

Types: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `chore`, `ci`.
Scopes: `client`, `win`, `android`, `ota`, `voice`, `server`, `ci`.

## 4. Release & Rollback Runbook

### Cutting a Release
1. Verify `main` is green in GitHub Actions (`ci.yml`).
2. Run `pwsh scripts/release.ps1 -Version 2.1.0` (or bump `client/pubspec.yaml`, move `[Unreleased]` entries in `CHANGELOG.md` under `## [2.1.0] - YYYY-MM-DD`, commit `chore(release): v2.1.0`, create annotated tag `v2.1.0`).
3. Push commit and tag: `git push origin main --follow-tags`.
4. GitHub Actions (`release.yml`) automatically:
   - runs all backend, Flutter, and Gradle tests,
   - builds Windows x64 Release (Inno Setup installer + portable ZIP + incremental delta patch from previous stable release),
   - builds signed Android `prodRelease` APK (using encrypted GitHub Secrets matching the existing install certificate),
   - audits artifact purity (0 `node.exe`, 0 WebView, 0 local speech, 6 TTFs, 3 SQLCipher ABIs),
   - generates `SHA256SUMS` and `release-manifest.json`, and publishes the GitHub Release.

### Rolling Back
- **Code rollback**: `git revert <commit>` on `main` (never force-push `main`).
- **Release rollback**: Mark a bad GitHub Release as draft/prerelease or cut a patch tag (`v2.1.1`) reverting the offending commit; Windows clients also retain automatic local `.rollback/<prevBuild>/` recovery if a newly applied update fails boot health verification.

## 5. Local Workspace Hygiene

- Keep all secrets outside Git (Windows DPAPI, Android Keystore, GitHub Actions Encrypted Secrets, Oracle `/opt/prism/.secrets/`).
- Run `python scripts/check_secrets.py` before pushing; CI blocks any PR/push that introduces credentials, keystores, private endpoints, or local databases.
