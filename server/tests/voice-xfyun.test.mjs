import {test} from 'node:test'
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {once} from 'node:events'
import {start} from '../core/service.mjs'
import {createHash} from 'node:crypto'
import {writeFileSync,unlinkSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {
  PROVIDER,ENDPOINT,HOST,FRAME_BYTES,FRAME_MS,SESSION_MS,TICKET_MS,BUSINESS,readXfyunCredentials,
  signUrl,validateSignedUrl,issueTicket,validateTicket,buildFrame,pcmFrames,WpgsAssembler,
  DraftSpan,errorMessage,acceptResponse,createVoiceHandler
} from '../core/xfyun.mjs'
const fixture=Object.freeze({appId:'fixture-app',apiKey:'fixture-key',apiSecret:'fixture-secret'})
const goldenTime=1798461000000
const sample=i=>{
  const pcm=Buffer.alloc(FRAME_BYTES)
  for(let j=0;j<pcm.length;j++)pcm[j]=(j+13*i)&255
  return pcm
}
const part=(sn,words,rg,ls=false)=>({sn,pgs:rg?'rpl':'apd',...(rg?{rg}:{}),ls,
  ws:words.map(w=>({cw:[{w},{w:'忽略备选'}]}))})


const vars={
  PRISM_XFYUN_APP_ID:fixture.appId,PRISM_XFYUN_API_KEY:fixture.apiKey,PRISM_XFYUN_API_SECRET:fixture.apiSecret
}
const testSecret=k=>vars[k]

test('RFC1123 GMT + HMAC-SHA256 matches an independent golden URL',()=>{
  const goldenUrl=signUrl(fixture,goldenTime)
  assert.ok(createHash('sha256').update(goldenUrl).digest('hex')==='eb23621a3673e16d274a2e5326688deac5ace86efa3c8620068ef50462ce8840')
  assert.ok(signUrl(fixture,new Date(goldenTime+950))===goldenUrl)
  assert.equal(validateSignedUrl(goldenUrl,fixture,goldenTime),true)
  const u=new URL(goldenUrl)
  assert.equal(u.searchParams.get('date'),'Mon, 28 Dec 2026 12:30:00 GMT')
  assert.equal(Buffer.from(u.searchParams.get('authorization'),'base64').toString(),
    'api_key="fixture-key", algorithm="hmac-sha256", headers="host date request-line", signature="0nHkV4FBu+jXH67tVZM4Ixp1gePagtJmPl0pGET11a0="')
  assert.equal(u.origin+u.pathname,ENDPOINT)
  assert.equal(u.searchParams.get('host'),HOST)
})

test('URL and ticket tampering, credentials, future and expired dates fail closed',()=>{
  const t=issueTicket(fixture,goldenTime+999)
  assert.equal(t.issuedAt,goldenTime)
  assert.equal(t.expiresAt,goldenTime+TICKET_MS)
  assert.ok(validateTicket(t,fixture,goldenTime+TICKET_MS-1))
  for(const at of [goldenTime-1,t.expiresAt,NaN,Infinity]){
    assert.equal(validateSignedUrl(t.url,fixture,at),false)
    assert.equal(validateTicket(t,fixture,at),false)
  }
  for(const url of [null,'',t.url+'#',t.url+'&host='+HOST,t.url.replace('wss:','ws:'),
    t.url.replace(HOST,'other.invalid'),t.url.replace('v2/iat','v2/else'),
    t.url.replace('YXBp','XXBp'),t.url.replace('Mon','Tue'),t.url+'x'.repeat(2100)]){
    assert.equal(validateSignedUrl(url,fixture,goldenTime),false)
  }
  for(const change of [{appId:'other'},{expiresAt:t.expiresAt+1},{issuedAt:t.issuedAt-1},
    {business:{...BUSINESS,domain:'other'}},{business:{...BUSINESS,extra:1}}]){
    assert.equal(validateTicket({...t,...change},fixture,goldenTime),false)
  }
  assert.equal(validateTicket(t,{...fixture,apiSecret:'wrong'},goldenTime),false)
  for(const c of [null,{}, {...fixture,apiKey:'bad"key'}, {...fixture,appId:'bad\napp'}]){
    assert.throws(()=>signUrl(c,goldenTime),/听写设置/)
  }
})

test('env and *_FILE use matching precedence, including broken mount and partial configuration',t=>{
  const file=join(tmpdir(),'prism-voice-test-'+process.pid)
  writeFileSync(file,'  '+fixture.apiSecret+'\n',{flag:'wx'})
  t.after(()=>unlinkSync(file))
  const mock={...vars,PRISM_XFYUN_API_SECRET:'wrong',PRISM_XFYUN_API_SECRET_FILE:file}
  const previous=new Map()
  for(const k of Object.keys(vars))for(const key of [k,k+'_FILE']){
    previous.set(key,process.env[key])
    if(mock[key]==null)delete process.env[key]
    else process.env[key]=mock[key]
  }
  try{
    assert.deepEqual(readXfyunCredentials(),fixture)
    process.env.PRISM_XFYUN_API_SECRET_FILE=file+'.missing'
    assert.equal(readXfyunCredentials(),null)
    delete process.env.PRISM_XFYUN_API_SECRET_FILE
    process.env.PRISM_XFYUN_API_SECRET=fixture.apiSecret
    assert.deepEqual(readXfyunCredentials(),fixture)
    delete process.env.PRISM_XFYUN_APP_ID
    assert.equal(readXfyunCredentials(),null)
  }finally{
    for(const [k,v] of previous)if(v==null)delete process.env[k];else process.env[k]=v
  }
  assert.equal(readXfyunCredentials(()=>{throw Error('hidden')}),null)
})

test('WPGS uses cw[0], preserves punctuation, whitespace and mixed English, replaces inclusive rg',()=>{
  const a=new WpgsAssembler()
  assert.equal(a.accept(part(0,['今','天'])),'今天')
  assert.equal(a.accept(part(1,['想'])),'今天想')
  assert.equal(a.accept(part(2,['写 prism'])),'今天想写 prism')
  assert.equal(a.accept(part(3,['试',' Prism'],[1,2])),'今天试 Prism')
  assert.equal(a.accept(part(4,['。'])),'今天试 Prism。')
  assert.equal(a.accept(part(5,['用 Prism'],[3,3])),'今天。用 Prism')
  assert.equal(a.accept(part(6,['明天再试。'],[0,5])),'明天再试。')
  assert.equal(a.accept({ls:true}),'明天再试。')
  assert.equal(a.accept({ls:true,ws:[]}),'明天再试。')
})

test('late appends and late replacements never resurrect superseded hypotheses',()=>{
  const events=[part(1,['A']),part(2,['b']),part(3,['c']),part(4,['D'],[2,3]),part(5,['E'],[4,4]),part(10,['!'])]
  // Replay all 720 arrival permutations including duplicate deliveries.
  function permute(prefix,rest){
    if(rest.length)return rest.forEach((e,i)=>permute([...prefix,e],rest.filter((_,j)=>i!==j)))
    const a=new WpgsAssembler()
    for(const e of prefix){a.accept(e);a.accept(e)}
    assert.equal(a.text,'AE!')
    a.accept(part(1,['a']))
    assert.equal(a.text,'aE!')
  }
  permute([],events)
})

test('malformed input is atomic, missing pgs is an append, errors retain text',()=>{
  const a=new WpgsAssembler()
  a.accept({sn:10,ws:[{cw:[{w:'原文'}]}]})
  for(const e of [{},part(-1,['x']),part(2,['x'],[2,1]),part(1,['x'],[1]),
    part(2,['x'],[1,2.1]),{sn:1,ws:[{cw:[]}]},{sn:1,ws:[{}]},
    {...part(1,['x']),pgs:'other'},part(1,['x'.repeat(262145)])]){
    assert.throws(()=>a.accept(e))
    assert.equal(a.text,'原文')
  }
  assert.deepEqual(acceptResponse(a,{code:0,data:{status:2}}),{text:'原文',final:true})
  assert.equal(acceptResponse(a,{code:0,data:{result:{ls:true}}}).final,true)
  assert.equal(acceptResponse(a,{code:11201,message:'do not reflect'}).text,'原文')
  assert.throws(()=>acceptResponse(a,{data:{status:2}}))
})

test('editor patches touch only this insertion, preserve surrounding text and detach on edits',()=>{
  const span=new DraftSpan('🚲前后',3)
  let current='🚲前后'
  for(const words of ['先','先歇一会','休息','休息。']){
    const p=span.patch(current,words)
    current=current.slice(0,p.start)+p.words+current.slice(p.end)
    assert.equal(current,'🚲前'+words+'后')
  }
  assert.equal(span.patch(current+'手改','迟到的字'),null)
  assert.equal(span.patch(current,'迟到的字'),null)
  assert.throws(()=>new DraftSpan('🚲',1))
  const old=new DraftSpan('草稿',0)
  old.detach()
  assert.equal(old.patch('草稿','迟到的字'),null)
})

test('16 kHz signed little-endian mono produces 1280 bytes/40 ms, tail padded only once',()=>{
  assert.equal(FRAME_BYTES,16000*2*FRAME_MS/1000)
  assert.equal(FRAME_MS,40)
  assert.equal(SESSION_MS,55000)
  const pcm=Buffer.concat([sample(1),sample(2),Buffer.from([0,128])])
  const frames=[...pcmFrames(pcm,fixture.appId)]
  assert.deepEqual(frames.map(f=>f.data.status),[0,1,1,2])
  assert.deepEqual(frames[0].business,{language:'zh_cn',domain:'iat',accent:'mandarin',dwa:'wpgs',ptt:1,vad_eos:2500})
  assert.deepEqual(frames[0].common,{app_id:fixture.appId})
  for(const f of frames.slice(1))assert.deepEqual(Object.keys(f),['data'])
  assert.deepEqual(frames.at(-1),{data:{status:2,format:'audio/L16;rate=16000',encoding:'raw',audio:''}})
  const back=Buffer.concat(frames.map(f=>Buffer.from(f.data.audio,'base64')))
  assert.equal(back.length,FRAME_BYTES*3)
  assert.ok(back.subarray(0,pcm.length).equals(pcm))
  assert.ok(back.subarray(pcm.length).every(b=>b===0))
  assert.equal([...pcmFrames(Buffer.alloc(SESSION_MS/FRAME_MS*FRAME_BYTES),fixture.appId)].length,1376)
  for(const size of [0,1,SESSION_MS/FRAME_MS*FRAME_BYTES+2])assert.throws(()=>[...pcmFrames(Buffer.alloc(size),fixture.appId)])
  for(const args of [[0,sample(1)],[1,Buffer.alloc(2)],[2,sample(0)],[3,sample(1)]])assert.throws(()=>buildFrame(...args))
})

test('all requested codes offer a quiet fallback without vendor detail',()=>{
  const messages=[10105,10106,10107,10163,10165,10313,11200,11201].map(errorMessage)
  assert.equal(new Set(messages).size,8)
  for(const msg of [...messages,errorMessage(123456)]){
    assert.match(msg,/^草稿还在。.+可以直接输入文字。$/)
    assert.doesNotMatch(msg,/[\dA-Za-z]/)
  }
  assert.match(errorMessage(11201),/今天/)
  assert.match(errorMessage(10105),/授权/)
  assert.match(errorMessage(10165),/没有传完整/)
  assert.match(errorMessage(10313),/应用编号/)
})

async function controlPlane(t,options={}){
  const rows=new Map(),device={paired:true}
  let calls=0
  const handle=createVoiceHandler({
    tx:fn=>fn({read:k=>rows.get(k),set:(k,v)=>rows.set(k,v)}),
    authenticate:(_,token)=>{
      calls++
      if(token!=='test-device'||!device.paired)throw Object.assign(new Error('hidden'),{code:'denied'})
      return 'device-id'
    },
    secret:testSecret,now:()=>goldenTime,...options
  })
  const server=createServer(async(req,res)=>{
    if(!await handle(req,res)){res.writeHead(404);res.end('{}')}
  })
  server.listen(0,'127.0.0.1')
  await once(server,'listening')
  t.after(()=>new Promise(resolve=>server.close(resolve)))
  const get=async(path='status',{method=path==='status'?'GET':'POST',token='test-device',
    type='application/json',body=method==='POST'?'{}':undefined}={})=>{
    const res=await fetch('http://127.0.0.1:'+server.address().port+'/api/voice/'+path,
      {headers:{...(token?{Authorization:'Bearer '+token}:{}),'Content-Type':type},method,body})
    const raw=await res.text()
    assert.ok(!raw.includes(fixture.apiSecret)&&!raw.includes(fixture.apiKey)&&!raw.includes('hidden'))
    return {status:res.status,headers:res.headers,body:JSON.parse(raw)}
  }
  return {rows,device,get,calls:()=>calls}
}
const issue='xfyun/ticket'
test('paired GET and POST only, status has no secrets, no stored tickets and no admin bypass',async t=>{
  const {rows,device,get}=await controlPlane(t)
  for(const path of ['status',issue]){
    for(const token of ['','bad','admin'])assert.equal((await get(path,{token})).status,403)
    assert.equal((await get(path,{method:path===issue?'GET':'POST'})).status,405)
    assert.equal((await get(path+'?x')).status,404)
  }
  const s=await get()
  assert.equal(s.status,200)
  assert.deepEqual(s.body,{configured:true,provider:'xfyun_iat_v2'})
  assert.equal(s.headers.get('cache-control'),'private, no-store')
  assert.equal(rows.size,0)
  const ok=await get(issue)
  assert.equal(ok.status,200)
  assert.deepEqual(Object.keys(ok.body).sort(),['appId','business','expiresAt','issuedAt','url'])
  assert.equal(ok.headers.get('referrer-policy'),'no-referrer')
  assert.ok(validateTicket(ok.body,fixture,goldenTime))
  assert.ok(ok.body.url===signUrl(fixture,goldenTime))
  assert.deepEqual([...rows.values()],[{day:Math.floor((goldenTime+28800000)/86400000),count:1}])
  device.paired=false
  assert.equal((await get(issue)).status,403)
  assert.equal((await get()).status,403)
  assert.equal([...rows.values()][0].count,1)
})

test('audio, custom business, oversized bodies and wrong types rejected without issuing a ticket',async t=>{
  const {get,rows}=await controlPlane(t)
  for(const options of [{body:''},{body:'  '},{type:'audio/L16'},{body:'{"audio":"xxx"}'},{body:'{"business":{}}'},
    {body:'[]'},{body:'{invalid}'},{body:' '.repeat(129)},{body:'null'}]){
    assert.equal((await get(issue,options)).status,400)
  }
  assert.equal(rows.size,0)
  assert.equal((await get(issue,{body:' {  }\n'})).status,200)
})
test('disabled or unreadable secrets reveal no configuration details',async t=>{
  const service=await controlPlane(t,{secret:()=>{throw Error('hidden')}})
  assert.deepEqual((await service.get()).body,{configured:false,provider:PROVIDER})
  assert.equal((await service.get(issue)).status,503)
  assert.equal(service.rows.size,0)
})
test('daily reservation is atomic, resets at China midnight and survives clock rollback',async t=>{
  let now=Date.parse('2026-12-28T15:59:59.900Z')
  const {get,rows}=await controlPlane(t,{dailyLimit:2,now:()=>now})
  const replies=await Promise.all(Array.from({length:8},()=>get(issue)))
  assert.equal(replies.filter(r=>r.status===200).length,2)
  assert.equal(replies.filter(r=>r.status===429).length,6)
  assert.equal((await get()).status,200)
  now+=100
  assert.equal((await get(issue)).status,200)
  now-=100
  assert.equal((await get(issue)).status,200)
  now+=100
  assert.equal((await get(issue)).status,429)
  assert.equal(rows.size,1)
})

test('Prism service: CORS, pair, issue, sync isolation, revoke, quota, admin denied',async t=>{
  let configuredSecrets=false
  const output=[]
  for(const k of ['log','warn','error','info','debug'])t.mock.method(console,k,(...args)=>output.push(...args))
  const admin='only-a-test-admin'
  const service=await start({admin,voiceSecret:k=>configuredSecrets?testSecret(k):undefined,sqlite:':memory:',runner:{enabled:false},runtimeOptions:{intervalMs:60000}})
  t.after(()=>service.close())
  const request=async(path,token,method='POST',body={})=>{
    const res=await fetch(service.origin+'/api/'+path,{method,headers:{
      'Content-Type':'application/json',Origin:'https://prism.local',
      ...(token?{Authorization:'Bearer '+token}:{})
    },body:method==='POST'?JSON.stringify(body):undefined})
    const data=method==='OPTIONS'?null:await res.json()
    return {status:res.status,headers:res.headers,data}
  }
  const status='voice/status',issue='voice/xfyun/ticket'
  assert.equal((await request(status,null,'GET')).status,403)
  assert.equal((await request(issue,null)).status,403)
  assert.equal((await request(issue,admin)).status,403)
  const preflight=await request(status,null,'OPTIONS')
  assert.equal(preflight.status,204)
  assert.equal(preflight.headers.get('access-control-allow-methods'),'GET,POST,OPTIONS')
  const {token,id}=(await request('pair',null,'POST',await service.invite())).data
  assert.ok(token&&id)
  assert.deepEqual((await request(status,token,'GET')).data,{configured:false,provider:'xfyun_iat_v2'})
  assert.equal((await request(issue,token)).status,503)
  configuredSecrets=true
  const before=(await request('sync',token)).data
  for(const path of [issue,status]){
    assert.equal((await request(path,admin,path===issue?'POST':'GET')).status,403)
    assert.equal((await request(path,token,path===issue?'GET':'POST')).status,405)
  }
  const configured=await request(status,token,'GET')
  assert.deepEqual(configured.data,{configured:true,provider:'xfyun_iat_v2'})
  const t1=await request(issue,token)
  assert.equal(t1.status,200)
  assert.ok(validateTicket(t1.data,fixture))
  assert.equal(t1.headers.get('cache-control'),'private, no-store')
  assert.equal((await request(issue,token,'POST',{audio:'reject'})).status,400)
  const after=(await request('sync',token)).data
  assert.equal(before.cursor,after.cursor)
  assert.ok(!/private\/voice|fixture-(app|secret|key)|authorization=|iat-api/.test(JSON.stringify(after)))
  assert.equal((await request('revoke',admin,'POST',{id})).status,200)
  assert.equal((await request(issue,token)).status,403)
  assert.equal((await request(status,token,'GET')).status,403)
  assert.equal((await request('sync',token)).status,403)
  const auth2=(await request('pair',null,'POST',await service.invite())).data.token
  await service.db.tx(tx=>{
    const key='private/voice/xfyun-iat-v2',row=tx.read(key)
    assert.deepEqual(Object.keys(row).sort(),['count','day'])
    assert.equal(row.count,1)
    tx.set(key,{day:row.day,count:499})
  })
  const batch=await Promise.all(Array.from({length:6},()=>request(issue,auth2)))
  assert.equal(batch.filter(x=>x.status===200).length,1)
  assert.equal(batch.filter(x=>x.status===429).length,5)
  assert.equal((await request(status,auth2,'GET')).status,200)
  assert.ok(!/private\/voice|fixture-(app|secret|key)|authorization=|iat-api/.test(JSON.stringify(output)))
})
