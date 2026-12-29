// Opt-in local Docker smoke test. Only talks to the disposable database it creates.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {randomUUID} from 'node:crypto'
import {setTimeout as delay} from 'node:timers/promises'
import {database} from '../core/database.mjs'
import {openStorage} from '../core/storage.mjs'
import {setState,state,schedule,control} from '../bot/work.mjs'
import {visible} from '../core/gateway.mjs'
import {committed,results} from '../bot/receipts.mjs'

for(const key of Object.keys(process.env))if(key.startsWith('PRISM_'))delete process.env[key]
const {start}=await import('../core/service.mjs')
const {Store}=await import('../app/store.js')
const password=randomUUID()
function docker(...args){
  return execFileSync('docker',args,{encoding:'utf8',timeout:30000,
    env:{...process.env,POSTGRES_PASSWORD:password}}).trim()
}
const name='prism-backend-test-'+randomUUID()
const container=docker('run','-d','--rm','--pull=never','--name',name,
  '--tmpfs','/var/lib/postgresql:rw','-e','POSTGRES_PASSWORD','-p','127.0.0.1::5432','postgres:18')
assert.match(container,/^[a-f0-9]{64}$/)
let db
try{
  const address=docker('port',container,'5432/tcp')
  assert.match(address,/^127\.0\.0\.1:\d+$/)
  const url='postgresql://postgres:'+password+'@'+address+'/postgres'
  for(let i=0;i<60;i++){
    try{db=await database({url});break}
    catch(e){if(i===59)throw e;await delay(250)}
  }
  assert.equal(await db.probe(),true)
  await assert.rejects(database({url}),/已有写入/)
  await db.tx(t=>{
    for(let i=0;i<200;i++)t.put('record',{text:'sample '+i},'r'+i)
    t.put('record',{text:'x'.repeat(1200000)},'big')
    setState(t,'thread/first',{refs:[]})
  })
  const before=await db.page(0)
  assert.equal(before.rows.length,150)
  assert.equal(before.more,true)
  await assert.rejects(db.tx(t=>{
    t.put('record',{text:'not committed'},'rollback')
    t.set('invalid-jsonb','\u0000')
  }),{code:'22P05'})
  await db.tx(t=>{assert.equal(t.get('rollback'),undefined);t.cascade('r100')})
  const delta=await db.page(0,null,true,true,'')
  assert.deepEqual(delta.purges.map(o=>o.id),['r100'])
  assert.ok(delta.purgeAfter)
  await db.close()
  db=await database({url})
  assert.deepEqual((await db.page(0,null,true,true,delta.purgeAfter)).purges,[])
  console.log('PASS PostgreSQL purge checkpoint reused after reopen, complete markers for legacy clients')
  await db.tx(t=>{
    assert.equal(t.get('rollback'),undefined)
    assert.equal(t.get('r100'),undefined)
    assert.equal(t.get('big').data.text.length,1200000)
    assert.equal(state(t,'thread/first').v,1)
    assert.equal(t.list('record').length,200)
  })
  const keys=[]
  for(let at=0;;){
    const page=await db.page(at)
    assert.equal(page.purges[0].id,'r100')
    keys.push(...page.rows.map(([key])=>key))
    if(!page.more)break
    at=page.cursor
  }
  assert.equal(keys.length,new Set(keys).size)
  const now=Date.parse('2026-12-27T08:00Z')
  await db.tx(t=>{
    const chat=t.put('conversation',{title:'restart QA'})
    const message=t.put('message',{role:'user',text:'请写一份文档',conversationId:chat.id},undefined,{author:'user'})
    t.put('work',{status:'running',kind:'chat',runId:'lease',messageId:message.id,conversationId:chat.id,
      refs:[{id:message.id,v:1}],attempts:1},'job')
    const target=t.put('artifact',{title:'draft',text:'survives restart',workId:'job',conversationId:chat.id},'result',
      {workId:'job',runId:'lease',operationId:'write',author:'bot'})
    const refs=[{id:target.id,v:target.v}]
    setState(t,'effect/write',{workId:'job',runId:'lease',targetId:target.id,version:target.v,status:'committed',refs})
    for(let i=0;i<4;i++)setState(t,'run/lease',{workId:'job',leaseUntil:new Date(now+i*1000).toISOString(),
      effects:true,refs,receipts:['write']})
    t.put('work',{status:'completed',kind:'automation',automationId:'auto',occurrence:'2026-12-27'},'period')
    assert.ok(t.hasOccurrence('auto','2026-12-27'))
    assert.deepEqual(t.activeWorks().map(w=>w.id),['job'])
  })
  await assert.rejects(db.tx(t=>{
    control(t,{workId:'job',action:'cancel',expected:1},now)
    assert.equal(t.activeWorks().length,0)
    t.set('rollback-projection','\u0000')
  }),{code:'22P05'})
  await db.tx(t=>assert.equal(t.activeWorks().length,1))
  await db.close()
  db=await database({url})
  await db.tx(t=>{
    assert.ok(t.hasOccurrence('auto','2026-12-27'))
    assert.equal(t.history(state(t,'run/lease').id).length,1)
    assert.equal(t.workForMessage(t.get('job').data.messageId).id,'job')
    assert.equal(t.chatTail(t.get('job').data.conversationId).id,'job')
    assert.equal(state(t,'run/lease').v,4)
    assert.equal(t.activeWorks().length,1)
    schedule(t,{visible,now:now+60000})
    const job=t.get('job')
    assert.equal(job.data.status,'paused')
    assert.deepEqual(t.unfinished().map(w=>w.id),['job'])
    assert.deepEqual(job.data.receipts,['write'])
    assert.equal(t.activeWorks().length,0)
    assert.equal(committed(t,'job','write','lease').target.id,'result')
    assert.equal(results(t,job,job.data.receipts,o=>visible(t,o))[0].current,true)
    t.put('artifact',{text:'owner edit'},'result',{author:'user'})
    assert.equal(results(t,job,job.data.receipts,o=>visible(t,o))[0].current,false)
  })
  console.log('PASS PostgreSQL projection rollback, lease compaction, reopen, recovery, receipts, manual revision and occurrence index')
  const img='data:image/png;base64,'+Buffer.alloc(128*1024,7).toString('base64')
  const scalar=sql=>Number(docker('exec',name,'psql','-U','postgres','-Atc',sql))
  await db.tx(t=>{
    for(let i=0;i<12;i++)t.put('record',{text:'history '+i,photo:img},'media-a',{author:'user'})
    t.put('record',{text:'second',photo:img},'media-b',{author:'user'})
  })
  assert.equal(scalar('SELECT count(*) FROM prism_media'),1)
  assert.equal(scalar('SELECT count(*) FROM prism_media_links'),13)
  const compact=[]
  for(let cursor=0;;){
    const page=await db.page(cursor,null,true)
    compact.push(...page.rows.filter(([k])=>k.startsWith('rev/media-')))
    if(!page.more)break
    cursor=page.cursor
  }
  assert.equal(compact.length,2)
  assert.equal(compact[0][1].v,12)
  assert.equal(compact[0][1].deferred.images,1)
  assert.equal(compact[0][1].data.photo,undefined)
  await assert.rejects(db.tx(t=>{t.cascade('media-b');t.set('broken','\u0000')}),{code:'22P05'})
  assert.equal(scalar('SELECT count(*) FROM prism_media_links'),13)
  const at=await db.tx(t=>t.read('cursor'))
  await db.close()
  db=await openStorage({url},true)
  assert.equal(scalar('SELECT count(*) FROM prism_media'),0)
  assert.equal(scalar("SELECT length(value->'data'->>'photo') FROM prism_rows WHERE key='rev/media-a/4'"),img.length)
  await db.close()
  db=await database({url})
  assert.equal(scalar('SELECT count(*) FROM prism_media'),1)
  assert.equal((await db.page(at)).rows.length,0)
  await db.tx(t=>{
    assert.equal(t.history('media-a').length,12)
    assert.equal(t.original(t.read('rev/media-a/4')).data.photo,img)
    t.cascade('media-a')
  })
  assert.equal(scalar('SELECT count(*) FROM prism_media_links'),1)
  await db.tx(t=>t.cascade('media-b'))
  assert.equal(scalar('SELECT count(*) FROM prism_media'),0)
  console.log('PASS PostgreSQL binary deduplication, rollback, inline downgrade, re-upgrade, stable cursor and final erasure')
  await db.close()
  db=null
  const service=await start({url,runner:{enabled:false}})
  const device=await new Store().init({load:()=>({}),write:()=>{}})
  try{
    await device.pair(service.origin,(await service.invite()).code,'synthetic')
    device.stop()
    const bad=await device.save('record',{text:'unrepresentable\u0000',just:true})
    const good=await device.save('record',{text:'valid',just:true})
    await device.sync()
    assert.equal(device.status.pending,0)
    assert.equal(device.status.conflicts[0].local.data.text,bad.data.text)
    await service.db.tx(t=>{
      assert.equal(t.get(bad.id),undefined)
      assert.equal(t.get(good.id).data.text,'valid')
    })
  }finally{device.stop();await service.close()}
  console.log('PASS PostgreSQL writer lock, batched commits, rollback, restart, pagination, state, deletion and rejected text recovery')
}finally{
  try{await db?.close()}finally{docker('rm','-f',container)}
}
