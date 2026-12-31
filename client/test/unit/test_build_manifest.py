"""Offline packaging contracts for both release jobs and the native reader."""
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tool'))
import build_manifest as ota
import release_package as pkg


class ManifestTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.spec = self.root / 'pubspec.yaml'
        self.changes = self.root / 'CHANGELOG.md'
        self.changes.write_text('## [Unreleased]\n\nfuture\n\n## [2.4.3] - 2026-12-29\n\n'
                                '### Added\n- 更快\n\n## [2.4.2] - 2026-12-28\n\nprevious\n',
                                encoding='utf-8')
        self.base = {'prism_client.exe': b'runner', 'data/app.so': b'before',
                     'data/icudtl.dat': b'unchanged'}
        self.target = {**self.base, 'data/app.so': b'after', 'data/new.txt': b'new'}
        self.old = self.stage('2.4.2', self.base)
        self.first = self.generate(self.old)
        self.previous = self.old / ota.RELEASE
        self.new = self.stage('2.4.3', self.target)

    def stage(self, version, files):
        dist = self.root / version
        dist.mkdir()
        major, minor, patch_number = map(int, version.split('.'))
        self.spec.write_text(f'version: {version}+{10000 * major + 100 * minor + patch_number}\n')
        (dist / ota.INSTALLER).write_bytes(b'MZsetup')
        (dist / ota.APK).write_bytes(b'APK')
        with zipfile.ZipFile(dist / ota.PORTABLE, 'w') as archive:
            for name, data in files.items():
                archive.writestr(name, data)
        return dist

    def generate(self, dist, **kwargs):
        return ota.build_manifest(dist, pubspec=self.spec, changelog=self.changes,
                                  published_at='2026-12-29T04:00:00+00:00', **kwargs)

    def sums(self, dist):
        actual = (dist / 'SHA256SUMS').read_text().splitlines()
        self.assertEqual(actual, [hashlib.sha256(item.read_bytes()).hexdigest() + '  ' + item.name
                                  for item in sorted(dist.iterdir(), key=lambda p: p.name)
                                  if item.name != 'SHA256SUMS'])

    def test_first_release_and_dynamic_version(self):
        self.assertNotIn('delta', self.first['windows'])
        self.assertEqual(self.first['version'], '2.4.2')
        self.assertEqual(self.first['build'], 20402)
        self.assertEqual(self.first['notes'], 'previous')
        self.assertEqual(self.first['android']['apk']['applicationId'], ota.APP_ID)
        self.assertEqual(self.first['windows']['portable']['size'], (self.old / ota.PORTABLE).stat().st_size)
        self.sums(self.old)

    @patch.dict(os.environ, PRISM_EXPECTED_CERT_SHA256='b' * 64)
    def test_upgrade_emits_only_changes_and_validates_prepared_artifacts(self):
        details = self.generate(self.new, previous_manifest=self.previous, windows_only=True)
        self.assertEqual(details['fromBuild'], 20402)
        delta = self.new / 'Prism-Windows-x64-delta-from-20402.zip'
        with zipfile.ZipFile(delta) as archive:
            self.assertEqual(set(archive.namelist()), {'delta-manifest.json', 'data/app.so', 'data/new.txt'})
            self.assertEqual(archive.read('data/app.so'), b'after')
            metadata = json.loads(archive.read('delta-manifest.json'))
            self.assertEqual(metadata, dict(schema=1, toBuild=20403, **details))
        before = ota.sha(delta)
        notes_file = self.root / 'notes.md'
        release = self.generate(self.new, reuse_delta=True, notes_file=notes_file)
        self.assertEqual(release['notes'], '### Added\n- 更快')
        self.assertEqual(notes_file.read_text(encoding='utf-8').strip(), release['notes'])
        self.assertEqual(release['windows']['delta']['sha256'], before)
        self.assertEqual(release['android']['apk']['signerSha256'], 'b' * 64)
        self.assertEqual(json.loads((self.new / ota.RELEASE).read_bytes()), release)
        self.assertEqual(self.generate(self.new, previous_manifest=self.previous,
                                       previous_zip=self.old / ota.PORTABLE), release)
        self.sums(self.new)
        with zipfile.ZipFile(delta, 'a') as archive:
            archive.writestr('data/unexpected', b'tampered')
        with self.assertRaises(ValueError):
            self.generate(self.new, reuse_delta=True)

    def test_legacy_previous_zip_or_hashes_and_prerelease(self):
        previous = self.first
        hashes = self.root / 'files.json'
        hashes.write_text(json.dumps(previous['windows'].pop('files')))
        self.previous.write_text(json.dumps(previous))
        for source in [{'previous_zip': self.old / ota.PORTABLE}, {'previous_hashes': hashes}]:
            data = self.generate(self.new, previous_manifest=self.previous, tag='v2.4.3-beta.1', **source)
            self.assertEqual(data['channel'], 'beta')
            self.assertIn('v2.4.3-beta.1/', data['windows']['delta']['url'])
        (self.old / ota.PORTABLE).write_bytes(b'corrupt')
        with self.assertRaises(ValueError):
            self.generate(self.new, previous_manifest=self.previous, previous_zip=self.old / ota.PORTABLE)

    def test_refuses_bad_version_regressions_and_unsafe_paths(self):
        with self.assertRaises(ValueError):
            self.generate(self.new, tag='v2.4.4')
        self.generate(self.new)
        with self.assertRaises(ValueError):
            self.generate(self.new, previous_manifest=self.new / ota.RELEASE)
        for name in ('../escape', '/file', 'data/vault.dpapi', 'data/CON', 'data/item:alternate',
                     'data/prism_v2.sqlite', 'data/x/../y', 'data/other\\file', 'other.exe'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                ota.validate_files({name: 'a' * 64})
        self.spec.write_text('version: 2.4.3+2')
        with self.assertRaises(ValueError):
            ota.version_info(self.spec)

    def test_release_package_check_files_allows_androidx_sqlite_metadata_and_blocks_databases(self):
        allowed = [
            'META-INF/androidx.sqlite_sqlite.version',
            'META-INF/androidx.sqlite_sqlite-framework.version',
            'lib/arm64-v8a/libsqlcipher.so',
            'classes.dex',
        ]
        self.assertEqual(pkg.check_files(allowed), allowed)
        for forbidden in (
            'prism_v2.sqlite',
            'data/prism_v2.sqlite-wal',
            'data/prism_v2.sqlite-shm',
            'data/prism_v2.sqlite-journal',
            'data/prism_v2.sqlite3',
            'data/prism_v2.sqlite3-wal',
            'data/app.db',
            'data/app.db-wal',
            'node.exe',
            'WebView2Loader.dll',
            'keys/release.p12',
            '.env',
            'vault.dpapi',
            'signing.key',
        ):
            with self.subTest(forbidden=forbidden), self.assertRaisesRegex(RuntimeError, 'Non-distributable file'):
                pkg.check_files([forbidden])


if __name__ == '__main__':
    unittest.main(verbosity=2)
