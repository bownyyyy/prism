"""Re-test a trusted 1.3 distribution from its own ZIP in isolation on Windows."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

from release import check_paths, require

ROOT = Path(__file__).resolve().parents[1]


def docs(root, dist):
    shell = shutil.which('powershell.exe') or shutil.which('pwsh')
    require(shell, 'PowerShell is needed to parse the command examples')
    # Parse only. Do not execute deployment, install or other commands from the docs.
    parse = r"""
$ErrorActionPreference='Stop'
$reader=[IO.StreamReader]::new([Console]::OpenStandardInput(),[Text.Encoding]::UTF8)
$inputText=$reader.ReadToEnd()
$tokens=$null
$errors=$null
[void][System.Management.Automation.Language.Parser]::ParseInput($inputText,[ref]$tokens,[ref]$errors)
if ($errors.Count -gt 0){throw ($errors.Message -join [Environment]::NewLine)}
"""
    for name in ['docs/research/orca/frontend.md', 'generation/ASSISTANT-ACCEPTANCE.md',
                 'generation/NATIVE-UI-ACCEPTANCE.md']:
        source = root/name
        text = source.read_text(encoding='utf8')
        for path in re.findall(r'\]\(([^)]+)\)', text):
            if '://' in path or path.startswith('#'):
                continue
            path = path.split('#')[0]
            if path.startswith('dist/native/'):
                dest = dist/path.removeprefix('dist/native/')
                require(dest.resolve().is_relative_to(dist), path)
            else:
                dest = source.parent/path
                require(dest.resolve().is_relative_to(root), path)
            require(dest.exists(), 'Missing link '+path)
        fence = chr(96)*3
        blocks = re.findall('^'+fence+'powershell\n(.*?)^'+fence+'$', text, re.M | re.S)
        if name.endswith('ACCEPTANCE.md'):
            require(len(blocks) >= 4 and text.count(fence) == len(blocks)*2, 'Malformed code blocks')
        for block in blocks:
            subprocess.run([shell, '-NoProfile', '-NonInteractive', '-Command', parse],
                           input=block.encode('utf-8'), check=True, timeout=30)
        print('PASS', name, 'local links and', len(blocks), 'PowerShell examples')


def run(dist):
    require(sys.flags.optimize == 0, 'Do not disable Python assertions')
    require('PRISM_CODEX_BIN' in os.environ, 'Set PRISM_CODEX_BIN to the 0.180.0 executable')
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(('OPENAI_', 'PG', 'COMPOSE_', 'PRISM_', 'PYTHONPATH', 'PYTHONOPTIMIZE'))}
    env.update(PYTHONUTF8='1', PRISM_CODEX_BIN=os.environ['PRISM_CODEX_BIN'])
    with tempfile.TemporaryDirectory(prefix='prism-release-readback-') as tmp:
        root = Path(tmp).resolve()
        cwd = root/'generation'

        def test(script, *args, folder=cwd):
            subprocess.run([sys.executable, '-u', 'tests/'+script+'.py', *args],
                           cwd=folder, env=env, check=True, timeout=450)

        # Use the local verifier before executing any scripts in the trusted ZIP.
        test('verify-native', '--dist', str(dist), folder=ROOT)
        with zipfile.ZipFile(dist/'Prism-Source.zip') as source:
            check_paths(source.namelist())
            for name in source.namelist():
                require((root/name).resolve().is_relative_to(root), name)
            source.extractall(root)
        docs(root, dist)
        check = cwd/'evidence/assistant-next/tested-files.json'
        before = json.loads(check.read_bytes())
        test('check-runtime')
        after = json.loads(check.read_bytes())
        diff = sorted(k for k in before.keys() | after.keys() if before.get(k) != after.get(k))
        require(not diff, 'Changed runtime manifest '+str(diff))
        test('check-gallery')
        test('verify-native', '--dist', str(dist))
        print('PASS extracted source tests, gallery, distribution and all', len(before), 'source fingerprints')


if __name__ == '__main__':
    cli = argparse.ArgumentParser()
    cli.add_argument('--dist', type=Path, default=ROOT/'dist/native')
    run(cli.parse_args().dist.resolve())
