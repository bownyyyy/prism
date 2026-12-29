"""Assemble and verify 1.3 client sources alongside the separately validated server."""
import argparse, hashlib, json, os, subprocess, sys, tarfile, tempfile, zipfile
from pathlib import Path
from release import check_paths, ARTIFACTS

sys.dont_write_bytecode=True
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'dist/native'
sys.path.insert(0,str(ROOT/'deploy'))
from package import files, zipfile_add, CLIENTS, SERVER

def hashfile(f):
    with f.open('rb') as stream:return hashlib.file_digest(stream,'sha256').hexdigest()

def installer():
    base=ROOT.parent/'.cache/desktop-native'
    base.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base,prefix='inno-') as temp:
        folder=Path(temp)/'Prism'
        info=subprocess.STARTUPINFO()
        info.dwFlags|=subprocess.STARTF_USESHOWWINDOW
        info.wShowWindow=0
        subprocess.run([str(OUT/'Prism-Setup-x64.exe'),'/PRISMISOLATED=1','/VERYSILENT','/NOCLOSEAPPLICATIONS',
             '/SUPPRESSMSGBOXES','/NOICONS','/NORESTART','/DIR='+str(folder),'/LOG='+str(Path(temp)/'inno.log')],
             startupinfo=info,timeout=90,check=True)
        with zipfile.ZipFile(OUT/'Prism-Windows-x64.zip') as archive:
            for name in archive.namelist():
                if not name.endswith('/'):assert archive.read(name)==(folder/name).read_bytes(),name
        print('PASS isolated Windows installer and portable files')
        subprocess.run([sys.executable,str(ROOT/'native/test_windows_next.py'),'--exe',str(folder/'Prism.exe')],check=True)
        print('PASS SC_CLOSE, five launch/exit timing samples for installed executable')

def bundle():
    source=OUT/'Prism-Source.zip'
    names=SERVER+[s for s in CLIENTS if s!='evidence']+['windows-native','evidence/native-next','evidence/web-next','evidence/runtime-next','evidence/assistant-next']
    names+=sorted(p.name for p in ROOT.glob('*.md'))
    extras=['.gitignore','AGENTS.md','VISION.md','docs/handoff.md','docs/next/bot-architecture.md',
        'docs/next/bot-data-model.md','docs/next/README.md','docs/next/design.md','docs/next/sample/hills.webp',
        'docs/next/ui/index.html','docs/next/ui/ui.css','docs/next/ui/tokens.css','docs/research/orca/source.md','docs/research/orca/frontend.md',
        'web/fonts/book-italic.woff2','web/fonts/OFL-gelasio.txt',
        'tools/build-embedding.py','server/embedding/Dockerfile','server/embedding/CMakeLists.txt',
        'server/embedding/e1.cpp','server/embedding/service.mjs','web/models.json','native/deps.lock.json',
        'compose.embedding.yaml','docs/implementation/embedding.md']
    temp=source.with_suffix('.partial')
    with zipfile.ZipFile(temp,'w') as z:
        for path,name in files(names):zipfile_add(z,path,'generation/'+name)
        for name in extras:
            path=ROOT.parent/name
            assert path.resolve()==path.absolute() and path.is_file() and not path.is_symlink()
            zipfile_add(z,path,name)
    with zipfile.ZipFile(temp) as z,zipfile.ZipFile(OUT/'Prism-Windows-x64.zip') as desktop:
        check_paths(z.namelist())
        assert z.testzip() is None
        assert all('webview' not in path.lower() for path in desktop.namelist())
        assert b'WebView2' not in desktop.read('Prism.exe')
        for path in desktop.namelist():
            if path.endswith(('.js','.mjs')):assert desktop.read(path)==z.read('generation/'+path)
        assert 'runtime/LICENSE.txt' in desktop.namelist()
        assert 'windows-native/engine.mjs' in desktop.namelist()
        with tarfile.open(OUT/'Prism-Server.tar.gz') as server:
            check_paths(server.getnames())
            for f in server:
                if f.name in ['prism/README.md','prism/deploy/arm64.env.example']:continue
                assert server.extractfile(f).read()==z.read('generation/'+f.name[6:]),f.name
        print('PASS source allowlist and packaged Windows modules + server payloads (tag and guide customized)')
    with zipfile.ZipFile(OUT/'Prism-Android.apk') as pkg:
        assert not any(f.endswith(('.html','.js','.css')) for f in pkg.namelist())
        assert not any(b'Landroid/webkit/WebView;' in pkg.read(f) for f in pkg.namelist() if f.endswith('.dex'))
        assert len([p for p in pkg.namelist() if p.endswith('.ttf')])==3
    print('PASS native desktop and Android package contents')
    temp.replace(source)
    values={p:hashfile(OUT/p) for p in sorted(ARTIFACTS)}
    for line in (OUT/'SERVER.sha256').read_text(encoding='ascii').splitlines():
        digest,name=line.split('  ')
        assert values[name]==digest
    evidence=ROOT/'evidence/assistant-next/windows-native.json'
    assert json.loads(evidence.read_text(encoding='utf8'))['exe_hash']==hashfile(OUT/'windows-x64/Prism.exe')
    with (OUT/'SHA256SUMS').open('w',encoding='ascii',newline='\n') as f:
        for p,h in values.items():f.write(h+'  '+p+'\n')
    for line in (OUT/'SHA256SUMS').read_text(encoding='ascii').splitlines():
        h,p=line.split('  ')
        assert h==hashfile(OUT/p)
    print('PASS all seven SHA-256 values and Windows timing binary')

if __name__=='__main__':
    cli=argparse.ArgumentParser()
    cli.add_argument('--install',action='store_true')
    if cli.parse_args().install:installer()
    else:bundle()
