"""A closed release manifest shared by Inno, the portable ZIP and the audit.

Run tool/build_release.ps1 from the client workspace. All writes stay in the
client. Signing reuses an existing development identity, never creates one.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import tempfile
import time
import zipfile

import check_sqlcipher as cipher
from build_manifest import APP_ID, build_manifest, expected_signer, verify_delta, version_info

ROOT = Path(__file__).resolve().parents[1]
RELEASE = ROOT / 'build/windows/x64/runner/Release'
WORK = ROOT / 'build/release/packaging'
DIST = ROOT / 'dist'
STAGE = WORK / 'stage'
OUT = ROOT / 'verification/phase6'
ISS = ROOT / 'packaging/windows/setup.iss'
MANIFEST = OUT / 'windows-files.iss'
VERSION_NAME, VERSION_CODE = version_info()
PROGRAM_FILES = Path(os.environ.get('ProgramFiles(x86)', '.'))
ISCC = Path(os.environ.get('PRISM_ISCC') or shutil.which('ISCC') or PROGRAM_FILES / 'Inno Setup 6/ISCC.exe')
WIN = DIST / 'Prism-Windows-x64.zip'
SETUP = DIST / 'Prism-Setup-x64.exe'
APK = DIST / 'Prism-Android.apk'
SUMS = DIST / 'SHA256SUMS'
PREVIOUS = Path(os.environ.get('PRISM_PREVIOUS_APK') or ROOT.parent / 'dist/native/Prism-Android.apk')
TTFS = (
    'Gelasio-Italic.ttf',
    'NotoSerifSC-Medium.ttf', 'NotoSerifSC-SemiBold.ttf',
    'NotoSansSC-Regular.ttf', 'NotoSansSC-Medium.ttf', 'NotoSansSC-SemiBold.ttf',
)
OFLS = ('noto-sans-sc-OFL.txt', 'noto-serif-sc-OFL.txt', 'OFL-gelasio.txt')
ASSETS = (
    *('assets/fonts/' + name for name in TTFS),
    *('assets/fonts/LICENSES/' + name for name in OFLS),
    'assets/native_licenses/OpenSSL-3.6.3.txt',
    'assets/native_licenses/SQLCipher-4.18.0.txt',
    'assets/icons/prism.svg',
)
RUNTIME = ('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')
WIN_FILES = (
    'prism_client.exe', 'flutter_windows.dll', 'desktop_drop_plugin.dll',
    'url_launcher_windows_plugin.dll', 'sqlcipher.dll', 'data/app.so', 'data/icudtl.dat',
    *('data/flutter_assets/' + name for name in (
        'AssetManifest.bin', 'FontManifest.json', 'NativeAssetsManifest.json', 'NOTICES.Z',
        'shaders/ink_sparkle.frag', 'shaders/stretch_effect.frag', *ASSETS,
    )),
    *RUNTIME,
)
ABIS = ('arm64-v8a', 'armeabi-v7a', 'x86_64')


def require(value, message):
    if not value:
        raise RuntimeError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def sha(path):
    return digest(path.read_bytes())


def write(name, data):
    (OUT / name).write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n', encoding='utf8')


def safe(path, root):
    require(path.resolve().is_relative_to(root.resolve()) and path.resolve() != root.resolve(),
            'Unexpected output path')
    return path


def version_sort_key(name):
    return (bool(re.fullmatch(r'\d+(?:\.\d+)*', name)),
            tuple(int(part) for part in re.findall(r'\d+', name)))


def source_map():
    if os.environ.get('PRISM_REDIST'):
        crt = Path(os.environ['PRISM_REDIST'])
    else:
        vswhere = PROGRAM_FILES / 'Microsoft Visual Studio/Installer/vswhere.exe'
        home = run([vswhere, '-latest', '-products', '*', '-requires',
                    'Microsoft.VisualStudio.Component.VC.Tools.x86.x64', '-property', 'installationPath']).strip()
        require(home, 'Visual Studio C++ tools missing. Set PRISM_REDIST.')
        candidates = [p for p in (Path(home) / 'VC/Redist/MSVC').glob('*/x64/Microsoft.VC*.CRT')
                      if all((p / name).is_file() for name in RUNTIME)]
        require(candidates, 'Missing x64 CRT. Set PRISM_REDIST.')
        crt = max(candidates, key=lambda path: version_sort_key(path.parents[1].name))
    return {name: (crt if name in RUNTIME else RELEASE) / name for name in WIN_FILES}


def android_tools():
    sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
    require(sdk, 'Set ANDROID_HOME or ANDROID_SDK_ROOT')
    candidates = [p for p in (Path(sdk) / 'build-tools').glob('*')
                  if re.fullmatch(r'\d+\.\d+\.\d+', p.name)
                  and (p / 'lib/apksigner.jar').is_file()
                  and (p / executable('zipalign')).is_file()
                  and (p / executable('aapt')).is_file()]
    require(candidates, 'Missing Android build tools')
    return max(candidates, key=lambda path: tuple(map(int, path.name.split('.'))))


def executable(name):
    return name + ('.exe' if os.name == 'nt' else '')


def apksigner():
    java = (Path(os.environ['JAVA_HOME']) / 'bin' / executable('java')
            if os.environ.get('JAVA_HOME') else 'java')
    return [java, '-jar', android_tools() / 'lib/apksigner.jar']


def check_signer(apk):
    certificate = signer(apk)
    require(certificate == expected_signer(), 'APK signing certificate mismatch')
    if PREVIOUS.is_file():
        require(certificate == signer(PREVIOUS), 'Signer differs from installed generation')
    return certificate


def check_files(files):
    names = list(files)
    require(len(names) == len(set(names)), 'Duplicate archive entry')
    for name in names:
        path = PurePosixPath(name)
        require(not path.is_absolute() and '..' not in path.parts and '\\' not in name
                and ':' not in name and '*' not in name and '?' not in name, 'Unsafe path')
        require(not re.search(r'(?i)(?:^|/)node\.exe|webview2|\.sqlite3?(?:$|-)|\.db(?:$|-)|\.p12$|'
                              r'\.jks$|\.keystore$|\.dpapi$|\.pem$|\.log$|\.pdb$|\.env$|\.key$', name),
                'Non-distributable file: ' + name)
    return names


def manifest_bytes():
    lines = ['; Generated by tool/release_package.py from the verified allow-list.']
    for relative in WIN_FILES:
        path = Path(relative)
        directory = '' if path.parent == Path('.') else '\\' + str(path.parent)
        lines.append('Source: "{#Stage}\\' + str(path) + '"; DestDir: "{app}' + directory +
                     '"; Flags: ignoreversion')
    return ('\n'.join(lines) + '\n').encode('utf-8-sig')


def build_windows():
    source = source_map()
    check_files(source)
    require(len(source) == len(WIN_FILES), 'Repeated release input')
    require({p.relative_to(RELEASE).as_posix() for p in RELEASE.rglob('*') if p.is_file()}
            <= (set(WIN_FILES) | {'native_assets.json'}), 'Unexpected Windows build output, inspect before releasing')
    cipher.verify_windows(RELEASE / 'sqlcipher.dll')
    require(sha(RELEASE / 'sqlcipher.dll') == cipher.manifest()[1]['sqlcipher.x64.windows.dll'],
            'Windows SQLCipher differs from the locked package')
    for path in ASSETS:
        require(sha(ROOT / path) == sha(RELEASE / 'data/flutter_assets' / path), 'Asset mismatch')
    stage = safe(STAGE, WORK)
    stage.mkdir(exist_ok=True, parents=True)
    for name, path in source.items():
        require(path.is_file() and path.stat().st_size > 0 and not path.is_symlink(), 'Missing required ' + name)
        target = safe(stage / name, stage)
        target.parent.mkdir(exist_ok=True, parents=True)
        shutil.copyfile(path, target)
        require(sha(target) == sha(path), 'Staging copy mismatch')
    require({p.relative_to(stage).as_posix() for p in stage.rglob('*') if p.is_file()} == set(source),
            'Unlisted staging files')
    MANIFEST.write_bytes(manifest_bytes())
    with zipfile.ZipFile(WORK / WIN.name, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name in source:
            archive.write(stage / name, name)
    # Generate the versioned Inno input in the build directory, leaving the
    # checked-in installer template and the closed file list untouched.
    template = ISS.read_text(encoding='utf-8-sig')
    for key, value in [('AppVersion', VERSION_NAME), ('VersionInfoVersion', VERSION_NAME + '.0'),
                       ('SetupIconFile', str(ROOT / 'windows/runner/resources/app_icon.ico'))]:
        template, count = re.subn('(?m)^' + key + '=.*$', lambda _: key + '=' + value, template)
        require(count == 1, 'Missing Inno field ' + key)
    template = template.replace('[Run]', '[Run]\nFilename: "{app}\\prism_client.exe"; '
                                'Flags: nowait skipifnotsilent; Check: IsUpdate')
    template += "\nfunction IsUpdate: Boolean;\nbegin\n  Result := not IsQa and " \
                "(ExpandConstant('{param:PRISMUPDATE|0}') = '1');\nend;\n"
    generated = WORK / 'setup.iss'
    generated.write_text(template, encoding='utf-8-sig')
    subprocess.run([str(ISCC), '/Qp', '/DStage=' + str(stage), '/DManifest=' + str(MANIFEST),
                    '/DOutput=' + str(WORK), str(generated)], check=True, cwd=ROOT)
    for path in (WIN, SETUP):
        (WORK / path.name).replace(path)


def run(args, env=None):
    proc = subprocess.run(list(map(str, args)), cwd=ROOT, env=env,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if proc.returncode:
        # Do not echo arguments, signing material or subcommand output on errors.
        raise RuntimeError('Release tool failed: ' + Path(args[0]).name + ', code ' + str(proc.returncode))
    return proc.stdout.decode('utf8', 'replace')


def signer(apk):
    info = run([*apksigner(), 'verify', '--verbose', '--print-certs', apk])
    fingerprints = re.findall(r'certificate SHA-256 digest: ([0-9a-f]{64})', info)
    require(len(fingerprints) == 1, 'Invalid or ambiguous package signing identity')
    require(re.search(r'Verified using v[23] scheme .*: true', info), 'Missing modern APK signature')
    return fingerprints[0]


def sign_android(overrides):
    folder = ROOT / 'build/app/outputs/apk/prod/release'
    meta = json.loads((folder / 'output-metadata.json').read_text(encoding='utf8'))
    require(meta['applicationId'] == APP_ID and meta['variantName'] == 'prodRelease', 'Not a production APK')
    element, = meta['elements']
    require(element['versionCode'] == VERSION_CODE and element['versionName'] == VERSION_NAME,
            'Invalid release version')
    unsigned = safe(folder / element['outputFile'], folder)
    signed = WORK / APK.name
    env = {**os.environ, **overrides}
    if not (env.get('PRISM_STORE') and env.get('PRISM_STORE_PASS')):
        require(not env.get('PRISM_STORE') and not env.get('PRISM_STORE_PASS'), 'Incomplete signing override')
        require(os.name == 'nt', 'Set PRISM_STORE and PRISM_STORE_PASS to sign the release')
        import win32crypt
        home = ROOT.parent / 'android/.signing'
        env['PRISM_STORE'] = str(home / 'generation.p12')
        envelope = (home / 'pass.dpapi').read_bytes()
        env['PRISM_STORE_PASS'] = win32crypt.CryptUnprotectData(envelope, None, None, None, 1)[1].decode()
    try:
        require(Path(env['PRISM_STORE']).is_file(), 'Original PKCS12 signing identity is required')
        # Java runs apksigner.jar directly so no intervening command interpreter
        # can expand special characters from a path or a credential.
        run([*apksigner(), 'sign',
             '--ks', env['PRISM_STORE'], '--ks-type', 'PKCS12',
             '--ks-pass', 'env:PRISM_STORE_PASS', '--key-pass', 'env:PRISM_STORE_PASS',
             '--v4-signing-enabled', 'false', '--out', signed, unsigned], env=env)
    finally:
        env.pop('PRISM_STORE_PASS', None)
    check_signer(signed)
    signed.replace(APK)


def windows_audit():
    sources = source_map()
    require(MANIFEST.read_bytes() == manifest_bytes(), 'Inno manifest changed')
    script = ISS.read_text(encoding='utf-8-sig')
    files_section = script.split('[Files]', 1)[1].split('[Icons]', 1)[0].strip()
    require(files_section == '#include Manifest' and '*' not in MANIFEST.read_text(encoding='utf-8-sig'),
            'Inno file list is not closed')
    require(SETUP.read_bytes()[:2] == b'MZ', 'Invalid installer')
    with zipfile.ZipFile(WIN) as archive:
        names = check_files(archive.namelist())
        require(set(names) == set(sources), 'Archive differs from release allow-list')
        require(not archive.testzip(), 'Bad archive CRC')
        hashes = {name: digest(archive.read(name)) for name in names}
        for name in names:
            require(hashes[name] == sha(sources[name]), 'Release bytes mismatch')
            if STAGE.exists():
                require(hashes[name] == sha(STAGE / name), 'Staging bytes mismatch')
        native_assets = archive.read('data/flutter_assets/NativeAssetsManifest.json')
        require(b'"sqlcipher.dll"' in native_assets and b':\\\\' not in native_assets,
                'Invalid native asset locator')
        fonts = [name for name in names if name.endswith('.ttf')]
        require(len(fonts) == 6 and len([name for name in names if 'OFL' in name]) == 3,
                'Incomplete typography')
        require(all(b'privateCanary5716' not in archive.read(n) for n in ('prism_client.exe', 'data/app.so')),
                'QA fixture in release')
        for entry in ('data/app.so', 'prism_client.exe'):
            binary = archive.read(entry)
            require(not any(x in binary for x in (b'voice.startDictation', b'voice.startSpeech',
                    b'voice.cancel', b'WebView2Loader.dll', b'authorization=YXBpX2tleT0')), 'Unexpected release content')
        require(b'waveInOpen' in archive.read('prism_client.exe'), 'PCM input missing')
        return dict(files=len(names), extracted_bytes=sum(i.file_size for i in archive.infolist()),
                    zip_bytes=WIN.stat().st_size, installer_bytes=SETUP.stat().st_size,
                    inno_sources=len(names), inno_wildcards=0, webview2=0, node=0, sqlite=0,
                    sqlcipher=True, fonts=6, ofl=3, release_sha256=hashes)


def android_audit():
    signature = check_signer(APK)
    sdk = android_tools()
    run([sdk / executable('zipalign'), '-c', '-P', '16', '4', APK])
    badging = run([sdk / executable('aapt'), 'dump', 'badging', APK])
    manifest = run([sdk / executable('aapt'), 'dump', 'xmltree', APK, 'AndroidManifest.xml'])
    pkg = re.search(r"package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'", badging)
    require(pkg and pkg[1] == APP_ID and int(pkg[2]) == VERSION_CODE and pkg[3] == VERSION_NAME,
            'Invalid package metadata')
    require("sdkVersion:'26'" in badging and 'application-debuggable' not in badging, 'Invalid release flags')
    require(re.search(r'android:allowBackup[^\n]*\(type 0x12\)0x0\s', manifest),
            'Backup must be explicitly disabled')
    for label in ['android.permission.' + p for p in ('INTERNET', 'RECORD_AUDIO', 'RECEIVE_BOOT_COMPLETED',
                  'POST_NOTIFICATIONS', 'SCHEDULE_EXACT_ALARM', 'REQUEST_INSTALL_PACKAGES')] + [
                  APP_ID + '.updateprovider', '.AgendaWidgetProvider', '.ReminderReceiver',
                  'android.intent.action.SEND', 'android.intent.action.BOOT_COMPLETED', 'text/plain', 'image/*']:
        require(label in manifest, 'Missing Android manifest contract: ' + label)
    banned = (b'Landroid/webkit/WebView;', b'android.webkit.WebView', b'Landroid/webkit/WebView$')
    banned += (b'android/speech/', b'android.speech.', b'SpeechRecognizer', b'RecognizerIntent',
               b'SpeechBridge', b'FixtureRecognitionService', b'voice.startSpeech')
    require(not any(x in manifest.encode() for x in banned), 'Embedded browser or local recognition')
    require('FixtureActivity' not in manifest and '.qa.inbox' not in manifest, 'QA components in release')
    version, hashes = cipher.manifest()
    with zipfile.ZipFile(APK) as archive:
        names = check_files(archive.namelist())
        require(not archive.testzip(), 'Invalid APK CRC')
        dex = [n for n in names if re.fullmatch(r'classes\d*\.dex', n)]
        require(dex, 'Missing classes')
        for path in dex:
            data = archive.read(path)
            require(not any(needle in data for needle in (*banned, b'fixture_failed=', b'LegacyWriter',
                                                          b'FixtureActivity', b'privateCanary5716')),
                    'Embedded WebView or QA code')
        for path in ASSETS:
            require(archive.read('assets/flutter_assets/' + path) == (ROOT / path).read_bytes(),
                    'Android asset changed')
        require(len([n for n in names if n.endswith('.ttf')]) == 6, 'Unexpected font count')
        require(len([n for n in names if n.endswith('.txt') and 'OFL' in n]) == 3, 'Unexpected OFL count')
        libs = [n for n in names if n.startswith('lib/')]
        require(set(libs) == {'lib/' + abi + '/' + lib for abi in ABIS
                           for lib in ('libsqlcipher.so','libapp.so','libflutter.so')}, 'Unexpected native files')
        elf = {}
        for source, abi in cipher.FILES.items():
            if abi not in ABIS:
                continue
            native = ROOT / '.dart_tool/hooks_runner/shared/sqlite3/build' / (
                'download-' + hashes[source][:8]) / 'libsqlcipher.so'
            embedded = archive.read('lib/' + abi + '/libsqlcipher.so')
            require(sha(native) == hashes[source] and list(cipher.code_sections(native.read_bytes())) ==
                    list(cipher.code_sections(embedded)) and b'sqlite3_key\0' in embedded and b'trigram' in embedded,
                    'SQLCipher integrity failed')
            elf[abi] = digest(embedded)
            aot = archive.read('lib/' + abi + '/libapp.so')
            require(not any(x in aot for x in banned) and b'privateCanary5716' not in aot and b'isolateSave4219' not in aot,
                    'Wrong Android entrypoint')
    return dict(applicationId=pkg[1], versionCode=int(pkg[2]), versionName=pkg[3],
                bytes=APK.stat().st_size, allowBackup=False, debuggable=False, webview_dex=0, webview_manifest=0,
                local_recognition_dex=0, local_recognition_manifest=0, classes=dex, fonts=6, ofl=3, sqlite3_package=version, sqlcipher=elf,
                signer_sha256=signature, previous_cert_match=True if PREVIOUS.is_file() else None,
                zipalign_16k=True)


def audit():
    release = DIST / 'release-manifest.json'
    manifest = json.loads(release.read_bytes())
    require(manifest['version'] == VERSION_NAME and manifest['build'] == VERSION_CODE,
            'Unexpected release metadata')
    items = {WIN: manifest['windows']['portable'], SETUP: manifest['windows']['installer'],
             APK: manifest['android']['apk']}
    delta = manifest['windows'].get('delta')
    if delta:
        patch = DIST / f"Prism-Windows-x64-delta-from-{int(delta['fromBuild'])}.zip"
        items[patch] = delta
        require(verify_delta(patch, manifest['windows']['files'], VERSION_CODE)['targetFiles'] ==
                delta['targetFiles'], 'Incorrect delta metadata')
    require(set(DIST.iterdir()) == {*items, SUMS, release}, 'Unexpected item in dist')
    hashes = {p.name: sha(p) for p in (*items, release)}
    require(all(item['sha256'] == hashes[path.name] and item['size'] == path.stat().st_size
                for path, item in items.items()), 'Manifest digest mismatch')
    require(SUMS.read_bytes() == ''.join(h + '  ' + name + '\n' for name, h in sorted(hashes.items())).encode(),
            'SHA256SUMS mismatch')
    data = {'windows': windows_audit(), 'android': android_audit(), 'sha256': hashes}
    require(manifest['windows']['files'] == data['windows']['release_sha256'] and
            manifest['android']['apk']['signerSha256'] == data['android']['signer_sha256'],
            'Release identity mismatch')
    write('release-audit.json', data)
    summary = {**data, 'windows': {k: v for k, v in data['windows'].items() if k != 'release_sha256'}}
    print(json.dumps(summary, ensure_ascii=False, indent=2))


def install():
    # No system installation, launch, shortcuts, uninstaller or registry entry.
    import windows_smoke as windows
    require(SETUP.is_file(), 'Build setup first')
    expected = windows_audit()['release_sha256']
    with tempfile.TemporaryDirectory(prefix='install-', dir=WORK) as temporary:
        target = safe(Path(temporary) / 'Prism QA', WORK)
        assert not target.exists()
        proc = subprocess.run([str(SETUP), '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART',
                               '/SP-', '/PRISMISOLATED=1', '/DIR=' + str(target)],
                              env=windows.ENV, cwd=ROOT, timeout=90)
        require(proc.returncode == 0, 'Silent installer failed')
        actual = {path.relative_to(target).as_posix(): sha(path) for path in target.rglob('*') if path.is_file()}
        require(actual == expected, 'Installed files must equal the ZIP exactly')
        profile = windows.identifier()
        with windows.App(profile, exe=target / 'prism_client.exe', passive=True) as app:
            time.sleep(.8)
            require((app.root / 'prism_v2.sqlite').is_file(), 'Installed app failed to start')
            info = windows.memory(app.p.pid)
            require(info['sqlcipher'] and info['flutter'] and not info['children'], 'Unexpected modules')
        require(app.p.returncode == 0 and not app.root.exists(), 'QA cleanup failed')
        require(actual == {path.relative_to(target).as_posix(): sha(path)
                           for path in target.rglob('*') if path.is_file()}, 'Runtime changed app folder')
    require(not Path(temporary).exists(), 'Isolated installation cleanup incomplete')
    data = dict(installer_exit=proc.returncode, app_exit=app.p.returncode, isolated=True, temp_cleaned=True,
                uninstaller_generated=False, same_files_and_hashes=len(actual),
                app_launch_ms=app.ms, log_bytes=app.log_bytes, memory=info,
                setup_sha256=sha(SETUP))
    write('windows-install.json', data)
    print(json.dumps(data, indent=2))


def package(action, previous_manifest=None, previous_zip=None):
    # Strip overrides before any subprocess. Pass them only to apksigner.
    overrides = {key: os.environ.pop(key) for key in ('PRISM_STORE','PRISM_STORE_PASS') if key in os.environ}
    if action in ('windows', 'package'):
        build_windows()
        windows = windows_audit()
        write('windows-audit.json', windows)
        write('windows-files.json', windows['release_sha256'])
        print('Windows purity audit passed:', windows['files'], 'files')
    if action in ('android', 'package'):
        try:
            sign_android(overrides)
        finally:
            overrides.clear()
        android = android_audit()
        write('android-audit.json', android)
        print('Android purity audit passed:', android['versionName'], android['versionCode'])
    if action == 'package':
        build_manifest(DIST, previous_manifest=previous_manifest, previous_zip=previous_zip,
                       windows_hashes=OUT / 'windows-files.json')
        audit()


if __name__ == '__main__':
    for folder in (OUT, DIST, WORK):
        folder.mkdir(exist_ok=True, parents=True)
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=['windows', 'android', 'package', 'install', 'audit'])
    parser.add_argument('--previous-manifest', type=Path)
    parser.add_argument('--previous-zip', type=Path)
    args = parser.parse_args()
    if args.action == 'install':
        install()
    elif args.action == 'audit':
        audit()
    else:
        package(args.action, args.previous_manifest, args.previous_zip)
