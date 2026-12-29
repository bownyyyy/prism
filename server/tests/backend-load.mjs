// Isolated microbenchmark. No network, CLI, disk database or personal workspace.
import assert from 'node:assert/strict'
import {database} from '../core/database.mjs'
import {state} from '../bot/work.mjs'
const db=await database({sqlite:':memory:'})
try{
  const records=20000
  await db.tx(t=>{
    for(let i=0;i<records;i++){
      t.put('record',{text:'synthetic '+i},'item:'+i)
      if(i%4===0)t.put('botstate',{key:'run/'+i},'lease:'+i)
    }
    t.put('botstate',{key:'run/end'},'lease:end')
  })
  const cursor=await db.tx(t=>t.read('cursor'))
  assert.equal(cursor,2*records)
  async function measure(name,operation){
    const samples=[]
    for(let i=0;i<110;i++){
      const start=performance.now()
      await operation()
      if(i>=10)samples.push(performance.now()-start)
    }
    samples.sort((a,b)=>a-b)
    console.log(name,'milliseconds p50',samples[49].toFixed(4),'p95',samples[94].toFixed(4))
  }
  await measure('idle sync page',async()=>assert.equal((await db.page(cursor)).rows.length,0))
  await measure('lease lookup',()=>db.tx(t=>assert.equal(state(t,'run/end')?.id,'lease:end')))
}finally{await db.close()}
