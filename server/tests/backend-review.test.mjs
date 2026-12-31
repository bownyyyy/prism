import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtemp,rm} from 'node:fs/promises'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {database} from '../core/database.mjs'
import {start} from '../core/service.mjs'
import {setState,state} from '../bot/work.mjs'
import {ref,uuid} from '../app/domain.js'
import {MAIN_CHAT,Workspace} from '../app/workspace.js'
import {invoke} from '../core/gateway.mjs'

async function fixture(t,runner={enabled:false}){
  const s=await start({sqlite:':memory:',runner,runtimeOptions:{intervalMs:60000,tidy:false}})
  t.after(()=>s.close())
  const send=(path,body,token='')=>fetch(s.origin+'/api/'+path,{
    method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},
    body:JSON.stringify(body)
  })
  const pair=await send('pair',await s.invite())
  const {token}=await pair.json()
  return {s,sync:body=>send('sync',body,token)}
}

test('a stale restore cursor rejects erasure before any write or receipt',async t=>{
  const {s,sync}=await fixture(t)
  const source=await s.db.tx(tx=>tx.put('record',{text:'preserve'}))
  const cursor=(await s.db.page(0)).cursor
  const command={id:uuid(),purge:source.id}
  const bad=await sync({cursor:cursor+1,command})
  assert.equal(bad.status,400)
  await bad.body.cancel()
  assert.equal((await s.db.page(0)).cursor,cursor)
  await s.db.tx(tx=>assert.equal(tx.get(source.id).data.text,'preserve'))
  const ok=await sync({cursor,command})
  assert.equal((await ok.json()).receipt.status,'committed')
  assert.equal((await s.db.page(cursor)).purges[0].id,source.id)
})

test('only committed lease and purge indexes are observable, including after restart',async t=>{
  const dir=await mkdtemp(join(tmpdir(),'prism-projection-'))
  const sqlite=join(dir,'isolated.db')
  let db=await database({sqlite})
  t.after(async()=>{await db.close();await rm(dir,{recursive:true,force:true})})
  const {source,derived}=await db.tx(tx=>{
    const source=tx.put('record',{text:'source'})
    const refs=[ref(source)]
    const derived=tx.put('wiki',{text:'excerpt',refs},undefined,{author:'bot'})
    const before=setState(tx,'thread/test',{refs})
    assert.equal(before,state(tx,'thread/test'))
    setState(tx,'thread/test',{refs})
    setState(tx,'thread/other',{refs:[]})
    return {source,derived}
  })
  await assert.rejects(db.tx(tx=>{
    tx.cascade(source.id)
    assert.equal(state(tx,'thread/test'),undefined)
    throw Error('rollback')
  }),/rollback/)
  assert.equal((await db.page(0)).purges.length,0)
  await db.tx(tx=>{
    assert.equal(state(tx,'thread/test').v,2)
    tx.cascade(source.id)
    tx.purge(state(tx,'thread/other').id)
  })
  async function snapshot(){
    await db.tx(tx=>{
      assert.equal(state(tx,'thread/test'),undefined)
      assert.equal(state(tx,'thread/other'),undefined)
    })
    const page=await db.page(0)
    assert.deepEqual(page.purges.map(p=>p.id),[source.id])
    const versions=page.rows.filter(([,v])=>v.id===derived.id)
    assert.equal(versions.length,1)
    assert.equal(versions[0][1].redacted,true)
    return page
  }
  const before=await snapshot()
  await db.close()
  db=await database({sqlite})
  assert.deepEqual(await snapshot(),JSON.parse(JSON.stringify(before)))
})

test('health depends on storage and does not require a model',async t=>{
  const {s}=await fixture(t)
  const health=()=>fetch(s.origin+'/healthz')
  assert.deepEqual(await (await health()).json(),{ok:true,bot:false})
  s.db.probe=async()=>false
  const response=await health()
  assert.equal(response.status,503)
  assert.deepEqual(await response.json(),{ok:false,bot:false})
})

test('a failed calculation cannot overwrite owner or read-only definitions',()=>{
  const tx=new Workspace().begin()
  const make=author=>tx.put('plugin',{title:author,code:'x=>x.value.n',sample:{value:{n:0}}},undefined,{author})
  const mine=make('user'),protectedTool=make('bot')
  tx.put('policy',{rules:[{id:protectedTool.id,mode:'read_only'}]},'policy')
  for(const item of [mine,protectedTool]){
    assert.throws(()=>invoke(tx,{name:'invoke',operationId:uuid(),run:{policy:1,kind:'chat'},
      args:{id:item.id,version:1,args:{}}}),{code:'extension'})
    assert.equal(tx.get(item.id),item)
  }
})

test('plan preview agrees with adoption for equivalent offsets and point appointments',()=>{
  const tx=new Workspace().begin()
  tx.put('action',{title:'test',start:'2030-01-01T10:00:00Z'})
  const slots=['18:00','18:01'].map(start=>({start:'2030-01-01T'+start+':00+08:00',end:'2030-01-01T18:30:00+08:00'}))
  const result=invoke(tx,{name:'invoke',operationId:uuid(),run:{policy:1,kind:'chat'},
    args:{id:'prism:plan.preview',version:1,args:{slots}}})
  assert.deepEqual(result.slots.map(s=>s.busy),[true,false])
})

test('two committed messages start in order without waiting for a maintenance tick',{timeout:5000},async t=>{
  const seen=[],both=Promise.withResolvers(),release=Promise.withResolvers()
  const {s,sync}=await fixture(t,{enabled:true,forget:async()=>{},turn:async input=>{
    seen.push(JSON.parse(input.text).input.text)
    if(seen.length===1)await release.promise
    if(seen.length===2)both.resolve()
    return {text:'ok'}
  }})
  await s.runtime.idle()
  try{
    for(const text of ['one','two']){
      const change={id:uuid(),operationId:uuid(),at:new Date().toISOString(),type:'message',expected:0,
        data:{text,conversationId:MAIN_CHAT,role:'user'}}
      const res=await sync({cursor:0,command:{id:uuid(),changes:[change]}})
      assert.equal((await res.json()).receipt.status,'committed')
    }
  }finally{release.resolve()}
  await both.promise
  assert.deepEqual(seen,['one','two'])
})
