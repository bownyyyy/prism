## Summary

- What changed and why?

## Scope

- [ ] `client/` (Windows / Android)
- [ ] `server/`
- [ ] `docs/` / `.github/`

## Verification Checklist

- [ ] `python scripts/check_secrets.py` passed (0 secrets/PII)
- [ ] `flutter analyze` and `flutter test` passed (if client changed)
- [ ] `cd server && npm test` passed (if server changed)
- [ ] `CHANGELOG.md` updated under `[Unreleased]` (if user-visible)
- [ ] Visual/interactive check completed (for UI/animation changes)
