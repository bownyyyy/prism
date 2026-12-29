# Prism Cross-Platform OTA Update Architecture

Lightweight, verifiable, quiet-by-default in-app updates backed by **GitHub Releases** (`bownyyyy/prism`).

## 1. Release Manifest (`release-manifest.json`)

Every GitHub Release attaches a deterministic `release-manifest.json` alongside `SHA256SUMS` and platform binaries:

```json
{
  "schema": 1,
  "version": "2.1.0",
  "build": 20100,
  "channel": "stable",
  "publishedAt": "2026-12-29T12:00:00Z",
  "minSupportedBuild": 20000,
  "notes": "Markdown release notes extracted from CHANGELOG.md",
  "releaseUrl": "https://github.com/bownyyyy/prism/releases/tag/v2.1.0",
  "windows": {
    "installer": { "url": "...", "sha256": "...", "size": 20000000 },
    "portable": { "url": "...", "sha256": "...", "size": 24600000 },
    "delta": {
      "fromBuild": 20000,
      "url": "...",
      "sha256": "...",
      "size": 3200000,
      "targetFiles": { "prism_client.exe": "...", "data/app.so": "..." }
    }
  },
  "android": {
    "apk": {
      "url": "...",
      "sha256": "...",
      "size": 88000000,
      "applicationId": "app.prism.generation.nativeapp",
      "signerSha256": "5c1a87ec9f923a034933ff3fe5c1334e27832ff90be42290272210f244d5dc43"
    }
  }
}
```

- **HTTPS-only**: Manifest and asset URLs must be HTTPS (`github.com` / `objects.githubusercontent.com` / `release-assets.githubusercontent.com`, or an explicitly user-configured HTTPS mirror prefix in Settings).
- **Quiet check policy**: Optional background check at most once every 24 hours when online; zero blocking popups on startup. Available updates appear quietly in **Settings -> 关于与更新** with a subtle indicator dot.

## 2. Windows OTA Flow (Incremental Delta + Full Installer Fallback + Rollback)

1. **Selection**:
   - If `windows.delta.fromBuild == currentBuild` and the current install directory is writable (user-scope `%LOCALAPPDATA%\Programs\Prism-Next` or portable dir), download the compact **file-level delta ZIP** (only changed files — typically `data/app.so` + `prism_client.exe`, saving 75–85% bandwidth).
   - Otherwise (multi-version jump or delta failure), download the verified full **`Prism-Setup-x64.exe`** installer.
2. **Verification**:
   - Stream download to `<profileDir>/updates/staging/` with progress & cancel support.
   - Verify exact byte length and **SHA-256** before touching the install directory.
3. **Atomic Apply & Health-Checked Rollback**:
   - Flush all active drafts and cleanly close SQLCipher (never touching `<profileDir>/prism_v2.sqlite` or `vault.dpapi`).
   - For delta updates: a minimal standalone native updater helper (or PowerShell/C++ handoff spawned after app exit) backs up overwritten files into `<appDir>/.rollback/<prevBuild>/`, verifies every staged target file SHA-256, atomically swaps files, writes a `pending_boot_check` state marker, and relaunches `prism_client.exe`.
   - For full installer updates: launches `Prism-Setup-x64.exe /VERYSILENT /SUPPRESSMSGBOXES /CLOSEAPPLICATIONS /RESTARTAPPLICATIONS /NORESTART` (installer backs up previous metadata cleanly).
   - **Automatic Boot Recovery**: Once the new version finishes DB boot and renders its first interactive frame, it clears `pending_boot_check` and removes old rollback staging. If the new build fails to boot cleanly (crash before health confirmation), the recovery path restores `.rollback/<prevBuild>/` automatically on next launch without ever touching user data.

## 3. Android OTA Flow (Verified APK + Native Installer)

1. Download `Prism-Android.apk` into app-private `noBackupFilesDir/updates/` with real-time progress, HTTP resume (`Range` when supported), and cancelation.
2. Verify exact byte length and **SHA-256** digest.
3. Pre-validate via native `PackageManager.getPackageArchiveInfo` BEFORE launching the OS installer:
   - `packageName == "app.prism.generation.nativeapp"`
   - `longVersionCode > currentVersionCode`
   - Archive signing certificate SHA-256 matches the currently installed app's certificate (prevents signature-mismatch install errors or tampered builds).
4. Check `canRequestPackageInstalls()`:
   - If not granted, open `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` for this package and resume seamlessly on return.
   - Launch system installer via scoped `FileProvider` URI (`FLAG_GRANT_READ_URI_PERMISSION`).
5. Clean up downloaded APKs automatically once the new version boots or if the user cancels/clears update cache.

## 4. Security Boundaries

- Update engine never touches or transmits personal notes, drafts, device tokens, or SQLCipher keys.
- Any SHA-256 mismatch, downgrade attempt (`build <= currentBuild` unless explicit manual rollback), invalid host, or certificate mismatch aborts cleanly and deletes staged files.
