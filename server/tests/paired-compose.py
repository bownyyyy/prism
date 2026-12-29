"""Optional packaged ARM64 core + local native CPU E1 + real PostgreSQL. Synthetic records only."""
import base64,datetime,hashlib,json,os,shutil,subprocess,tarfile,tempfile,time,urllib.request,urllib.error,uuid
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
ARCHIVE=ROOT/'dist/native/Prism-Server.tar.gz'
MODEL=ROOT.parent/'.cache/models/Qwen3-Embedding-0.6B-Q8_0.gguf'
def run(*cmd,**opts):
    return subprocess.check_output(cmd,timeout=190,**opts).decode('utf8').strip()
assert not os.getenv('DOCKER_HOST') and run('docker','context','show')=='desktop-linux'
assert run('docker','info','--format','{{.Name}}')=='docker-desktop'
with MODEL.open('rb') as f:
    assert hashlib.file_digest(f,'sha256').hexdigest()=='06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439'
project='prism-e1-release-'+uuid.uuid4().hex
opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
port=None
env={k:v for k,v in os.environ.items() if not k.startswith(('PRISM_','COMPOSE_','PG','OPENAI_'))}
env.update(COMPOSE_PROJECT_NAME=project,PRISM_PORT='0',PRISM_E1_FILE=MODEL.resolve().as_posix(),
           PRISM_EMBED_IMAGE='prism-next-embedding:e1-ab49f09-amd64')
def api(name,body,token=None,status=200):
    req=urllib.request.Request('http://127.0.0.1:'+port+'/api/'+name,data=json.dumps(body).encode(),headers={
        'Content-Type':'application/json',**({'Authorization':'Bearer '+token} if token else {})})
    try:
        with opener.open(req,timeout=30) as r:
            assert r.status==status
            return json.load(r)
    except urllib.error.HTTPError as error:
        assert error.code==status,(error.code,name)
        return None
def change(key,type,expected,data):
    return {'id':str(uuid.uuid4()),'changes':[{'id':key,'operationId':str(uuid.uuid4()),'expected':expected,'type':type,
        'data':data,'at':datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00','Z')}]}

with tempfile.TemporaryDirectory(prefix='prism-sidecar-pair-') as tmp:
    with tarfile.open(ARCHIVE) as tar:tar.extractall(tmp,filter='data')
    root=Path(tmp)/'prism'
    shutil.copyfile(root/'deploy/arm64.env.example',root/'.env')
    tag=(root/'.env').read_text().splitlines()[0].split('=')[1]
    assert tag.startswith('prism-core:arm64-native-')
    run('node','deploy/init.mjs',cwd=root,env=env)
    assert not (root/'.secrets/model').read_bytes()
    def compose(*cmd):
        return run('docker','compose','-p',project,'-f','compose.yaml','-f','deploy/embedding.yaml',*cmd,cwd=root,env=env)
    def launch(*targets):
        global port
        compose('up','-d','--wait','--no-build','--pull','never','--wait-timeout','155',*targets)
        if 'core' not in targets:return
        # Docker owns the ephemeral port. Do not reserve one and race a second
        # process for it. A container health check tests only its inner port.
        address=compose('port','core','7421')
        host,_,port=address.rpartition(':')
        assert host=='127.0.0.1' and port.isdigit() and 1024<=int(port)<=65535 and port!='7421',address
        deadline=time.monotonic()+20
        while True:
            try:
                with opener.open('http://'+address+'/healthz',timeout=4) as response:
                    assert json.load(response)=={'ok':True,'bot':False}
                print('PASS host loopback health on assigned port',port,flush=True)
                break
            except (urllib.error.URLError, TimeoutError, ConnectionError):
                if time.monotonic()>=deadline:raise
                time.sleep(.3)
    def sql(command):
        return compose('exec','-T','database','psql','-U','prism','-d','prism','-Atc',command)
    def counts():
        return sql("SELECT (SELECT count(*) FROM prism_media),(SELECT count(*) FROM prism_media_links),(SELECT count(*) FROM prism_rows WHERE key LIKE 'vector/%')")
    def waitReady():
        # Production backoff starts at 30 s. A sub-30s deadline falsely
        # fails when a quickly restarted sidecar becomes healthy first.
        deadline=time.monotonic()+95
        while time.monotonic()<deadline:
            r=api('sync',{'cursor':0},desktop)['semantic']
            if r['state']=='ready' and r['ready']==1:return
            time.sleep(.25)
        raise AssertionError(r)
    try:
        launch('database','prism-embedding','core')
        logging={'core':tag,'synthetic':True,'model':'E1','runnerEnabled':False}
        for name in ('core','prism-embedding','database'):
            cid=compose('ps','-q',name)
            logging[name+'Arch']=run('docker','inspect','-f','{{.Architecture}}',run('docker','inspect','-f','{{.Image}}',cid))
        assert logging['coreArch']=='arm64'
        assert run('docker','network','inspect','-f','{{.Internal}}',project+'_inference')=='true'
        assert not run('docker','port',compose('ps','-q','prism-embedding'))
        logging['privateNetwork']=True
        for name in ('sync','media','recall'):api(name,{},status=403)
        invite=json.loads(compose('exec','-T','core','node','core/admin.mjs','invite'))
        desktop=api('pair',invite)['token']
        second=api('pair',api('invite',{},desktop))
        phone=second['token']
        url='data:text/plain;base64,'+base64.b64encode('附件测试'.encode()).decode()
        text='拐角有直达电梯，旁边是无障碍坡道。'
        note=change('note','record',0,{'text':text,'files':[{'name':'sample.txt','url':url}]})
        assert api('sync',{'command':note},desktop)['receipt']['status']=='committed'
        waitReady()
        heads={'projection':'heads-v1','activity':'work-recent-v1'}
        compact=api('sync',heads,phone)
        assert not compact['bot'] and url not in json.dumps(compact)
        assert any(k=='rev/note/1' and r['deferred']['files']==1 for k,r in compact['rows'])
        assert api('media',{'id':'note','v':1},phone)['files'][0]['url']==url
        query={'query':'坐轮椅如何到楼上'}
        found=api('recall',query,phone)
        assert found['retrieval']=='hybrid' and found['items'][0]['id']=='note'
        assert text not in json.dumps(found,ensure_ascii=False)
        assert counts()=='1|1|1'
        logging.update(pairedClients=2,compactAndOriginal=True,crossWordQuery=True)
        launchCursor=compact['cursor']
        compose('stop','core')
        launch('core')
        reopened=api('sync',{**heads,'cursor':launchCursor},phone)
        assert reopened['cursor']==launchCursor and reopened['semantic']['ready']==1 and not reopened['rows']
        assert api('sync',{'command':note},desktop)['receipt']['status']=='committed'
        assert counts()=='1|1|1'
        logging['reopenStableCursorAndIdempotency']=True
        compose('stop','prism-embedding')
        fallback=api('recall',{'query':'电梯'},phone)
        assert fallback['retrieval']=='lexical' and fallback['items'][0]['id']=='note'
        logging['sidecarOutageLexical']=True
        outage=time.monotonic()
        edit=change('note','edit_record_text',1,{'text':'私人记录','just':True})
        assert api('sync',{**heads,'command':edit},phone)['receipt']['status']=='committed'
        assert counts()=='1|2|0'
        assert api('media',{'id':'note','v':2},desktop)['files'][0]['url']==url
        api('media',{'id':'note','v':1},phone,400)
        assert not api('recall',{'query':'私人记录'},phone)['items']
        logging['permissionAndMedia']=True
        launch('prism-embedding')
        restore=change('note','edit_record_text',2,{'text':text,'just':False})
        api('sync',{**heads,'command':restore},phone)
        waitReady()
        assert api('recall',query,phone)['retrieval']=='hybrid'
        logging['secondsFromFallbackThroughReindex']=round(time.monotonic()-outage,2)
        assert counts()=='1|3|1'
        logging['reenabledAndReindexed']=True
        api('sync',{'command':{'id':str(uuid.uuid4()),'purge':'note'}},desktop)
        assert counts()=='0|0|0'
        api('media',{'id':'note','v':3},phone,400)
        deleted=api('sync',{**heads,'purgeAfter':''},phone)
        assert [o['id'] for o in deleted['purges']]==['note'] and not deleted['morePurges']
        assert deleted['purgeAfter']
        compose('stop','core')
        launch('core')
        resumed=api('sync',{**heads,'cursor':deleted['cursor'],'purgeAfter':deleted['purgeAfter']},phone)
        assert not resumed['purges'] and resumed['purgeAfter']==deleted['purgeAfter'] and not resumed['rows']
        assert [o['id'] for o in api('sync',{'cursor':deleted['cursor']},desktop)['purges']]==['note']
        logging['incrementalPurgeAfterRestartAndLegacyReplay']=True
        api('revoke',{'id':second['id']},desktop)
        for path in ('sync','media','recall'):api(path,{},phone,403)
        logging.update(lastMediaReferenceRemoved=True,revokedDeviceDenied=True)
        print(json.dumps(logging,ensure_ascii=False,indent=2))
        (ROOT/'evidence/assistant-next/paired-compose.json').write_text(json.dumps(logging,indent=2)+'\n',encoding='utf8')
    finally:
        compose('down','--volumes')
