// Synthetic throughput benchmark. Seed deterministic precomputed unit vectors,
// not E1 quality evidence. Queries use the normal authorized retrieval path.
import {mkdtemp,rm,stat} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import assert from 'node:assert/strict'
import {database} from '../core/database.mjs'
import {invoke} from '../core/gateway.mjs'
import {decoded,signature,model} from '../core/local-embedding.mjs'
import {createHash} from 'node:crypto'
const temp=await mkdtemp(join(tmpdir(),'prism-vector-scale-'))
const sqlite=join(temp,'scale.db'),count=Number(process.argv[2]||50000)
assert.ok(Number.isSafeInteger(count)&&count>=100&&count<=200000)
const round=n=>Math.round(n*1000)/1000
let db,hit=''
function bytes(id){return createHash('shake256',{outputLength:1024}).update(id).digest('base64')}
const report={synthetic:true,precomputed:'independent pseudorandom int8 vectors, no model',node:process.version,count}
try{
  db=await database({sqlite})
  const start=performance.now()
  for(let i=0;i<count;i+=250)await db.tx(t=>{
    for(let k=i;k<Math.min(i+250,count);k++){
      const id='n'+k,text='临时记录 '+k
      t.put('record',{text},id,{author:'user'})
      t.set('vector/'+id,{model,v:1,sig:signature(text),partial:false,parts:[{start:0,end:text.length,bytes:bytes(id)}]})
    }
  })
  await db.close();db=null
  report.writeMs=round(performance.now()-start)
  report.sizeMiB=round((await stat(sqlite)).size/1048576)
  global.gc()
  const memory=process.memoryUsage(),open=performance.now()
  db=await database({sqlite,embedding:{embed:async input=>input.map(()=>decoded(bytes(hit)))}})
  assert.equal(db.semantic.status().ready,count)
  report.openMs=round(performance.now()-open)
  global.gc()
  const after=process.memoryUsage()
  report.heapMiB=round((after.heapUsed-memory.heapUsed)/1048576)
  report.arraysMiB=round((after.arrayBuffers-memory.arrayBuffers)/1048576)
  let block=0,last=performance.now(),ok=0
  const timer=setInterval(()=>{const now=performance.now();block=Math.max(block,now-last);last=now},2)
  const durations=[]
  try{
    for(let i=0;i<14;i++){
      hit='n'+(7919*i%count)
      const start=performance.now()
      const matches=await db.semantic.query('无共同关键词',()=>true,undefined,t=>t.list('record'))
      const result=await db.tx(t=>invoke(t,{name:'search_memory',args:{type:'record',query:'无共同关键词'},
        run:{kind:'chat',policy:1},operationId:'test'+i,semanticMatches:matches}))
      if(result.items[0]?.id===hit)ok++
      if(i>1)durations.push(performance.now()-start)
      await new Promise(resolve=>setTimeout(resolve,5))
    }
  }finally{clearInterval(timer)}
  report.top1=ok
  assert.equal(ok,14)
  durations.sort((a,b)=>a-b)
  report.medianMs=round(durations[6])
  report.maxMs=round(durations.at(-1))
  report.longestTimerGapMs=round(block)
  const startPurge=performance.now()
  await db.tx(t=>t.cascade(hit))
  assert.equal(db.semantic.status().ready,count-1)
  assert.equal(await db.tx(t=>t.read('vector/'+hit)),undefined)
  report.eraseMs=round(performance.now()-startPurge)
  console.log(JSON.stringify(report,null,2))
}finally{await db?.close();await rm(temp,{recursive:true,force:true})}
