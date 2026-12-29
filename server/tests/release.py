"""Check a trusted Prism build offline. With --docker, run its ARM images in a fresh project."""
from pathlib import Path, PurePosixPath
import argparse
import hashlib
import json
import os
import shutil
import socket
import subprocess
import tarfile
import tempfile
import urllib.request
import uuid
import zipfile

ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = {'Prism-Android.apk', 'Prism-Setup-x64.exe', 'Prism-Windows-x64.zip',
             'Prism-Source.zip', 'Prism-Server.tar.gz', 'prism-core-arm64.tar.gz', 'prism-codex-arm64.tar.gz'}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_paths(names):
    unique = set()
    for name in names:
        path = PurePosixPath(name.lower())
        require(not path.is_absolute() and not set(path.parts).intersection({
            '..', '.env', '.local', '.secrets', '.signing', 'node_modules', '.gradle', 'build', 'dist',
            '__pycache__', '.cache', 'local.properties', 'backup.pub',
        }) and ':' not in name and '\\' not in name and path.suffix not in {
            '.pem', '.p12', '.pfx', '.dpapi', '.key', '.keystore', '.jks', '.sqlite', '.db', '.prismbak',
        } and path not in unique, 'Unexpected archive member '+name)
        unique.add(path)


def check_packages(dist):
    hashes = [line.split('  ') for line in (dist/'SHA256SUMS').read_text('ascii').splitlines()]
    require(len(hashes) == len(ARTIFACTS) and {name for _,name in hashes} == ARTIFACTS, 'Incomplete release')
    for digest,name in hashes:
        with (dist/name).open('rb') as f:
            require(hashlib.file_digest(f, 'sha256').hexdigest() == digest, 'Hash mismatch '+name)
    print('PASS all seven SHA-256 values')
    with zipfile.ZipFile(dist/'Prism-Source.zip') as source, tarfile.open(dist/'Prism-Server.tar.gz') as server:
        check_paths(source.namelist())
        check_paths(server.getnames())
        require(not source.testzip(), 'Corrupt source')
        for member in server:
            require(member.isfile() and member.mode == 0o644 and member.name.startswith('prism/'), member.name)
            require(server.extractfile(member).read() == source.read('generation/'+member.name[6:]), member.name)
        print('PASS server paths, file permissions and contents match source')
        app = {x[len('generation/app/'):]:source.read(x) for x in source.namelist() if x.startswith('generation/app/')}
        require(app['tokens.css'] == source.read('docs/next/ui/tokens.css'), 'Design tokens changed')
        for package,prefix in [('Prism-Android.apk','assets/'), ('Prism-Windows-x64.zip','app/')]:
            with zipfile.ZipFile(dist/package) as native:
                require(not native.testzip(), package)
                for name,data in app.items():
                    require(native.read(prefix+name) == data, package+' '+name)
        print(f'PASS {len(app)} shared application files match both clients, including fonts and design tokens')
    for role,tag in [('core','prism-core:arm64-dev'),('codex','prism-codex:1-dev')]:
        with tarfile.open(dist/f'prism-{role}-arm64.tar.gz') as image:
            manifest, = json.load(image.extractfile('manifest.json'))
            config = json.load(image.extractfile(manifest['Config']))
            require(tag in manifest['RepoTags'] and config['architecture']=='arm64' and config['os']=='linux',tag)
            require(all(layer in image.getnames() for layer in manifest['Layers']), 'Missing image layer')
            print('PASS linux/arm64',tag)


def exercise(dist):
    # Never use the workspace .env, the main database, a real model key or a real backup destination.
    project='prism-current-qa-'+uuid.uuid4().hex
    with socket.socket() as s:
        s.bind(('127.0.0.1',0))
        port=str(s.getsockname()[1])
    env={k:v for k,v in os.environ.items() if not k.startswith(('COMPOSE_', 'PRISM_', 'OPENAI_'))}
    env.update(COMPOSE_PROJECT_NAME=project,PRISM_PORT=port,COMPOSE_PROFILES='agent',
               PRISM_RUNNER_URL='http://codex-runner:8321')
    with tempfile.TemporaryDirectory(prefix='prism-release-') as scratch:
        cwd=Path(scratch)/'prism'
        with tarfile.open(dist/'Prism-Server.tar.gz') as archive:
            archive.extractall(scratch,filter='data')
        shutil.copyfile(cwd/'deploy/arm64.env.example',cwd/'.env')
        secondary=Path(scratch)/'other-local-directory'
        secondary.mkdir()
        env['PRISM_SECOND_COPY']=str(secondary)

        def run(*args):
            return subprocess.check_output(args,cwd=cwd,env=env,timeout=210).decode('utf-8').strip()

        def compose(*args):
            return run('docker','compose','-f','compose.yaml','-p',project,*args)

        run('node','deploy/init.mjs')
        require(not (cwd/'.secrets/model').read_bytes(), 'Expected a blank model key')
        compose('config','--quiet')
        try:
            compose('up','-d','--wait','--wait-timeout','135','--pull','never','--no-build')
            opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
            def fetch(url):
                with opener.open('http://127.0.0.1:'+port+'/'+url,timeout=15) as resp:
                    return resp.read()
            require(json.loads(fetch('healthz')) == {'ok':True,'bot':False},'Unexpected server state')
            for path in (cwd/'app').rglob('*'):
                if path.is_file():
                    name=path.relative_to(cwd/'app').as_posix()
                    require(fetch('' if name=='index.html' else name)==path.read_bytes(),name)
            print('PASS fresh PostgreSQL, blank model key, health and all HTTP application assets')
            for service,paths in [
                ('core',[*cwd.glob('core/*.mjs'),*cwd.glob('bot/*.mjs'),cwd/'package.json',cwd/'package-lock.json']),
                ('codex-runner',[cwd/'bot'/x for x in ['client.mjs','codex.mjs','orca.mjs','runner.mjs','secrets.mjs','LICENSE.orca']])
            ]:
                expected={p.relative_to(cwd).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
                js="""const fs=require('node:fs'),crypto=require('node:crypto')
for (const [name,digest] of Object.entries(JSON.parse(process.argv[1]))) {
  if(crypto.createHash('sha256').update(fs.readFileSync(name)).digest('hex')!==digest)throw Error(name)
}"""
                compose('exec','-T',service,'node','-e',js,json.dumps(expected))
                print('PASS installed runtime matches server archive',service)
            print(run('node',str(ROOT/'tests/arm-smoke.mjs')))
            run('node','deploy/backup.mjs','backup')
            copy,=secondary.glob('*.prismbak')
            run('node','deploy/backup.mjs','verify',str(copy),'.secrets/recovery.pem')
            for suffix in ['', '.head']:
                path='deleted.jsonl'+suffix
                require((secondary/path).read_bytes().strip()==(cwd/'.local/fences'/path).read_bytes().strip(),path)
            print('PASS authenticated ciphertext and latest deletion journal in second local directory')
            target=Path(scratch)/'restore'
            with tarfile.open(dist/'Prism-Server.tar.gz') as archive:
                archive.extractall(target,filter='data')
            restore=target/'prism'
            shutil.copyfile(restore/'deploy/arm64.env.example',restore/'.env')
            with socket.socket() as s:
                s.bind(('127.0.0.1',0))
                env['PRISM_TEST_RECOVERY_PORT']=str(s.getsockname()[1])
            env['PRISM_TEST_EMPTY_RESTORE']=str(restore)
            print(run('node',str(ROOT/'tests/recovery.mjs')))
        finally:
            compose('down','--volumes')


if __name__ == '__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--dist',type=Path,default=ROOT/'dist')
    parser.add_argument('--docker',action='store_true')
    opts=parser.parse_args()
    check_packages(opts.dist.resolve())
    if opts.docker:
        exercise(opts.dist.resolve())
