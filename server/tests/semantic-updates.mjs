// Cold queue of real current objects. No E1 calls or user data.
import {database} from '../core/database.mjs'
import assert from 'node:assert/strict'
const n=Number(process.argv[2]||50000)
assert.ok(n>=1000&&n<=200000&&Number.isSafeInteger(n))
const db=await database({sqlite:':memory:',embedding:{paceMs:3600000,embed:async()=>{throw Error()}}})
const result={synthetic:true,notes:n,linked:Math.floor(n/5),model:false}
const elapsed=t=>Math.round((performance.now()-t)*1000)/1000
const timed=async fn=>{
  const samples=[]
  for(let i=0;i<15;i++){
    const t=performance.now()
    await db.tx(x=>fn(x,i))
    samples.push(elapsed(t))
  }
  const ordered=samples.slice(2).sort((a,b)=>a-b)
  return {medianMs:ordered[6],maxMs:ordered.at(-1),samples}
}
try{
  for(let i=0;i<n;i+=250)await db.tx(x=>{
    for(let j=i;j<Math.min(n,i+250);j++){
      x.put('record',{text:'一段同时保留的记录 '+j},'r'+j,{author:'user'})
      if(j%5===4)x.put('question',{text:'等原件',sourceId:'r'+j},'q'+j,{author:'user'})
    }
  })
  assert.equal(db.semantic.status().total,n+result.linked)
  result.link=await timed((t,i)=>t.put('relation',{kind:'related_to',from:'r'+i,to:'r'+(i+500),status:'candidate'},'rel'+i))
  result.edit=await timed((t,i)=>t.put('record',{text:'调整过范围',just:true},'r'+(i*5+4),{author:'user'}))
  assert.equal(db.semantic.status().total,n+result.linked-30)
  result.restore=await timed((t,i)=>t.put('record',{text:'恢复原件'},'r'+(i*5+4),{author:'user'}))
  assert.equal(db.semantic.status().total,n+result.linked)
  console.log(JSON.stringify(result,null,2))
}finally{await db.close()}
