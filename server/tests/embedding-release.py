"""Extract only the pinned CPU image. Do not distribute weights or the 0.x compose file."""
from pathlib import Path
from hashlib import file_digest
import json, tarfile, zipfile, shutil, tempfile

ROOT=Path(__file__).resolve().parents[1]
TARGET=ROOT/'dist/native'
ARCHIVE=ROOT.parent/'dist/PrismNext-embedding-arm64.zip'
IMAGE='prism-embedding-arm64.tar.gz'
TAG='prism-next-embedding:e1-ab49f09-arm64'

def sha(path):
    with path.open('rb') as f:return file_digest(f,'sha256').hexdigest()

def package():
    assert sha(ARCHIVE)=='dd2bba2c1403d33cc8491e08f4ccf0cb42022f5dde68f9d6f55ec8bd7fb201a1'
    TARGET.mkdir(exist_ok=True,parents=True)
    with tempfile.TemporaryDirectory(dir=TARGET.parent,prefix='e1-release-') as tmp:
        path=Path(tmp)/IMAGE
        with zipfile.ZipFile(ARCHIVE) as z:
            with z.open(IMAGE) as src,path.open('wb') as dst:shutil.copyfileobj(src,dst)
        digest=sha(path)
        assert digest=='84c34f39fb4dc5927b635ce6831e389e38f0f46ecec3301a165635069d6b81b5'
        with tarfile.open(path) as tar:
            manifest,=json.load(tar.extractfile('manifest.json'))
            config=json.load(tar.extractfile(manifest['Config']))
            assert config['architecture']=='arm64' and config['os']=='linux'
            assert TAG in manifest['RepoTags'] and config['config']['User']=='node'
            assert all(m in tar.getnames() for m in manifest['Layers'])
        assert TAG in (ROOT/'deploy/embedding.yaml').read_text(encoding='utf-8')
        path.replace(TARGET/IMAGE)
        (TARGET/'E1.sha256').write_text(digest+'  '+IMAGE+'\n',encoding='ascii',newline='\n')
        assert sha(TARGET/IMAGE)==digest
        print('PASS separate, pinned optional ARM64 image',TAG,digest)

if __name__=='__main__':package()
