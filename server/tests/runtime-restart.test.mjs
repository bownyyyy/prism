import test from 'node:test'
import assert from 'node:assert/strict'
import {spawnSync} from 'node:child_process'
import {mkdtemp,rm} from 'node:fs/promises'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {fileURLToPath} from 'node:url'
import {database} from '../core/database.mjs'
import {invoke,visible,policy} from '../core/gateway.mjs'
import {createRuntime} from '../bot/runtime.mjs'
import {state} from '../bot/work.mjs'
import {ask,draft} from '../bot-tests/fixture.mjs'
import {MAIN_CHAT} from '../app/workspace.js'
import {start} from '../core/service.mjs'
import {randomUUID} from 'node:crypto'

for(const phase of ['committed','waiting','computing']){
  test('进程直接退出并重开 SQLite，'+phase+' 只恢复应继续的工作',async t=>{
    const dir=await mkdtemp(join(tmpdir(),'prism-run-crash-'))
    t.after(()=>rm(dir,{recursive:true,force:true}))
    const result=spawnSync(process.execPath,[fileURLToPath(new URL('runtime-crash.mjs',import.meta.url)),dir,phase],
      {timeout:10000,encoding:'utf8'})
    assert.equal(result.status,42,result.stderr)
    const db=await database({sqlite:join(dir,'db.sqlite')})
    let calls=0
    const runner={enabled:true,forget:async()=>{},turn:async input=>{
      calls++
      if(phase==='committed')assert.equal((await ask(input,'get_work')).receipts.length,1)
      return {text:'已核对'}
    }}
    let now=Date.parse('2026-12-27T08:00:30Z')
    const rt=createRuntime({tx:db.tx,invoke,visible,policy,runner,clock:()=>now})
    const run=async()=>{await rt.tick();await rt.idle()}
    try{
      await run()
      const w=await db.tx(x=>x.list('work')[0])
      assert.equal(w.data.status,'running')
      now+=30000
      await run()
      await run()
      assert.equal(calls,phase==='computing'?1:0)
      const restored=await db.tx(x=>x.get(w.id))
      assert.equal(restored.data.status,{committed:'paused',waiting:'waiting',computing:'completed'}[phase])
      if(phase==='committed'){
        assert.equal(restored.data.receipts.length,1)
        await db.tx(tx=>assert.equal(state(tx,'effect/'+restored.data.receipts[0]).data.workId,w.id))
        await db.tx(x=>rt.accept(x,{type:'control',data:{action:'resume',workId:w.id,expected:restored.v}}))
        await run()
        assert.equal(calls,1)
        assert.equal((await db.tx(x=>x.get(w.id))).data.status,'completed')
        assert.equal(await db.tx(x=>x.list('artifact').length),1)
      }
      if(phase==='waiting')assert.equal(restored.data.question,'请核对星期几')
      assert.equal(await db.tx(x=>Array.from(x.entries('log/')).filter(([,e])=>e.operation==='codex.recover').length),1)
    }finally{await rt.stop();await db.close()}
  })
}

test('真实 HTTP 双端改口，旧回合的工件和回执都能同步，重发同一控制命令不重复修改',{timeout:8000},async t=>{
  const written=Promise.withResolvers(),amended=Promise.withResolvers(),hang=Promise.withResolvers()
  let turns=0
  const runner={enabled:true,forget:async()=>{},turn:async input=>{
    turns++
    if(turns===1){
      const first=await draft(input)
      written.resolve(first)
      await hang.promise
      return {text:'旧版回复'}
    }
    const work=await ask(input,'get_work')
    const old=work.results[0]
    const second=await ask(input,'apply_change',{type:'artifact',id:old.id,expected:old.v,
      data:{title:'样章',kind:'document',text:'按要求修改的第二稿'}})
    amended.resolve({second,work,payload:JSON.parse(input.text)})
    return {text:'交付第二稿'}
  }}
  const server=await start({sqlite:':memory:',runner,runtimeOptions:{intervalMs:60000,tidy:false}})
  t.after(async()=>{hang.resolve();await server.close()})
  async function post(path,body,token=''){
    const res=await fetch(server.origin+'/api/'+path,{method:'POST',
      headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)})
    assert.equal(res.status,200)
    return res.json()
  }
  async function device(){
    const {token}=await post('pair',await server.invite())
    return command=>post('sync',{cursor:0,command},token)
  }
  const desktop=await device(),phone=await device()
  const cmd=(type,data)=>({id:randomUUID(),changes:[{id:randomUUID(),at:new Date().toISOString(),expected:0,type,operationId:randomUUID(),data}]})
  const latest=(page,type)=>page.rows.map(([,o])=>o).filter(o=>o.type===type&&o.data).at(-1)
  const message=cmd('message',{role:'user',conversationId:MAIN_CHAT,text:'请写一份新文档并回复我'})
  await desktop(message)
  const first=await written.promise
  const remote=latest(await phone(),'work')
  assert.equal(remote.data.status,'running')
  const c=cmd('control',{action:'amend',workId:remote.id,expected:remote.v,text:'请修改文档，交付第二稿并回复'})
  const receipt=await phone(c)
  assert.equal(receipt.receipt.status,'committed')
  assert.deepEqual((await phone(c)).receipt,receipt.receipt)
  const result=await amended.promise
  assert.equal(result.second.v,2)
  assert.deepEqual(result.work.receipts,[first.operationId])
  assert.deepEqual(result.payload.receipts,[first.operationId])
  await server.runtime.idle()
  hang.resolve()
  for(const client of [desktop,phone]){
    const page=await client()
    const work=latest(page,'work'),doc=latest(page,'artifact')
    assert.equal(work.data.status,'completed')
    assert.deepEqual(work.data.receipts,[first.operationId,result.second.operationId])
    assert.equal(work.data.artifacts[0].v,2)
    assert.equal(doc.id,first.id)
    assert.equal(doc.v,2)
    assert.ok(!JSON.stringify(page.rows).includes('旧版回复'))
    assert.equal(page.rows.filter(([,o])=>o.type==='message'&&o.data?.role==='assistant').length,1)
  }
  assert.equal(turns,2)
})
