"""Verify the release source, gates and run evidence without copying raw OS logs."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
from xml.etree import ElementTree

CLIENT = Path(__file__).resolve().parents[1]
OUT = CLIENT / 'verification/phase6'


def require(condition, explanation):
    if not condition:
        raise RuntimeError(explanation)


def save(name, data):
    result = json.dumps(data, ensure_ascii=False, indent=2) + '\n'
    (OUT / (name + '.json')).write_text(result, encoding='utf8')
    print(result, end='')


def source():
    exceptions = {'lib/design_system/prism_tokens.dart', 'lib/design_system/prism_accents.dart'}
    pattern = re.compile(r'\bColor\s*\(\s*0xFF[0-9a-f]{6}\b', re.I)
    counts = Counter()
    matches = []
    for root in ('lib', 'test', 'tool'):
        for path in sorted((CLIENT / root).rglob('*.dart')):
            relative = path.relative_to(CLIENT).as_posix()
            if relative in exceptions:
                continue
            contents = path.read_text(encoding='utf8')
            counts[root] += 1
            matches.extend([relative for _ in pattern.finditer(contents)])
    require(not matches, 'Direct opaque colors in ' + ', '.join(matches))
    config = (CLIENT / 'pubspec.yaml').read_text(encoding='utf8')
    locked = (CLIENT / 'pubspec.lock').read_text(encoding='utf8')
    require(re.search(r'(?m)^\s*uses-material-design:\s*false\s*$', config), 'Material icons enabled')
    plugins = ('window_manager', 'speech_to_text', 'flutter_secure_storage',
               'android_intent_plus', 'webview_flutter', 'flutter_inappwebview')
    require(not any(re.search(r'(?m)^\s*' + name + r':', locked) for name in plugins), 'Unexpected plugin')
    fonts = sorted((CLIENT / 'assets/fonts').glob('*.ttf'))
    licenses = sorted((CLIENT / 'assets/fonts/LICENSES').glob('*OFL*.txt'))
    require(len(fonts) == 6 and len(licenses) == 3, 'Incomplete fonts or OFL licenses')
    require(all(path.name in config for path in fonts), 'Undeclared font')
    require(all(path.stat().st_size > 0 for path in fonts + licenses), 'Empty asset')
    production = list((CLIENT/'lib').rglob('*.dart'))
    direct = re.compile(r'\b(?:print|debugPrint|debugPrintSynchronously)\s*\(')
    require(not any(direct.search(p.read_text(encoding='utf8')) for p in production), 'Uncontrolled Dart print')
    imported = set()
    for folder in ('lib','test','tool'):
        for path in (CLIENT/folder).rglob('*.dart'):
            imported.update(re.findall(r"package:([^/]+)/",path.read_text(encoding='utf8')))
    packages = {k for k, v in re.findall(r'(?m)^  (\w+):\s*\n    dependency: ([^\n]+)',locked)
                if 'direct' in v}
    imported.add('flutter_lints')  # analysis_options.yaml
    require('flutter_lints/flutter.yaml' in (CLIENT/'analysis_options.yaml').read_text(), 'Missing lints')
    require(not packages - imported, 'Unused dependencies: ' + ', '.join(sorted(packages-imported)))
    graph = json.loads((CLIENT/'.dart_tool/package_graph.json').read_text(encoding='utf8'))
    entries = {p['name']:p for p in graph['packages']}
    app = entries['prism_client']
    require(packages == set(app['dependencies'] + app['devDependencies']), 'Stale package graph')
    reachable, work = set(), list(packages)
    while work:
        name = work.pop()
        if name not in reachable:
            reachable.add(name)
            work.extend(entries[name]['dependencies'])
    locked_names = set(re.findall(r'(?m)^  (\w+):\s*\n    dependency:', locked))
    require(locked_names == reachable, 'Orphan or missing locked dependency')
    registrations = (CLIENT/'windows/flutter/generated_plugins.cmake').read_text(encoding='utf8')
    android = CLIENT/'android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java'
    if android.is_file():
        registrations += android.read_text(encoding='utf8')
    normalized = re.sub('[^a-z0-9]','',registrations.lower())
    require(not any(name.replace('_','') in normalized for name in plugins), 'Stale registration')
    for folder in ['lib','android/app/src','windows/runner']:
        for path in (CLIENT/folder).rglob('*'):
            if path.suffix not in {'.dart','.kt','.cpp','.h','.xml'}:
                continue
            code = path.read_text(encoding='utf8')
            require(not re.search(r'android\.speech\.|SpeechRecognizer|RecognizerIntent|SpeechBridge|'
                                  r'FixtureRecognitionService|startDictation|startSpeech|DeviceSpeech|preferOffline|'
                                  r'Win\s*\+\s*H|系统听写|优先本机离线',code,re.I), 'Obsolete speech path: '+str(path))
    save('source-audit',dict(direct_packages=sorted(packages),unused_direct=0,local_recognition=0,
        reachable_locked=len(reachable), transitive=len(reachable-packages), orphan_locked=0,dart_files=dict(counts), opaque_color_literals_outside_tokens=0,
        exceptions=sorted(exceptions), uses_material_design=False, removed_plugins=list(plugins),
        fonts=len(fonts), ofl=len(licenses), direct_dart_prints=0))


def gradle():
    tests = []
    for path in sorted((CLIENT/'build').glob('*/test-results/test*UnitTest/TEST-*.xml')):
        root = ElementTree.parse(path).getroot()
        item = dict(project=path.parents[2].name, variant=path.parent.name, suite=root.attrib['name'])
        item.update({field:int(root.attrib.get(field,0)) for field in ('tests','failures','errors','skipped')})
        tests.append(item)
    require(tests, 'Missing Gradle XML results')
    require(all(not (r['errors'] or r['failures'] or r['skipped']) for r in tests), 'Incomplete Gradle tests')
    variants = {t['variant'] for t in tests if t['project']=='app' and t['suite'].endswith('NativeContractsTest')}
    require(variants == {f'test{flavor}{kind}UnitTest' for flavor in ('Prod','Qa')
                         for kind in ('Debug','Profile','Release')}, 'Missing app variant')
    save('gradle-tests',dict(test_invocations=sum(t['tests'] for t in tests),failures=0,errors=0,skipped=0,
        variants=len(variants),suites=tests))



if __name__ == '__main__':
    OUT.mkdir(parents=True, exist_ok=True)
    parser = argparse.ArgumentParser()
    parser.add_argument('check', choices=['source','gradle'])
    {'source':source,'gradle':gradle}[parser.parse_args().check]()
