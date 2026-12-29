"""Build archives by allowlist. Private deployment state, Android keys and local builds never enter source bundles."""
import argparse, gzip, hashlib, shutil, subprocess, tarfile, zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'dist'
OUT.mkdir(exist_ok=True)
SERVER=['core','app','bot','deploy','package.json','package-lock.json','Dockerfile','compose.yaml','.dockerignore']
CLIENTS=['android/src','android/build.gradle','android/gradle.properties','android/settings.gradle','android/.gitignore',
         'windows','native','ui-tests','bot-tests','tests','evidence']
def files(sources):
    for name in sources:
        root=ROOT/name
        if not root.exists():raise FileNotFoundError(name)
        for p in sorted(root.rglob('*') if root.is_dir() else [root]):
            if not p.is_file():continue
            rel=p.relative_to(ROOT)
            if any(x in rel.parts for x in ['.local','.secrets','.signing','__pycache__','node_modules','.gradle','build','dist']):continue
            if p.is_symlink() or p.resolve()!=p.absolute() or p.suffix in {'.p12','.dpapi','.pem','.keystore','.sqlite','.env','.apk'}:
                raise RuntimeError('Unsafe path '+str(rel))
            yield p,rel.as_posix()
def regular(info):
    if not info.isfile():raise RuntimeError('Expected a regular file '+info.name)
    info.mode=0o644
    info.uid=info.gid=info.mtime=0
    info.uname=info.gname='root'
    return info
def zipfile_add(z,p,name):
    info=zipfile.ZipInfo(name)
    info.create_system=3
    info.external_attr=0o100644 << 16
    z.writestr(info,p.read_bytes(),compress_type=zipfile.ZIP_DEFLATED)
def archive():
    docs=sorted(p.name for p in ROOT.glob('*.md'))
    server=OUT/'Prism-Server.tar.gz'
    source=OUT/'Prism-Source.zip'
    with server.with_suffix('.partial').open('wb') as f, gzip.GzipFile(filename='',mode='wb',fileobj=f,mtime=0) as stream:
        with tarfile.open(fileobj=stream,mode='w') as tar:
            for p,name in files(SERVER+docs):
                tar.add(p,'prism/'+name,recursive=False,filter=regular)
    with zipfile.ZipFile(source.with_suffix('.partial'),'w') as z:
        for p,name in files(SERVER+docs+CLIENTS):
            zipfile_add(z,p,'generation/'+name)
        for path in ['.gitignore','AGENTS.md','VISION.md','docs/handoff.md','docs/next/design.md','docs/next/bot-architecture.md',
                     'web/fonts/book-italic.woff2','web/fonts/OFL-gelasio.txt',
                     'docs/next/bot-data-model.md','docs/next/README.md','docs/next/sample/hills.webp',
                     'docs/next/ui/index.html','docs/next/ui/tokens.css','docs/next/ui/ui.css','docs/research/orca/source.md']:
            extra=ROOT.parent/path
            if extra.is_symlink() or extra.resolve()!=extra.absolute():raise RuntimeError('Unsafe path '+path)
            zipfile_add(z,extra,path)
    with zipfile.ZipFile(source.with_suffix('.partial')) as z:
        if z.testzip():raise RuntimeError('Archive corrupt')
    for out in (server,source):out.with_suffix('.partial').replace(out)
def docker():
    tag='prism-core:arm64-dev'
    subprocess.run(['docker','build','--platform','linux/arm64','--provenance=false','--network=none','-t',tag,'.'],cwd=ROOT,check=True)
    path=OUT/'prism-core-arm64.tar.gz'
    with subprocess.Popen(['docker','image','save',tag],stdout=subprocess.PIPE) as proc:
        with gzip.open(path.with_suffix('.partial'),'wb',compresslevel=2) as z:shutil.copyfileobj(proc.stdout,z)
        if proc.wait():raise RuntimeError('Docker save failed')
    path.with_suffix('.partial').replace(path)
    with tarfile.open(path) as tar:
        if tag.encode() not in tar.extractfile('manifest.json').read():raise RuntimeError('Image missing')
def hashes():
    artifacts=['Prism-Android.apk','Prism-Setup-x64.exe','Prism-Windows-x64.zip','Prism-Source.zip',
               'Prism-Server.tar.gz','prism-core-arm64.tar.gz','prism-codex-arm64.tar.gz']
    lines=[]
    for name in artifacts:
        with (OUT/name).open('rb') as f:digest=hashlib.file_digest(f,'sha256').hexdigest()
        lines.append(digest+'  '+name)
    (OUT/'SHA256SUMS').write_text('\n'.join(lines)+'\n',encoding='ascii',newline='\n')
    print('\n'.join(lines))
if __name__=='__main__':
    cli=argparse.ArgumentParser()
    cli.add_argument('--image',action='store_true')
    cli.add_argument('--archives',action='store_true')
    args=cli.parse_args()
    if args.image:docker()
    if args.archives:archive(); hashes()
