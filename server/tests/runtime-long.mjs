// Measure real assistant provenance chains, not just a bulk import of user rows.
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'
import {strict as assert} from 'node:assert'
const root=process.argv[2]?pathToFileURL(resolve(process.argv[2])+'/'):new URL('../',import.meta.url)
const {database}=await import(new URL('core/database.mjs',root))
const {createRuntime}=await import(new URL('bot/runtime.mjs',root))
const {invoke,visible,policy}=await import(new URL('core/gateway.mjs',root))
const db=await database({sqlite:':memory:'}),list=[]
const runner={enabled:true,forget:async()=>{},turn:async input=>{
  list.at(-1).length=input.text.length
  list.at(-1).reuse=input.reuse
  return {text:'已收到。'}
}}
const rt=createRuntime({tx:db.tx,invoke,policy,visible,runner,clock:()=>Date.parse('2026-12-27T09:00Z')})
try{
  await db.tx(t=>t.put('conversation',{title:'QA'},'chat',{author:'user'}))
  for(let i=1;i<=600;i++){
    const start=performance.now()
    list.push({i})
    const id=await db.tx(t=>rt.accept(t,t.put('message',{conversationId:'chat',role:'user',text:'今天的手记'+i},undefined,{author:'user'})).id)
    await rt.tick()
    await rt.idle()
    list.at(-1).ms=+(performance.now()-start).toFixed(3)
    assert.equal(await db.tx(t=>t.get(id).data.status),'completed')
  }
  const summary=items=>{
    const x=items.map(o=>o.ms).sort((a,b)=>a-b)
    return {n:x.length,p50Ms:x[Math.floor(x.length*.5)],p95Ms:x[Math.floor(x.length*.95)],maxMs:x.at(-1)}
  }
  const rotated=list.filter(o=>!o.reuse&&o.i>1)
  assert.equal(rotated.length,24)
  assert.equal(await db.tx(t=>t.list('message').length),1200)
  console.log(JSON.stringify({environment:'SQLite :memory:, synthetic replies, no model or network',turns:list.length,
    first60:summary(list.slice(0,60)),last60:summary(list.slice(-60)),rotations:summary(rotated),samples:rotated},null,2))
}finally{await rt.stop();await db.close()}
