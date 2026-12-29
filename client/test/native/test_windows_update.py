"""Exercise the compiled runner, including self replacement and real boot checks.

Run after flutter build windows --debug. Only the runner and a synthetic app
payload are copied. Absence of SQLCipher makes each new boot stop before the
DB is opened or a healthy frame is signalled. No production profile is used.
"""
import ctypes
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import unittest
import uuid
import zipfile

CLIENT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(CLIENT / 'tool'))
import build_manifest

BUILD = int(re.search(r'(?m)^version: \S+\+(\d+)', (CLIENT / 'pubspec.yaml').read_text())[1])
EXE = CLIENT / 'build/windows/x64/runner/Debug/prism_client.exe'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def wait_for(condition):
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        if condition():
            return
        time.sleep(.05)
    raise AssertionError('Timed out waiting for detached Windows updater')


@unittest.skipUnless(sys.platform == 'win32', 'Windows-only native runner')
class WindowsUpdateTest(unittest.TestCase):
    def setUp(self):
        self.assertTrue(EXE.is_file(), 'Build the Windows debug runner first')
        self.temp = tempfile.TemporaryDirectory(prefix='Prism OTA ')
        self.root = Path(self.temp.name).resolve()
        self.qa = 'ota-' + uuid.uuid4().hex
        self.env = dict(os.environ, TEMP=str(self.root), TMP=str(self.root))
        self.profile = self.root / 'PrismNext-QA' / self.qa
        self.updates = self.profile / 'updates'
        self.staging = self.updates / 'staging'
        self.staging.mkdir(parents=True)
        self.app = self.root / 'Prism copy'
        (self.app / 'data').mkdir(parents=True)
        self.exe = self.app / EXE.name
        self.so = self.app / 'data/app.so'
        self.pending = self.updates / 'pending_update.json'
        self.backup = self.app / '.rollback' / str(BUILD)
        self.marker = self.updates / 'last_rollback.json'
        self.delta = self.staging / f'Prism-Windows-x64-delta-from-{BUILD}.zip'
        self.job = self.updates / 'apply.json'
        self.so.write_bytes(b'previous')
        shutil.copyfile(EXE, self.exe)
        self.secrets = {self.profile / name: os.urandom(64)
                        for name in ('prism_v2.sqlite', 'vault.dpapi', 'prism_v2.sqlite-wal')}
        for path, content in self.secrets.items():
            path.write_bytes(content)

    def tearDown(self):
        try:
            for path, content in self.secrets.items():
                self.assertEqual(path.read_bytes(), content)
        finally:
            # A headless relaunch may be finishing its intentionally failed boot.
            for retry in range(50):
                try:
                    self.temp.cleanup()
                    break
                except PermissionError:
                    if retry == 49:
                        raise
                    time.sleep(.05)

    def run_exe(self, exe, *args):
        return subprocess.run([exe, '--qa', self.qa, *args], env=self.env, cwd=self.root,
                              timeout=25, creationflags=subprocess.CREATE_NO_WINDOW).returncode

    def boot_exited(self):
        # Observing attempts=1 alone races the single-instance notification.
        kernel = ctypes.WinDLL('kernel32', use_last_error=True)
        kernel.OpenMutexW.restype = ctypes.c_void_p
        name = 'Local\\Prism.Generation.1.qa-' + self.qa + '.instance'
        handle = kernel.OpenMutexW(0x100000, False, name)
        if not handle:
            self.assertEqual(ctypes.get_last_error(), 2)  # ERROR_FILE_NOT_FOUND
            return True
        kernel.CloseHandle(ctypes.c_void_p(handle))
        return False

    def submit(self, action, base, target, **details):
        worker = self.updates / ('worker-' + uuid.uuid4().hex)
        worker.mkdir()
        binary = worker / EXE.name
        shutil.copyfile(self.exe, binary)
        with subprocess.Popen([sys.executable, '-c', 'pass']) as parent:
            parent.wait()
        self.job.write_text(json.dumps(dict(action=action, parentPid=parent.pid, appDir=str(self.app),
                                             fromBuild=base, toBuild=target, **details)), encoding='utf-8')
        return self.run_exe(binary, '--apply-update', self.job)

    def apply(self, files, *, bad_hash=False, symlink=False, outside=False, downgrade=False,
              corrupt_zip=False, extra=False):
        hashes = {name: sha(value) for name, value in files.items()}
        if bad_hash:
            hashes['data/app.so'] = '0' * 64
        target = BUILD if downgrade else BUILD + 1
        with zipfile.ZipFile(self.delta, 'w', zipfile.ZIP_DEFLATED) as archive:
            archive.writestr('delta-manifest.json', json.dumps(dict(
                schema=1, fromBuild=BUILD, toBuild=target, targetFiles=hashes)))
            for name, data in files.items():
                if symlink:
                    item = zipfile.ZipInfo(name)
                    item.create_system = 3
                    item.external_attr = (stat.S_IFLNK | 0o777) << 16
                    archive.writestr(item, data)
                else:
                    archive.writestr(name, data)
            if extra:
                archive.writestr('data/unlisted.txt', b'not listed')
        asset = self.delta
        if outside:
            asset = self.root / self.delta.name
            shutil.copyfile(self.delta, asset)
        return self.submit('delta', BUILD, target, package=str(asset),
                           sha256='0' * 64 if corrupt_zip else sha(asset.read_bytes()),
                           size=asset.stat().st_size, expectedTargetHashes=hashes)

    def test_production_builder_and_native_reader_interoperate(self):
        portable = self.root / build_manifest.PORTABLE
        with zipfile.ZipFile(portable, 'w') as archive:
            archive.write(self.exe, self.exe.name)
            archive.writestr('data/app.so', b'from-builder')
        current, _ = build_manifest.archive_hashes(portable)
        previous = {**current, 'data/app.so': sha(self.so.read_bytes())}
        patch = build_manifest.delta_zip(self.staging, portable, previous, current, BUILD, BUILD + 1)
        metadata = build_manifest.verify_delta(patch, current, BUILD + 1)
        self.assertEqual(self.submit('delta', BUILD, BUILD + 1, package=str(patch),
                                     sha256=build_manifest.sha(patch), size=patch.stat().st_size,
                                     expectedTargetHashes=metadata['targetFiles']), 0)
        wait_for(lambda: json.loads(self.pending.read_bytes())['attempts'] == 1)
        wait_for(self.boot_exited)
        self.assertEqual(self.so.read_bytes(), b'from-builder')
        self.assertFalse((self.backup / EXE.name).exists())

    def test_manual_rollback_checks_backup_digest_and_never_signals_a_crash(self):
        backup = self.app / '.rollback' / str(BUILD - 1)
        (backup / 'data').mkdir(parents=True)
        original = backup / 'data/app.so'
        original.write_bytes(b'tampered')
        marker = dict(fromBuild=BUILD - 1, toBuild=BUILD, appDir=str(self.app))
        active = backup.parent / 'active.json'
        active.write_text(json.dumps(marker))
        (backup / 'rollback.json').write_text(json.dumps(dict(
            **marker, originals={'data/app.so': sha(b'known-good')},
            targetFiles={'data/app.so': sha(self.so.read_bytes())})))
        self.assertNotEqual(self.submit('rollback', BUILD - 1, BUILD), 0)
        self.assertEqual(self.so.read_bytes(), b'previous')
        self.assertTrue(active.exists())
        original.write_bytes(b'known-good')
        self.assertEqual(self.submit('rollback', BUILD - 1, BUILD), 0)
        self.assertEqual(self.so.read_bytes(), b'known-good')
        self.assertFalse(active.exists())
        self.assertFalse(self.pending.exists())
        self.assertFalse(self.marker.exists())

    def test_self_swap_two_failed_boot_checks_restore_exe_data_and_remove_new_files(self):
        before = self.exe.read_bytes()
        # A PE overlay changes the executable bytes while preserving its entry point.
        after = before + b'QA replacement'
        self.assertEqual(self.apply({'prism_client.exe': after, 'data/app.so': b'next',
                                     'data/added.bin': b'new'}), 0)
        self.assertEqual(self.exe.read_bytes(), after)
        self.assertEqual(self.so.read_bytes(), b'next')
        self.assertEqual((self.backup / 'prism_client.exe').read_bytes(), before)
        self.assertEqual((self.backup / 'data/app.so').read_bytes(), b'previous')
        self.assertTrue((self.backup / 'rollback.json').is_file())
        wait_for(lambda: json.loads(self.pending.read_bytes())['attempts'] == 1)
        wait_for(self.boot_exited)
        self.assertEqual(self.run_exe(self.exe), 0)
        wait_for(lambda: self.marker.exists() and not self.pending.exists())
        self.assertEqual(self.exe.read_bytes(), before)
        self.assertEqual(self.so.read_bytes(), b'previous')
        self.assertFalse((self.app / 'data/added.bin').exists())
        self.assertEqual(json.loads(self.marker.read_bytes())['attempts'], 2)
        self.assertEqual(json.loads((self.updates / 'delta_failed.json').read_bytes())['toBuild'], BUILD + 1)

    def test_rejects_tamper_traversal_unlisted_link_and_downgrade_before_backup(self):
        for name, options in [
            ('data/app.so', {'bad_hash': True}), ('data/app.so', {'corrupt_zip': True}),
            ('data/app.so', {'symlink': True}), ('data/app.so', {'outside': True}),
            ('data/app.so', {'downgrade': True}), ('data/app.so', {'extra': True}),
            ('../escaped', {}), ('data/../escaped', {}), ('/absolute', {}), ('C:/absolute', {}),
            ('data/prism_v2.sqlite', {}), ('data/vault.dpapi', {}), ('data/test:alt', {}),
        ]:
            with self.subTest(name=name, options=options):
                self.assertNotEqual(self.apply({name: b'tampered'}, **options), 0)
                self.assertEqual(self.so.read_bytes(), b'previous')
                self.assertFalse(self.pending.exists())
                self.assertFalse((self.app / '.rollback').exists())
                self.assertFalse((self.root / 'escaped').exists())
                self.assertFalse((self.app / 'escaped').exists())

    def test_rollback_mid_apply_when_second_target_cannot_be_replaced(self):
        locked = self.app / 'data/locked.bin'
        locked.write_bytes(b'locked')
        with locked.open('rb'):
            self.assertNotEqual(self.apply({'data/app.so': b'changed', 'data/locked.bin': b'new'}), 0)
        self.assertEqual(self.so.read_bytes(), b'previous')
        self.assertEqual(locked.read_bytes(), b'locked')
        self.assertFalse(self.pending.exists())
        self.assertTrue((self.updates / 'delta_failed.json').exists())


if __name__ == '__main__':
    unittest.main(verbosity=2)
