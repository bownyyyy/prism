"""Rebuild a clean runtime test tree. No production connection or user profile data."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
REPORT = ROOT/'evidence/assistant-next'
REPORT.mkdir(parents=True, exist_ok=True)
env = {k: v for k, v in os.environ.items()
       if not k.startswith(('PRISM_', 'OPENAI_', 'PG', 'COMPOSE_'))}
env['PRISM_CODEX_BIN'] = os.environ['PRISM_CODEX_BIN']
env['NODE_NO_WARNINGS'] = '1'
npm = shutil.which('npm')


def run(folder, *command):
    done = subprocess.run(command, cwd=folder, env=env, timeout=180, capture_output=True)
    text = done.stdout.decode('utf-8').replace('\r\n', '\n')
    if done.returncode:
        print(text)
        print(done.stderr.decode('utf-8', 'replace'))
        done.check_returncode()
    return text


def save(name, text):
    (REPORT/name).write_text(text, encoding='utf-8', newline='\n')


with tempfile.TemporaryDirectory(prefix='prism-qa-') as temp:
    dest = Path(temp)
    for name in ('core', 'bot', 'app', 'bot-tests', 'tests', 'windows-native'):
        for item in (ROOT/name).rglob('*'):
            if not item.is_file() or item.suffix not in ('.js', '.mjs'):
                continue
            target = dest/item.relative_to(ROOT)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(item, target)
    for name in ('package.json', 'package-lock.json'):
        shutil.copyfile(ROOT/name, dest/name)
    manifest = {p.relative_to(dest).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in dest.rglob('*') if p.is_file()}
    version = run(dest, env['PRISM_CODEX_BIN'], '--version')
    if version.strip() != 'codex-cli 0.180.0':
        raise RuntimeError('Expected codex-cli 0.180.0, got '+version.strip())
    pre = run(dest, 'node', '--version') + version
    pre += run(dest, npm, 'ci', '--ignore-scripts', '--offline', '--no-audit', '--no-fund')
    log = run(dest, npm, 'test')
    if 'skipped 0' not in log or 'fail 0' not in log:
        raise RuntimeError('All tests including the pinned CLI must run')
    save('node.txt', pre+log)
    print('\n'.join(log.splitlines()[-8:]))
    for script, name in [('runtime-audit.mjs', 'runtime-audit.json'), ('recall-audit.mjs', 'recall-after.json'),
                         ('runtime-scale.mjs', 'scale-after.json'), ('runtime-long.mjs', 'long-after.json'),
                         ('backend-load.mjs', 'load.txt'),
                         ('../bot-tests/protocol.mjs', 'protocol.json')]:
        text = run(dest, 'node', '--expose-gc', str(dest/'tests'/script))
        if name.endswith('.json'):
            json.loads(text)
        save(name, text)
        print('PASS', name)
    for name, digest in manifest.items():
        if hashlib.sha256((ROOT/name).read_bytes()).hexdigest() != digest:
            raise RuntimeError('Changed during check: '+name)
    save('tested-files.json', json.dumps(manifest, sort_keys=True, indent=2)+'\n')
