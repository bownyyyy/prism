// Destructive test operations target only the newly created disposable local container.
import {execFileSync} from 'node:child_process'
import {randomUUID} from 'node:crypto'
import {setTimeout as wait} from 'node:timers/promises'
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'
import assert from 'node:assert/strict'
import {database} from '../core/database.mjs'
import {openStorage} from '../core/storage.mjs'
import {invoke} from '../core/gateway.mjs'

const password=randomUUID(),tag='prism-storage-qa-'+randomUUID()
const docker=(...args)=>execFileSync('docker',args,{env:{...process.env,POSTGRES_PASSWORD:password},
  encoding:'utf8',timeout:120000}).trim()
assert.equal(docker('context','show'),'desktop-linux')
assert.equal(docker('info','--format','{{.Name}}'),'docker-desktop')
const count=Number(process.argv[2]||12000)
assert.ok(Number.isSafeInteger(count)&&count>=1000&&count<=100000)
const previous=process.argv[3]?(await import(new URL('core/database.mjs',pathToFileURL(resolve(process.argv[3])+'/')))).database:undefined
const stats={node:process.version,records:count,versions:4,images:96,bytes:96*1024,
  environment:'isolated local PostgreSQL 18, synthetic, no inference'}
const elapsed=t=>Math.round((performance.now()-t)*100)/100
const mb=b=>Math.round(b/10485.76)/100
const sql=q=>docker('exec',tag,'psql','-U','postgres','-Atc',q)
const img=i=>'data:image/png;base64,'+Buffer.alloc(stats.bytes,i).toString('base64')
const cid=docker('run','--rm','-d','--pull=never','--name',tag,'--tmpfs','/var/lib/postgresql:rw','-e','POSTGRES_PASSWORD','-p','127.0.0.1::5432','postgres:18')
assert.match(cid,/^[a-f0-9]{64}$/)
let db
try{
  const address=docker('port',tag,'5432/tcp')
  assert.match(address,/^127\.0\.0\.1:\d+$/)
  const url='postgresql://postgres:'+password+'@'+address+'/postgres'
  const seed=previous??database
  for(let i=0;i<80;i++){
    try{db=await seed({url});break}catch(err){if(i===79)throw err;await wait(200)}
  }
  stats.postgres=sql('SHOW server_version')
  const start=performance.now()
  for(let i=0;i<count;i+=100){
    await db.tx(t=>{
      for(let j=i;j<Math.min(i+100,count);j++){
        const pic=j<stats.images?{photo:img(j)}:{}
        for(let v=0;v<stats.versions;v++)
          t.put('record',{text:(j%43===0?'江边远足':('合成资料 '+j))+' 第'+(v+1)+'版',...pic},'r'+j,{author:'user'})
      }
    })
  }
  stats.seedMs=elapsed(start)
  const cursor=await db.tx(t=>t.read('cursor'))
  assert.equal(cursor,count*stats.versions*2)
  await db.close();db=null
  async function open(factory){
    global.gc()
    const base=process.memoryUsage().heapUsed,clock=performance.now()
    db=await factory({url})
    const reopenMs=elapsed(clock)
    global.gc()
    const heapMiB=mb(process.memoryUsage().heapUsed-base)
    const at=performance.now()
    for(let i=0;i<20;i++)await db.tx(t=>{
      assert.equal(t.get('r'+(i*37)).v,4)
      assert.equal(t.history('r'+(i*37)).length,4)
    })
    return {reopenMs,heapMiB,history20Ms:elapsed(at)}
  }
  if(previous){
    stats.before=await open(previous)
    await db.close();db=null
    const migration=performance.now()
    db=await database({url})
    stats.migrateMs=elapsed(migration)
    await db.close();db=null
  }
  stats.current=await open(database)
  stats.resident=db.residency()
  assert.equal(stats.resident.revisions,count)
  assert.equal(stats.resident.logs,0)
  assert.equal((await db.page(cursor)).rows.length,0)
  assert.equal(Number(sql('SELECT count(*) FROM prism_media')),stats.images)
  assert.equal(Number(sql('SELECT count(*) FROM prism_media_links')),stats.images*stats.versions)
  const sample=await db.tx(t=>t.original(t.read('rev/r11/2')))
  assert.equal(sample.data.photo,img(11))
  const readPage=async (compact,recent=false)=>{
    const start=performance.now()
    let pages=0,bytes=0,revisions=0,deferred=0,at=0
    const ids=new Set()
    for(;;){
      const p=await db.page(at,undefined,compact,recent)
      assert.equal(p.rows.length<=(compact?600:150),true)
      assert.ok(p.cursor>at||!p.more)
      pages++
      bytes+=Buffer.byteLength(JSON.stringify(p))
      for(const [key,o] of p.rows){
        if(!key.startsWith('rev/'))continue
        revisions++
        if(compact){
          assert.equal(o.v,4)
          assert.equal(o.data.photo,undefined)
          if(o.deferred)deferred++
        }else if(+o.id.slice(1)<stats.images)assert.equal(o.data.photo,img(+o.id.slice(1)))
        assert.ok(!ids.has(key));ids.add(key)
      }
      at=p.cursor
      if(!p.more)break
    }
    assert.equal(revisions,compact?count:count*4)
    assert.equal(deferred,compact?stats.images:0)
    assert.equal(at,cursor)
    return {pages,MiB:mb(bytes),ms:elapsed(start),revisions,deferred}
  }
  stats.full=await readPage(false)
  stats.allActivity=await readPage(true)
  stats.phone=await readPage(true,true)
  assert.ok(stats.phone.MiB<stats.allActivity.MiB)
  const then=performance.now()
  await db.tx(t=>t.cascade('r13'))
  stats.purgeMs=elapsed(then)
  assert.equal(Number(sql('SELECT count(*) FROM prism_media')),stats.images-1)
  const hits=await db.tx(t=>invoke(t,{name:'search_memory',args:{type:'record',query:'江边远足'},run:{kind:'chat',policy:1},operationId:'read'}))
  assert.equal(hits.count,Math.ceil(count/43))
  await db.tx(t=>{for(let i=0;i<1600;i++)t.put('botstate',{key:'run/'+i},'run:'+i)})
  await db.tx(t=>t.purgePrivate())
  assert.equal(await db.tx(t=>t.list('botstate').length),0)
  await db.close();db=null
  const rollback=performance.now()
  db=await openStorage({url},true)
  await db.close();db=null
  assert.equal(Number(sql('SELECT count(*) FROM prism_media')),0)
  assert.equal(Number(sql("SELECT count(*) FROM prism_rows WHERE key LIKE 'rev/r13/%'")),1)
  stats.rollbackMs=elapsed(rollback)
  if(previous){
    db=await previous({url})
    assert.equal(await db.tx(t=>t.get('r11').data.photo),img(11))
    assert.equal(await db.tx(t=>t.get('r13')),undefined)
    assert.equal(await db.tx(t=>t.list('record').length),count-1)
    stats.legacyReadAfterRollback=true
  }
  console.log(JSON.stringify(stats,null,2))
}finally{try{await db?.close()}finally{docker('rm','-f',cid)}}
