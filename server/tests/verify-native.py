"""Read-only check of an existing 1.3 distribution. No containers or network."""
import argparse,hashlib,json,sys,tarfile,zipfile,re
from statistics import median
from pathlib import Path
from release import ARTIFACTS,check_paths

def verify(dist):
    if sys.flags.optimize:raise RuntimeError('Python assertions are required')
    def checks(file,want):
        values=[s.split('  ') for s in (dist/file).read_text(encoding='ascii').splitlines()]
        assert len(values)==len(want) and {k for _,k in values}==want,file
        for digest,key in values:
            with (dist/key).open('rb') as f:assert hashlib.file_digest(f,'sha256').hexdigest()==digest,key
    checks('SHA256SUMS',ARTIFACTS)
    checks('SERVER.sha256',{'Prism-Server.tar.gz','prism-core-arm64.tar.gz','prism-codex-arm64.tar.gz'})
    print('PASS seven distribution checksums and three server checksums')
    with zipfile.ZipFile(dist/'Prism-Source.zip') as source,zipfile.ZipFile(dist/'Prism-Windows-x64.zip') as win, \
         zipfile.ZipFile(dist/'Prism-Android.apk') as phone,tarfile.open(dist/'Prism-Server.tar.gz') as server:
        for archive in (source,win):
            check_paths(archive.namelist())
            assert archive.testzip() is None
        check_paths(server.getnames())
        assert phone.testzip() is None
        assert not any(p.endswith(('.gguf','.prismbak','.db','.pem','.p12','.sqlite')) for p in source.namelist())
        assert b'WebView2' not in win.read('Prism.exe')
        assert all(not name.endswith(('.js','.css','.html')) for name in phone.namelist())
        assert all(b'Landroid/webkit/WebView;' not in phone.read(name) for name in phone.namelist() if name.endswith('.dex'))
        assert 'windows-native/engine.mjs' in win.namelist()
        for name in win.namelist():
            if name.endswith(('.js','.mjs')):assert win.read(name)==source.read('generation/'+name),name
        for m in server:
            assert m.isfile() and m.name.startswith('prism/') and m.mode==0o644,m.name
            name=m.name[6:]
            if name not in ('deploy/arm64.env.example','README.md'):
                assert server.extractfile(m).read()==source.read('generation/'+name),name
        example=server.extractfile('prism/deploy/arm64.env.example').read().decode()
        tag=re.search(r'^PRISM_CORE_IMAGE=(prism-core:arm64-native-[0-9a-f]{12})$',example,re.M)[1]
        before=source.read('generation/deploy/arm64.env.example')
        assert before.replace(b'prism-core:arm64-dev',tag.encode())==example.encode()
        stamp=json.loads(source.read('generation/evidence/assistant-next/windows-native.json'))
        assert hashlib.sha256(win.read('Prism.exe')).hexdigest()==stamp['exe_hash']
        upgrade=json.loads(source.read('generation/evidence/assistant-next/windows-upgrade.json'))
        assert upgrade['authoritativeRowsUnchanged'] and any(x['sha256']==stamp['exe_hash'] for x in upgrade['launches'])
        package=json.loads(source.read('generation/evidence/assistant-next/android-package.json'))
        assert package['sameSigningCertificate'] and all(package['releaseUpgrade'].values())
        with (dist/'Prism-Android.apk').open('rb') as f:
            assert hashlib.file_digest(f,'sha256').hexdigest()==package['apkSha256']
        live=json.loads(source.read('generation/evidence/assistant-next/oracle.json'))
        assert live['tag']==tag and all(live['releaseChecks']['health'].values())
        assert json.loads(source.read('generation/evidence/assistant-next/model.json'))['hybrid']
        integrated=json.loads(source.read('generation/evidence/assistant-next/paired-compose.json'))
        assert integrated['core']==tag and integrated['reenabledAndReindexed'] and integrated['revokedDeviceDenied']
        assert integrated['incrementalPurgeAfterRestartAndLegacyReplay']
        evidence='generation/evidence/assistant-next/'
        for cohort,digest,count in (('windows-ui-pair',stamp['exe_hash'],21),
                                    ('android-ui-pair',package['apkSha256'],15),
                                    ('android-ui-reopen',package['apkSha256'],55)):
            trial=json.loads(source.read(evidence+cohort+'.json'))
            assert trial['sha256']['after']==digest and trial['sha256']['before']!=digest
            for side in ('before','after'):
                samples=trial['samples'][side]
                assert len(samples)>=count and all(set(r)==set(samples[0]) for r in samples)
                if cohort=='android-ui-reopen':
                    assert len(samples)==trial['perInstall']*len(trial['first'][side])
                    assert trial['sha256']==json.loads(source.read(evidence+'android-ui-pair.json'))['sha256']
                assert all(v>0 for row in samples for v in row.values())
                assert trial['median'][side]=={k:round(median(r[k] for r in samples),2) for k in samples[0]}
        dense=json.loads(source.read(evidence+'android-graph-check.json'))
        assert dense['directLinks']==6 and dense['minHitDp']>=48 and dense['visibleNodes'][-1]==2
        assert set(dense['excluded'])=={'candidate','rejected','outdated reference'}
        assert dense['apk']==json.loads(source.read(evidence+'android-library-recent.json'))['apk']
        assert dense['apk']==json.loads(source.read(evidence+'android-purge.json'))['apk']
        matrix=source.read(evidence+'android-matrix.txt').decode()
        for line in ('48dp controls','status clock contrast','320dp, keyboard','320dp at 2x type','restored AVD'):
            assert line in matrix,line
        android=source.read(evidence+'android-checks.txt').decode()
        for line in ('restart draft, note and main offline','pause, late delta, foreground recovery',
                     'candidate excluded','separate draft','verified artifact','real E1 paired lookup'):
            assert line in android,line
        audit=source.read(evidence+'windows-test.txt').decode()+source.read(evidence+'windows-fixture.txt').decode()
        for section in ('Notes','Calendar','Profile','Graph','Collections','Settings','Activity','Tasks'):
            assert 'pass stage '+section in audit,section
        for step in ('fit pan retains full label','short rail all controls fit','history restores exact notes stage'):
            assert 'pass '+step in audit,step
        assert source.getinfo('generation/NATIVE-UI-ACCEPTANCE.md').file_size>150
        for scene in ('windows-minimum','windows-notes','windows-neighbours','android-home','android-graph-pan','android-large-type'):
            for prefix in ('','audit-first/'):
                assert source.read(evidence+prefix+scene+'.png').startswith(b'\x89PNG\r\n\x1a\n')
        print('PASS paired release and cold reopen timings, native UI checks, evidence pairs and Android QA fingerprints')
        sync=json.loads(source.read(evidence+'android-purge.json'))
        assert sync['erasedNoteAbsent'] and sync['homeDraftPreserved'] and sync['localLateExcerptAndReturn']
        assert sum(r['markers'] for r in sync['initial'])==1100
        assert sum(r['markers'] for r in sync['remoteErasureAndRebuild'])==2
        assert sync['reopen'] and all(r['acknowledged'] and not r['markers'] for r in sync['reopen'])
        scale=json.loads(source.read(evidence+'purge-scale.json'))
        for kind in ['desktop','mobile']:
            old,new=scale[kind]['legacy'],scale[kind]['incremental']
            assert new['dataRows']==old['dataRows'] and new['markersSent']==scale['erased']
            assert new['maxMarkers']<=512 and new['emptyPollBytes']<old['emptyPollBytes']
        opened=json.loads(source.read(evidence+'vector-reopen.json'))
        assert len(opened['samples']['current'])==3 and all(
            row['active']==opened['notes'] and row['calls']==0 for row in opened['samples']['current'])
        log=source.read(evidence+'node.txt').decode()
        count=int(re.search(r'ℹ tests (\d+)',log)[1])
        assert count and f'ℹ pass {count}' in log and all(f'ℹ {name} 0' in log for name in ('skipped','cancelled','fail'))
        assert f'{count} 项自动测试' in source.read(evidence+'index.html').decode()
        assert f'{count} 项干净环境测试' in source.read('generation/ASSISTANT-ACCEPTANCE.md').decode()
        for p in source.namelist():
            if p.startswith('generation/evidence/assistant-next/') and p.endswith('.json'):
                json.loads(source.read(p))
        tested=json.loads(source.read('generation/evidence/assistant-next/tested-files.json'))
        roots=('core','bot','app','bot-tests','tests','windows-native')
        expected={p.removeprefix('generation/') for p in source.namelist()
                  if p.startswith(tuple('generation/'+d+'/' for d in roots)) and p.endswith(('.js','.mjs'))}
        expected.update(('package.json','package-lock.json'))
        assert expected==set(tested),{'untested':sorted(expected-tested.keys()),'absent':sorted(tested.keys()-expected)}
        for path,digest in tested.items():
            assert hashlib.sha256(source.read('generation/'+path)).hexdigest()==digest,path
        for path in ['generation/evidence/assistant-next/index.html','generation/ASSISTANT-ACCEPTANCE.md','docs/research/orca/frontend.md']:
            assert source.getinfo(path).file_size>150
        print('PASS package paths, native clients, measured binaries, upgrade tests, deployed tag and tested sources')
    images={'core':tag,'codex':'prism-codex:1-dev'}
    if (dist/'E1.sha256').exists() or (dist/'prism-embedding-arm64.tar.gz').exists():
        checks('E1.sha256',{'prism-embedding-arm64.tar.gz'})
        images['embedding']='prism-next-embedding:e1-ab49f09-arm64'
    for role,expected in images.items():
        with tarfile.open(dist/f'prism-{role}-arm64.tar.gz') as image:
            manifest,=json.load(image.extractfile('manifest.json'))
            cfg=json.load(image.extractfile(manifest['Config']))
            assert cfg['os']=='linux' and cfg['architecture']=='arm64' and expected in manifest['RepoTags']
            assert all(name in image.getnames() for name in manifest['Layers'])
            print('PASS linux/arm64',expected)
if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--dist',type=Path,default=Path(__file__).resolve().parents[1]/'dist/native')
    verify(parser.parse_args().dist)
