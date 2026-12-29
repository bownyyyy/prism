"""Build only the server distribution and verify in disposable Docker Desktop projects.

Prerequisites: local ARM64 node:24-bookworm-slim, PostgreSQL 18, the already
verified 1.1 runner and an npm cache populated for package-lock.json.
"""
import contextlib
import datetime
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'deploy'))
import package
from release import check_paths, exercise, require

OUT = ROOT / 'dist/native'
REPORT = ROOT / 'evidence/assistant-next/server-release.txt'
RUNNER = 'prism-codex-arm64.tar.gz'
CORE = 'prism-core-arm64.tar.gz'
SERVER = 'Prism-Server.tar.gz'
FILES = (SERVER, CORE, RUNNER)
RUNNER_HASH = '4f9ad973f56357715c5cbdfa511b938e5df4e6768352568d06b98a5aafa65e90'


def digest(path):
    with path.open('rb') as src:
        return hashlib.file_digest(src, 'sha256').hexdigest()


def docker(*args):
    return subprocess.check_output(['docker', *args], timeout=90, encoding='utf8').strip()


def snapshot():
    sources = package.SERVER + ['README.md', 'RECOVERY.md', 'BOT.md', 'CONTRACT.md', 'BOT-CONTRACT.md']
    result = {name: p.read_bytes() for p, name in package.files(sources)}
    check_paths(result.keys())
    return result


def archive(path, contents, tag):
    # Keep the general deployment instructions and omit notes about the existing private instance.
    contents = contents.copy()
    env = 'deploy/arm64.env.example'
    contents[env] = contents[env].replace(b'prism-core:arm64-dev', tag.encode())
    require(tag.encode() in contents[env], 'Unexpected example configuration')
    guide = contents['README.md'].decode('utf8').split('## ARM64 主机部署', 1)[1].split('### 开发与复验', 1)[0]
    heading = ('# Prism 服务端本地修订包\n\n'
               '1.3.0-dev。核心镜像为 `' + tag + '`，沿用原有执行器 `prism-codex:1-dev`。'
               '本版升级会转换附件。保留原有配置、凭据和卷，先核对备份与回退镜像。回退旧核心前必须离线还原附件格式，见 RECOVERY.md。'
               '下方初始化步骤仅供新实例使用。\n\n## ARM64 主机部署')
    contents['README.md'] = (heading + guide.replace('SHA256SUMS', 'SERVER.sha256')).encode()
    with path.open('wb') as dst, gzip.GzipFile(fileobj=dst, filename='', mode='wb', mtime=0) as stream:
        with tarfile.open(fileobj=stream, mode='w') as tar:
            for key, data in sorted(contents.items()):
                info = tarfile.TarInfo('prism/' + key)
                info.size = len(data)
                tar.addfile(package.regular(info), io.BytesIO(data))
    with tarfile.open(path) as tar:
        check_paths(tar.getnames())
        require(len(tar.getnames()) == len(contents), 'Unexpected archive size')
        for item in tar:
            require(item.isfile() and item.mode == 0o644 and item.name.startswith('prism/'), item.name)
            require(tar.extractfile(item).read() == contents[item.name[6:]], item.name)
    print('PASS server archive allowlist, file modes and payloads', len(contents))


def image_check(path, tag):
    installed, = json.loads(docker('image', 'inspect', tag))
    with tarfile.open(path) as tar:
        manifest, = json.load(tar.extractfile('manifest.json'))
        require(tag in manifest['RepoTags'], tag)
        config = json.load(tar.extractfile(manifest['Config']))
        require(config['architecture'] == 'arm64' and config['os'] == 'linux', tag)
        require(config['config'] == installed['Config'], tag + ' configuration mismatch')
        require(config['rootfs']['diff_ids'] == installed['RootFS']['Layers'], tag + ' filesystem mismatch')
        require(all(name in tar.getnames() for name in manifest['Layers']), tag + ' missing layer')
    print('PASS linux/arm64 image and installed layer/config match', tag, installed['Id'])


def build(dist):
    sources = snapshot()
    source_hash = hashlib.sha256()
    for name, data in sorted(sources.items()):
        source_hash.update(name.encode() + b'\x00' + hashlib.sha256(data).digest())
    tag = 'prism-core:arm64-native-' + source_hash.hexdigest()[:12]
    archive(dist / SERVER, sources, tag)
    shutil.copyfile(ROOT / 'dist' / RUNNER, dist / RUNNER)
    require(digest(dist / RUNNER) == RUNNER_HASH, 'Legacy runner digest mismatch')
    image_check(dist / RUNNER, 'prism-codex:1-dev')
    with tempfile.TemporaryDirectory(prefix='prism-core-src-') as folder:
        with tarfile.open(dist / SERVER) as tar:
            tar.extractall(folder, filter='data')
        source = Path(folder) / 'prism'
        # The reproducible archive has epoch mtimes. Avoid a stale local
        # BuildKit context when two revisions have exactly the same length.
        for file in source.rglob('*'):
            if file.is_file():
                os.utime(file, None)
        subprocess.run([shutil.which('npm'), 'ci', '--ignore-scripts', '--offline', '--no-audit', '--no-fund'],
                       cwd=source, check=True, timeout=120)
        print('PASS clean offline npm ci --ignore-scripts')
        subprocess.run(['docker', 'build', '--no-cache', '--platform', 'linux/arm64', '--provenance=false', '--network=none',
                        '--pull=false', '-t', tag, '.'], cwd=source, check=True, timeout=300)
        with subprocess.Popen(['docker', 'image', 'save', tag], stdout=subprocess.PIPE) as proc:
            with gzip.open(dist / CORE, 'wb', compresslevel=2) as dst:
                shutil.copyfileobj(proc.stdout, dst, length=1024*1024)
            require(proc.wait() == 0, 'Core image export failed')
    image_check(dist / CORE, tag)
    exercise(dist)
    require(sources == snapshot(), 'Source changed while testing')
    hashes = ''.join(digest(dist / name) + '  ' + name + '\n' for name in FILES)
    (dist / 'SERVER.sha256').write_text(hashes, encoding='ascii', newline='\n')
    print(hashes, end='')


def main():
    require(not os.environ.get('DOCKER_HOST') and docker('context', 'show') == 'desktop-linux'
            and docker('info', '--format', '{{.Name}}') == 'docker-desktop', 'Use local Docker Desktop')
    OUT.mkdir(exist_ok=True, parents=True)
    REPORT.parent.mkdir(exist_ok=True, parents=True)
    report = io.StringIO()
    with tempfile.TemporaryDirectory(prefix='prism-server-build-', dir=OUT.parent) as folder:
        dist = Path(folder)
        try:
            with contextlib.redirect_stdout(report):
                print(datetime.datetime.now(datetime.timezone.utc).isoformat())
                print('Local Docker Desktop. No production access or inference. Blank model key.')
                build(dist)
        finally:
            print(report.getvalue(), end='')
        for name in (*FILES, 'SERVER.sha256'):
            (dist / name).replace(OUT / name)
        REPORT.write_text(report.getvalue(), encoding='utf8', newline='\n')


if __name__ == '__main__':
    main()
