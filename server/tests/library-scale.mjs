// Repeat in a fresh process with --expose-gc, optionally passing the extracted
// previous server as the first argument. No images or actual notes are read.
import {tmpdir} from 'node:os'
import {mkdtemp,rm,stat} from 'node:fs/promises'
import {join,resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import assert from 'node:assert/strict'
const root=process.argv[2]&&process.argv[2]!=='current'?pathToFileURL(resolve(process.argv[2])+'/'):new URL('../',import.meta.url)
const {database}=await import(new URL('core/database.mjs',root))
const {invoke}=await import(new URL('core/gateway.mjs',root))
const dir=await mkdtemp(join(tmpdir(),'prism-library-'))
const sqlite=join(dir,'test.db')
const records=Number(process.argv[3]||50000)
assert.ok(records>=1000&&records<=200000&&Number.isSafeInteger(records))
const revisions=4,images=256,imageBytes=192*1024
const sample={node:process.version,workload:{records,revisions,images,imageBytes},
  environment:'disposable SQLite file, repeated synthetic attachments, no model or network'}
const round=n=>Math.round(n*100)/100
const mb=n=>round(n/1048576)
const elapsed=t=>round(performance.now()-t)
const time=async(operation,n=20)=>{
  const values=[]
  for(let i=0;i<n+2;i++){
    const start=performance.now()
    await operation(i)
    if(i>=2)values.push(elapsed(start))
  }
  values.sort((a,b)=>a-b)
  return {p50Ms:values[Math.floor(n*.5)],p95Ms:values[Math.floor(n*.95)]}
}
function photo(i){return 'data:image/png;base64,'+Buffer.alloc(imageBytes,i).toString('base64')}
let db
try{
  db=await database({sqlite})
  const start=performance.now()
  for(let i=0;i<records;i+=100){
    await db.tx(t=>{
      for(let k=i;k<Math.min(i+100,records);k++){
        const attachment=k<images?{photo:photo(k)}:{}
        for(let v=1;v<=revisions;v++){
          const text='第 '+k+' 份合成记录，第 '+v+' 次修订。'+(k%701===0?'沿河散步，留意水边的鸥鸟。':'午休时间把纸质目录按日期重新排列。')
          t.put('record',{text,...attachment},'item:'+k,{author:'user',expected:v-1})
        }
      }
    })
  }
  sample.writeMs=elapsed(start)
  await db.close();db=null
  sample.fileMiB=mb((await stat(sqlite)).size)
  global.gc()
  const memory=process.memoryUsage(),open=performance.now()
  db=await database({sqlite})
  sample.reopenMs=elapsed(open)
  global.gc()
  const after=process.memoryUsage()
  sample.heapIncreaseMiB=mb(after.heapUsed-memory.heapUsed)
  sample.rssMiB=mb(after.rss)
  if(db.residency)sample.resident=db.residency()
  const cursor=await db.tx(t=>t.read('cursor'))
  assert.equal(cursor,records*revisions*2)
  sample.latestRead=await time(i=>db.tx(t=>assert.equal(t.get('item:'+i).v,revisions)))
  sample.history=await time(i=>db.tx(t=>{
    const items=t.history('item:'+(i*31))
    assert.equal(items.length,revisions)
    assert.equal(items.at(-1).v,1)
  }))
  sample.search=await time(i=>db.tx(t=>{
    const result=invoke(t,{name:'search_memory',args:{type:'record',query:'沿河散步'},operationId:'s'+i,
      run:{kind:'chat',id:'test',policy:1}})
    assert.ok(result.items.length>0)
  }))
  sample.idleSync=await time(async()=>assert.equal((await db.page(cursor+22)).rows.length,0))
  const first=await db.page(0)
  assert.equal(first.rows[0][1].data.photo,photo(0))
  sample.firstPage={rows:first.rows.length,bytes:Buffer.byteLength(JSON.stringify(first))}
  const end=performance.now()
  await db.tx(t=>t.cascade('item:65'))
  sample.purgeMs=elapsed(end)
  assert.equal((await db.page(cursor)).purges[0].id,'item:65')
  await db.close();db=null
  console.log(JSON.stringify(sample,null,2))
}finally{
  await db?.close()
  await rm(dir,{recursive:true,force:true})
}
