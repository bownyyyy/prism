// Compare two protocol choices against one isolated snapshot, including
// serialized marker metadata. No network traffic to the production service.
import assert from 'node:assert/strict'
import {start} from '../core/service.mjs'
import {Store} from '../app/store.js'
import {seedMarkers} from './purge-data.mjs'
const n=Number(process.argv[2]??10000)
assert.ok(Number.isSafeInteger(n)&&n>=1000&&n<=50000)
const current=Math.floor(n/2)
const service=await start({sqlite:':memory:',runner:{enabled:false}})
const db=service.db
const bytes=o=>Buffer.byteLength(JSON.stringify(o))
async function measure(compact,delta){
  let cursor=0,ack=delta?'':undefined
  const result={pages:0,dataRows:0,markersSent:0,bytes:0,maxMarkers:0,maxBytes:0,emptyPollBytes:0}
  const seen=new Set()
  for(;;){
    const p=await db.page(cursor,null,compact,compact,ack)
    result.pages++
    result.dataRows+=p.rows.length
    result.markersSent+=p.purges.length
    const size=bytes(p)
    result.bytes+=size
    result.maxMarkers=Math.max(result.maxMarkers,p.purges.length)
    result.maxBytes=Math.max(result.maxBytes,size)
    if(delta){
      for(const m of p.purges){assert.ok(!seen.has(m.id));seen.add(m.id)}
      assert.ok(p.purges.length<=512)
      if(p.rows.length)assert.equal(seen.size,n)
      if(p.morePurges)assert.equal(p.cursor,cursor)
      if(p.more)assert.ok(p.cursor>cursor||p.purgeAfter!==ack)
      ack=p.purgeAfter
    }else assert.equal(p.purges.length,n)
    cursor=p.cursor
    if(!p.more)break
  }
  const empty=await db.page(cursor,null,compact,compact,ack)
  assert.equal(empty.rows.length,0)
  assert.equal(empty.purges.length,delta?0:n)
  result.emptyPollBytes=bytes(empty)
  if(delta)assert.equal(seen.size,n)
  else assert.ok(result.markersSent>n)
  return result
}
try{
  await service.runtime.stop()
  await db.tx(t=>seedMarkers(t,n))
  await db.tx(t=>{
    for(let i=0;i<current;i++)t.put('record',{text:'未删除的样本 '+i},'active:'+i,{author:'user'})
  })
  const report={node:process.version,synthetic:true,erased:n,current,scope:'Serialized db.page responses, including old tombstone rows. No TLS, HTTP or model. Client uses memory disk and real loopback HTTP.'}
  for(const [kind,compact] of [['desktop',false],['mobile',true]]){
    const legacy=await measure(compact,false),incremental=await measure(compact,true)
    assert.equal(legacy.dataRows,incremental.dataRows)
    assert.ok(incremental.bytes<legacy.bytes)
    report[kind]={legacy,incremental}
  }
  const saved=new Map()
  const client=await new Store().init({load:()=>({}),write:({put,remove})=>{
    for(const key of remove)saved.delete(key)
    for(const [k,o] of Object.entries(put))saved.set(k,o)
  }})
  const before=performance.now()
  try{await client.pair(service.origin,(await service.invite()).code,'test')}finally{client.stop()}
  const ms=Math.round(performance.now()-before)
  const persisted=[...saved.keys()].filter(k=>k.startsWith('purge/')).length
  assert.equal(persisted,n)
  assert.equal(client.list('record').length,current)
  assert.ok(saved.get('purgeAfter'))
  await db.tx(t=>t.cascade('active:100'))
  const page=await db.page(saved.get('cursor'),null,false,false,saved.get('purgeAfter'))
  assert.deepEqual(page.purges.map(o=>o.id),['active:100'])
  await client.sync()
  assert.equal(client.get('active:100'),undefined)
  assert.equal(client.list('record').length,current-1)
  report.loopbackClient={elapsedMs:ms,persisted,extraPurgeReceived:page.purges.length,extraPurgeApplied:true}
  console.log(JSON.stringify(report,null,2))
}finally{await service.close()}
