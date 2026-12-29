"""Build and verify a pinned runner offline from two npm archives. No host model account is mounted."""
import argparse, base64, gzip, hashlib, pathlib, shutil, subprocess, tarfile, tempfile

root = pathlib.Path(__file__).resolve().parents[1]
checksums = {
    'arm64': ('aarch64', '8biBqj5XLrjfB1PKB5/WlZjKUGhQ8koRBVi5CIRwg97ZXlcd039vizJ3gOfr/3z/0sUaI+9Rx8GVEtS+fsQ5sA=='),
    'amd64': ('x86_64', 'J4NDVus5omTCK+onN+a8KFUcXmP2ddc3FB/FPikrGQfIU5eJyMZ/5gu5bvp49+9pbbvx2YwO6VDMqmT+arcyQg==')
}

def build(arch, archive, export):
    cpu, expected = checksums[arch]
    digest = hashlib.sha512()
    with archive.open('rb') as f:
        while data := f.read(1048576):
            digest.update(data)
    if base64.b64encode(digest.digest()).decode() != expected:
        raise ValueError('Codex npm integrity mismatch')
    image = 'prism-codex:1-dev' if arch == 'arm64' else 'prism-codex:1-dev-amd64'
    platform = 'linux/' + arch
    with tempfile.TemporaryDirectory() as folder:
        dest = pathlib.Path(folder)
        with tarfile.open(archive) as package:
            cli = package.extractfile('package/vendor/' + cpu + '-unknown-linux-musl/bin/codex')
            with (dest/'codex').open('wb') as out:
                shutil.copyfileobj(cli, out)
        shutil.copytree(root/'bot', dest/'bot')
        subprocess.run(['docker','build','--platform',platform,'--network=none','--build-arg','CODEX_SOURCE=vendor',
                        '-f','bot/Dockerfile','-t',image,'.'],cwd=folder,check=True)
    src = root/'bot-tests'/'protocol.mjs'
    args = ['docker','run','--rm','--platform',platform,'--read-only','--network','none','--cap-drop','ALL',
            '--security-opt','no-new-privileges:true','--tmpfs','/tmp:rw,nosuid,nodev,size=768m,mode=1777',
            '--mount',f'type=bind,src={src},target=/srv/prism/bot-tests/protocol.mjs,readonly',image,
            'node','bot-tests/protocol.mjs']
    proof = subprocess.check_output(args,timeout=180)
    print(proof.decode(),flush=True)
    (root/'evidence'/'bot').mkdir(parents=True,exist_ok=True)
    (root/'evidence'/'bot'/(arch+'.jsonl')).write_bytes(proof)
    if export:
        (root/'dist').mkdir(exist_ok=True)
        output=root/'dist'/('prism-codex-'+arch+'.tar.gz')
        with subprocess.Popen(['docker','image','save',image],stdout=subprocess.PIPE) as proc:
            with gzip.open(output.with_suffix('.partial'),'wb',compresslevel=2) as out:
                shutil.copyfileobj(proc.stdout,out)
            if proc.wait():
                raise RuntimeError('docker image save failed')
        output.with_suffix('.partial').replace(output)
        with tarfile.open(output) as tar:
            assert image.encode() in tar.extractfile('manifest.json').read()
        print(output,hashlib.sha256(output.read_bytes()).hexdigest(),flush=True)

if __name__ == '__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('arch',choices=checksums)
    parser.add_argument('archive',type=pathlib.Path)
    parser.add_argument('--export',action='store_true')
    build(**vars(parser.parse_args()))
