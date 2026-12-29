"""Build schema-1 OTA metadata from the same bytes that will be published."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import zipfile

CLIENT = Path(__file__).resolve().parents[1]
APP_ID = 'app.prism.generation.nativeapp'
DEFAULT_SIGNER = '5c1a87ec9f923a034933ff3fe5c1334e27832ff90be42290272210f244d5dc43'
INSTALLER = 'Prism-Setup-x64.exe'
PORTABLE = 'Prism-Windows-x64.zip'
APK = 'Prism-Android.apk'
RELEASE = 'release-manifest.json'
MAX_ZIP = 512 * 1024 * 1024
DELTA_PREFIX = 'Prism-Windows-x64-delta-from-'
HEX = re.compile(r'[0-9a-f]{64}')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version_info(pubspec=CLIENT / 'pubspec.yaml'):
    match = re.search(r'(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$',
                      pubspec.read_text(encoding='utf-8'))
    require(match, 'Expected pubspec version X.Y.Z+BUILD')
    version, build = match[1], int(match[2])
    major, minor, patch = map(int, version.split('.'))
    require(version == f'{major}.{minor}.{patch}' and minor < 100 and patch < 100
            and 0 < build <= 2_100_000_000 and build == major * 10000 + minor * 100 + patch,
            'Build must equal MAJOR * 10000 + MINOR * 100 + PATCH')
    return version, build


def expected_signer():
    signer = os.environ.get('PRISM_EXPECTED_CERT_SHA256') or DEFAULT_SIGNER
    require(HEX.fullmatch(signer), 'Expected lowercase SHA-256 for Android signer')
    return signer


def sha(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def encoded(data):
    return (json.dumps(data, ensure_ascii=False, sort_keys=True, indent=2) + '\n').encode('utf-8')


def release_notes(changelog, version):
    text = changelog.read_text(encoding='utf-8')
    for heading in dict.fromkeys([version, version.split('-')[0]]):
        match = re.search(r'^## \[' + re.escape(heading) + r'\][^\n]*\n(.*?)(?=^## |\Z)',
                          text, re.MULTILINE | re.DOTALL)
        if match:
            notes = match[1].strip()
            require(len(notes) <= 64000, 'Release notes too large')
            return notes
    raise ValueError('CHANGELOG.md is missing the tagged release')


def validate_files(files):
    require(isinstance(files, dict) and 0 < len(files) <= 512, 'Invalid Windows file count')
    seen = set()
    for name, digest in files.items():
        require(isinstance(name, str) and len(name) <= 240 and name.lower() not in seen
                and isinstance(digest, str) and HEX.fullmatch(digest), 'Bad file hash or duplicate path')
        seen.add(name.lower())
        require(name == 'prism_client.exe' or name.startswith('data/') or
                ('/' not in name and name.lower().endswith('.dll')), 'Unexpected Windows payload')
        require(not re.search(r'\.(sqlite|dpapi|key|db)', name, re.I), 'Private file in release')
        for part in name.split('/'):
            require(re.fullmatch(r'[\w-][\w.-]*', part, re.ASCII) and not part.endswith('.') and
                    not re.match(r'^(?:con|aux|prn|nul|lpt\d|com\d)(?:\.|$)', part, re.I),
                    'Unsafe Windows archive path')
    return files


def archive_hashes(path, *, patch=False):
    files, metadata = {}, None
    with zipfile.ZipFile(path) as archive:
        entries = archive.infolist()
        require(len(entries) <= 513 and sum(row.file_size for row in entries) <= MAX_ZIP,
                'Archive exceeds native extraction limits')
        for row in entries:
            name = row.filename
            require(row.orig_filename == name and name not in files and not row.is_dir() and
                    not row.flag_bits & 1 and not row.external_attr & 0x400 and
                    stat.S_IFMT(row.external_attr >> 16) in (0, stat.S_IFREG) and
                    row.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED),
                    'Invalid archive entry')
            if patch and name == 'delta-manifest.json':
                require(metadata is None and row.file_size <= 512 * 1024, 'Invalid delta metadata')
                metadata = json.loads(archive.read(row))
            else:
                with archive.open(row) as stream:
                    files[name] = hashlib.file_digest(stream, 'sha256').hexdigest()
    return validate_files(files), metadata


def previous_files(previous, previous_zip=None, previous_hashes=None):
    windows = previous['windows']
    known = windows.get('files')
    if previous_hashes:
        hashes = json.loads(previous_hashes.read_bytes())
        require(known is None or known == hashes, 'Previous hash maps differ')
        known = hashes
    if previous_zip:
        portable = windows['portable']
        require(previous_zip.stat().st_size == portable['size'] and sha(previous_zip) == portable['sha256'],
                'Previous portable package mismatch')
        actual, _ = archive_hashes(previous_zip)
        require(known is None or known == actual, 'Previous hash map mismatch')
        known = actual
    return validate_files(known) if known else None


def delta_zip(dist, portable, old, current, base, build):
    # A removed file needs installer policy. Never leave obsolete code behind
    # in a supposedly complete incremental update.
    if not old or not old.keys() <= current.keys():
        return None
    changed = {name: digest for name, digest in current.items() if old.get(name) != digest}
    if not changed:
        return None
    patch = dist / f'{DELTA_PREFIX}{base}.zip'
    metadata = dict(schema=1, fromBuild=base, toBuild=build, targetFiles=changed)
    with zipfile.ZipFile(portable) as source, zipfile.ZipFile(patch, 'w') as archive:
        def add(name, content):
            info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | 0o644) << 16
            archive.writestr(info, content, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        add('delta-manifest.json', encoded(metadata))
        for name in sorted(changed):
            add(name, source.read(name))
    return patch


def verify_delta(path, files, build):
    actual, metadata = archive_hashes(path, patch=True)
    require(isinstance(metadata, dict) and metadata.get('schema') == 1 and
            metadata.get('toBuild') == build and type(metadata.get('fromBuild')) is int and
            0 < metadata['fromBuild'] < build and metadata.get('targetFiles') == actual and
            path.name == f"{DELTA_PREFIX}{metadata['fromBuild']}.zip" and
            all(files.get(name) == digest for name, digest in actual.items()),
            'Delta does not match the target release')
    return dict(fromBuild=metadata['fromBuild'], targetFiles=actual)


def build_manifest(dist, *, pubspec=CLIENT / 'pubspec.yaml', changelog=CLIENT.parent / 'CHANGELOG.md',
                   repo='bownyyyy/prism', tag=None, previous_manifest=None, previous_zip=None,
                   previous_hashes=None, windows_hashes=None, windows_only=False, reuse_delta=False,
                   notes_file=None, published_at=None, min_supported_build=1):
    version, build = version_info(pubspec)
    tag = tag or f'v{version}'
    match = re.fullmatch('v' + re.escape(version) + r'(?:-(alpha|beta|rc)(?:\.\d+)?)?', tag)
    require(match, 'Tag and pubspec version differ')
    require(re.fullmatch(r'[\w.-]+/[\w.-]+', repo, re.ASCII) and '..' not in repo, 'Invalid GitHub repository')
    require(0 < min_supported_build <= build, 'Invalid minimum build')
    channel = match[1] or 'stable'
    portable = dist / PORTABLE
    files, _ = archive_hashes(portable)
    require('prism_client.exe' in files, 'Missing Prism runner')
    if windows_hashes:
        require(files == json.loads(windows_hashes.read_bytes()), 'Windows audit hash map mismatch')
    patch = None
    if reuse_delta:
        require(not previous_manifest, 'Choose either previous inputs or a prepared delta')
        candidates = list(dist.glob(f'{DELTA_PREFIX}*.zip'))
        require(len(candidates) <= 1, 'Ambiguous delta packages')
        patch = candidates[0] if candidates else None
    elif previous_manifest:
        previous = json.loads(previous_manifest.read_bytes())
        base = previous['build']
        require(previous['schema'] == 1 and type(base) is int and 0 < base < build,
                'Previous manifest must be older than the target release')
        old = previous_files(previous, previous_zip, previous_hashes)
        patch = delta_zip(dist, portable, old, files, base, build)
    else:
        require(not (previous_zip or previous_hashes), 'Previous inputs require their manifest')

    delta = verify_delta(patch, files, build) if patch else None
    if windows_only:
        return delta
    notes = release_notes(changelog, tag[1:])
    stamp = published_at or datetime.now(timezone.utc).isoformat(timespec='seconds')
    timestamp = datetime.fromisoformat(stamp.replace('Z', '+00:00'))
    require(timestamp.tzinfo is not None, 'Release date needs a timezone')
    releases = f'https://github.com/{repo}/releases'
    sums = {}

    def asset(path):
        require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= MAX_ZIP,
                f'Invalid release asset {path.name}')
        sums[path.name] = sha(path)
        return dict(url=f'{releases}/download/{tag}/{path.name}', size=path.stat().st_size,
                    sha256=sums[path.name])

    windows = dict(installer=asset(dist / INSTALLER), portable=asset(portable), files=files)
    if patch:
        windows['delta'] = {**asset(patch), **delta}
    android = dict(apk={**asset(dist / APK), 'applicationId': APP_ID, 'signerSha256': expected_signer()})
    release = dict(schema=1, version=tag[1:], build=build, channel=channel,
                   publishedAt=timestamp.astimezone(timezone.utc).isoformat(timespec='seconds').replace('+00:00', 'Z'),
                   minSupportedBuild=min_supported_build, notes=notes, releaseUrl=f'{releases}/tag/{tag}',
                   windows=windows, android=android)
    content = encoded(release)
    require(len(content) <= 512 * 1024, 'Release manifest exceeds client size limit')
    (dist / RELEASE).write_bytes(content)
    sums[RELEASE] = sha(dist / RELEASE)
    (dist / 'SHA256SUMS').write_bytes(''.join(f'{value}  {name}\n' for name, value in sorted(sums.items())).encode())
    if notes_file:
        notes_file.write_text(notes + '\n', encoding='utf-8')
    return release


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--dist', type=Path, default=CLIENT / 'dist')
    parser.add_argument('--pubspec', type=Path, default=CLIENT / 'pubspec.yaml')
    parser.add_argument('--changelog', type=Path, default=CLIENT.parent / 'CHANGELOG.md')
    parser.add_argument('--repo', default='bownyyyy/prism')
    parser.add_argument('--tag')
    parser.add_argument('--published-at')
    parser.add_argument('--min-supported-build', type=int, default=1)
    parser.add_argument('--windows-only', action='store_true', help='Prepare a delta before Android is ready')
    parser.add_argument('--reuse-delta', action='store_true', help='Verify and publish a prepared delta')
    for option in ('previous-manifest', 'previous-zip', 'previous-hashes', 'windows-hashes', 'notes-file'):
        parser.add_argument('--' + option, type=Path)
    args = parser.parse_args()
    data = build_manifest(**vars(args))
    delta = data if args.windows_only else data['windows'].get('delta')
    print('Prepared', args.tag or version_info(args.pubspec)[0],
          f"with delta from {delta['fromBuild']}" if delta else 'without delta')


if __name__ == '__main__':
    main()
