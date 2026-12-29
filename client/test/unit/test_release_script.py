"""Exercise the release script against a disposable offline repository."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[3]


class ReleaseScriptTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for name in ('scripts/release.ps1', 'scripts/check_secrets.py', 'client/pubspec.yaml',
                     'server/package.json', 'CHANGELOG.md', 'client/lib/core/constants.dart'):
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / name, target)
        self.git('init', '-b', 'main')
        self.git('config', 'user.name', 'Release Test')
        self.git('config', 'user.email', 'test@example.invalid')
        self.git('config', 'commit.gpgsign', 'false')
        self.git('config', 'tag.gpgsign', 'false')
        self.git('add', '.')
        self.git('commit', '-m', 'fixture')
        value = (self.root / 'client/pubspec.yaml').read_text()
        major = int(re.search(r'(?m)^version: (\d+)\.', value)[1]) + 1
        self.version = f'{major}.1.3'
        self.build = major * 10000 + 103

    def git(self, *args):
        return subprocess.run(['git', *args], cwd=self.root, capture_output=True, check=True,
                              encoding='utf-8').stdout.strip()

    def release(self, *args, good=True):
        proc = subprocess.run(['pwsh', '-NoProfile', '-File', 'scripts/release.ps1', *args],
                              cwd=self.root, capture_output=True, encoding='utf-8', errors='replace')
        self.assertEqual(proc.returncode == 0, good, proc.stdout + proc.stderr)
        return proc.stdout

    def test_dry_run_and_annotated_release(self):
        initial = self.git('rev-parse', 'HEAD')
        dry_run = self.release('-Version', self.version, '-DryRun')
        self.assertIn('git push origin main --follow-tags', dry_run)
        self.assertEqual(self.git('status', '--porcelain'), '')
        self.assertEqual(self.git('tag', '--list'), '')
        self.assertEqual(self.git('rev-parse', 'HEAD'), initial)
        self.release('-Version', self.version)
        self.assertEqual(self.git('status', '--porcelain'), '')
        self.assertEqual(self.git('log', '-1', '--format=%s'), f'chore(release): v{self.version}')
        self.assertEqual(self.git('cat-file', '-t', f'v{self.version}'), 'tag')
        self.assertIn(f'version: {self.version}+{self.build}',
                      (self.root / 'client/pubspec.yaml').read_text())
        constants = (self.root / 'client/lib/core/constants.dart').read_text()
        self.assertIn(f"version = '{self.version}'", constants)
        self.assertIn(f'build = {self.build}', constants)
        self.assertIn(f'"version": "{self.version}"', (self.root / 'server/package.json').read_text())
        notes = (self.root / 'CHANGELOG.md').read_text(encoding='utf-8')
        self.assertIn(f'## [Unreleased]\n\n## [{self.version}] - ', notes)
        self.release('-Version', self.version, good=False)

    def test_bad_versions_and_dirty_checkouts_are_rejected(self):
        for version in ['invalid', '1.2.100', '2.01.0', '0.0.1']:
            self.release('-Version', version, good=False)
        (self.root / 'local.txt').write_text('unfinished')
        self.release('-Version', self.version, good=False)
        self.assertEqual(self.git('status', '--porcelain'), '?? local.txt')
        self.assertEqual(self.git('tag', '--list'), '')


if __name__ == '__main__':
    unittest.main(verbosity=2)
