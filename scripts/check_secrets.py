"""Pre-commit and CI guard against accidental secrets, signing material, or private infra leaks."""
from __future__ import annotations

import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]

SKIP_DIRS = {
    '.git', 'node_modules', '.dart_tool', 'build', 'dist', '.gradle',
    '__pycache__', 'ephemeral',
}

FORBIDDEN_EXTS = {
    '.p12', '.pfx', '.jks', '.keystore', '.dpapi', '.pem', '.key',
    '.sqlite', '.db', '.prismbak',
}

FORBIDDEN_NAMES = {
    '.env', 'local.properties', 'key.properties', 'id_rsa', 'id_ed25519',
}

PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ('private-key-header', re.compile(r'-----BEGIN (?:RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----')),
    ('github-token', re.compile(r'\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}\b')),
    ('openai-key', re.compile(r'\bsk-[A-Za-z0-9]{24,}\b')),
    ('xfyun-hardcoded-auth', re.compile(r'authorization=YXBpX2tleT0[A-Za-z0-9+/=]{16,}')),
    ('bearer-jwt-or-secret', re.compile(r'Authorization:\s*Bearer\s+[A-Za-z0-9._-]{32,}')),
]

TEXT_EXTS = {
    '.dart', '.mjs', '.js', '.ts', '.py', '.ps1', '.sh', '.kt', '.java',
    '.cpp', '.cc', '.h', '.hpp', '.cmake', '.txt', '.md', '.yml', '.yaml',
    '.json', '.xml', '.html', '.css', '.iss', '.gradle', '.kts', '.properties',
    '.gitignore', '.dockerignore', '',
}


def candidate_files() -> list[pathlib.Path]:
    if (ROOT / '.git').exists():
        proc = subprocess.run(
            ['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard'],
            cwd=ROOT,
            capture_output=True,
            check=True,
        )
        items = [x.decode('utf8') for x in proc.stdout.split(b'\x00') if x]
        return [ROOT / item for item in items if (ROOT / item).is_file()]
    out: list[pathlib.Path] = []
    for p in ROOT.rglob('*'):
        rel = p.relative_to(ROOT)
        if any(part in SKIP_DIRS for part in rel.parts) or p.is_dir():
            continue
        out.append(p)
    return out


def main() -> int:
    hits: list[str] = []
    self_path = pathlib.Path(__file__).resolve()
    files = candidate_files()
    for p in files:
        rel = p.relative_to(ROOT)
        if p.resolve() == self_path:
            continue
        if p.name in FORBIDDEN_NAMES or p.suffix.lower() in FORBIDDEN_EXTS:
            hits.append(f'FORBIDDEN_FILE: {rel.as_posix()}')
            continue
        if p.suffix.lower() not in TEXT_EXTS and p.name not in {'Dockerfile', 'CMakeLists.txt'}:
            continue
        if p.stat().st_size > 2 * 1024 * 1024:
            continue
        try:
            text = p.read_text('utf8')
        except UnicodeDecodeError:
            continue
        for label, rx in PATTERNS:
            for m in rx.finditer(text):
                line = text.count('\n', 0, m.start()) + 1
                hits.append(f'{label}: {rel.as_posix()}:{line}')
    if hits:
        print('SECRET/PII GUARD FAILED:')
        for h in hits:
            print('  -', h)
        return 1
    print(f'PASS scripts/check_secrets.py ({len(files)} files scanned, 0 forbidden files, 0 secret/PII matches)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
