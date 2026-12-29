// Compare hot-path behavior and a local restart under the same workload.
// Use a disposable file so historical revisions actually have to be reopened.
import {mkdtemp,rm,stat} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {resolve,join} from 'node:path'
import {pathToFileURL} from 'node:url'
import assert from 'node:assert/strict'
const root=process.argv[2]?pathToFileURL(resolve(process.argv[2])+'/'):new URL('../',import.meta.url)
const {database}=await import(new URL('core/database.mjs',root))
const {schedule,state,setState}=await import(new URL('bot/work.mjs',root))
const {invoke,visible}=await import(new URL('core/gateway.mjs',root))
const {createRuntime}=await import(new URL('bot/runtime.mjs',root))
const dir=await mkdtemp(join(tmpdir(),'prism-runtime-')),sqlite=join(dir,'test.sqlite')
const workload={records:8000,completed:4000,images:96,imageBytes:96*1024,leaseUpdates:200}
const result={environment:'SQLite disposable file, synthetic content, no network',node:process.version,workload}
const round=n=>Math.round(n*1000)/1000
async function measure(task,n=24){
  const samples=[]
  for(let i=0;i<n+4;i++){
    const start=performance.now()
    await task(i)
    if(i>=4)samples.push(performance.now()-start)
  }
  samples.sort((a,b)=>a-b)
  return {p50Ms:round(samples[Math.floor(n*.5)]),p95Ms:round(samples[Math.floor(n*.95)])}
}
const now=Date.parse('2026-12-27T12:00:00Z')
let db,rt
try{
  db=await database({sqlite})
  for(let start=0;start<workload.records;start+=100){
    await db.tx(tx=>{
      if(!start)tx.put('conversation',{title:'历史对话'},'chat')
      for(let i=start;i<start+100;i++){
        const photo=i<workload.images?'data:image/png;base64,'+Buffer.alloc(workload.imageBytes,i).toString('base64'):undefined
        tx.put('record',{text:'合成手记 '+i+' '+(i%50===0?'湖边笔记':'散步'),photo},'r'+i,{author:'user'})
        if(i<workload.completed){
          tx.put('message',{conversationId:'chat',role:'user',text:'历史消息 '+i},'m'+i,{author:'user'})
          tx.put('work',{kind:'chat',messageId:'m'+i,sequence:i+1,conversationId:'chat',status:'completed',refs:[{id:'m'+i,v:1}]},'w'+i)
          tx.put('botstate',{key:'run/'+i,workId:'w'+i,refs:[{id:'m'+i,v:1}]},'s'+i)
        }
      }
    })
  }
  await db.tx(t=>{
    const refs=Array.from({length:200},(_,i)=>({id:'r'+i,v:1}))
    for(let i=0;i<workload.leaseUpdates;i++)setState(t,'run/heartbeat',{refs,leaseUntil:new Date(now+i*1000).toISOString()})
  })
  await db.close()
  db=null
  result.fileMiB=round((await stat(sqlite)).size/1048576)
  global.gc?.()
  const before=process.memoryUsage().heapUsed,start=performance.now()
  db=await database({sqlite})
  result.reopenMs=round(performance.now()-start)
  global.gc?.()
  result.heapIncreaseMiB=round((process.memoryUsage().heapUsed-before)/1048576)
  result.leaseRevisions=await db.tx(t=>t.history(state(t,'run/heartbeat').id).length)
  const runner={enabled:true,forget:async()=>{},turn:async()=>({text:'已读'})}
  rt=createRuntime({tx:db.tx,invoke,visible,policy:()=>1,runner,clock:()=>now})
  result.idleTick=await measure(()=>rt.tick(),60)
  result.schedule=await measure(()=>db.tx(t=>schedule(t,{visible,now})),60)
  result.search=await measure(i=>db.tx(t=>{
    const answer=invoke(t,{name:'search_memory',args:{query:'湖边笔记',type:'record'},run:{kind:'chat',policy:1},operationId:'search'+i})
    assert.equal(answer.items.length,16)
  }))
  result.chat=await measure(async i=>{
    const w=await db.tx(t=>rt.accept(t,t.put('message',{conversationId:'chat',role:'user',text:'短消息 '+i},undefined,{author:'user'})))
    await rt.tick()
    await rt.idle()
    assert.equal((await db.tx(t=>t.get(w.id))).data.status,'completed')
  })
  await rt.stop()
  console.log(JSON.stringify(result,null,2))
}finally{
  await db?.close()
  await rm(dir,{recursive:true,force:true})
}
