"""Smoke-test release signing and audit without a production signing identity.

Run after building the unsigned prod APK. All test material and signed output
are confined to a temporary directory that is deleted after this process.
"""
import hashlib
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tool'))
import release_package as package


class AndroidPackageTest(unittest.TestCase):
    def test_sign_and_audit_disposable_copy(self):
        with tempfile.TemporaryDirectory(prefix='prism-apk-test-') as folder:
            root = Path(folder)
            tool = Path(os.environ['JAVA_HOME']) / 'bin' / package.executable('keytool')
            store = root / 'identity.p12'
            signing = dict(PRISM_STORE=str(store), PRISM_STORE_PASS=secrets.token_hex(24))
            common = ['-keystore', store, '-alias', 'qa', '-storetype', 'PKCS12',
                      '-storepass:env', 'PRISM_STORE_PASS']

            def keytool(*args):
                return subprocess.run([tool, *args, *common], check=True,
                                      env={**os.environ, **signing}, capture_output=True).stdout

            keytool('-genkeypair', '-keyalg', 'RSA', '-keysize', '2048', '-validity', '1',
                    '-dname', 'CN=Prism isolated packaging test')
            certificate = hashlib.sha256(keytool('-exportcert')).hexdigest()
            with patch.multiple(package, WORK=root, OUT=root, APK=root / 'test-signed.apk',
                                PREVIOUS=root / 'previous.apk'), patch.dict(
                                    os.environ, PRISM_EXPECTED_CERT_SHA256=certificate):
                package.sign_android(signing)
                audit = package.android_audit()
                self.assertEqual(audit['signer_sha256'], certificate)
                self.assertEqual(audit['versionCode'], package.VERSION_CODE)
                self.assertEqual(set(audit['sqlcipher']), set(package.ABIS))
                self.assertTrue(audit['zipalign_16k'])
                with patch.dict(os.environ, PRISM_EXPECTED_CERT_SHA256='a' * 64):
                    with self.assertRaisesRegex(RuntimeError, 'certificate mismatch'):
                        package.check_signer(package.APK)
                # When both native builds are available, verify the exact
                # assembled release without putting a QA APK in client/dist.
                if package.WIN.is_file() and package.SETUP.is_file() and os.name == 'nt':
                    dist = root / 'dist'
                    dist.mkdir()
                    for source in (package.WIN, package.SETUP):
                        shutil.copyfile(source, dist / source.name)
                    apk = dist / 'Prism-Android.apk'
                    shutil.copyfile(package.APK, apk)
                    with patch.multiple(package, DIST=dist, WIN=dist / package.WIN.name,
                                        SETUP=dist / package.SETUP.name, APK=apk, SUMS=dist / 'SHA256SUMS'):
                        package.build_manifest(dist)
                        package.audit()
                        self.assertEqual(len(package.SUMS.read_text().splitlines()), 4)


if __name__ == '__main__':
    unittest.main(verbosity=2)
