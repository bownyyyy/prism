import {test} from 'node:test'
import assert from 'node:assert/strict'
import {mkdtemp,rm} from 'node:fs/promises'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {start} from '../core/service.mjs'
import {Store} from '../app/store.js'
import {uuid,now,ref} from '../app/domain.js'
const memory=()=>{
  const rows={}
  return {rows,load:()=>structuredClone(rows),write:({put,remove})=>{
    for(const k of remove)delete rows[k]
    Object.assign(rows,JSON.parse(JSON.stringify(put)))
  }}
}
async function setup(ctx,params={}){
  const s=await start({sqlite:':memory:',...params})
  const devices=[]
  async function device(disk=memory()){
    const a=await new Store().init(disk)
    devices.push(a)
    await a.pair(s.origin,(await s.invite()).code,'device')
    a.stop()
    return a
  }
  ctx.after(async()=>{devices.forEach(x=>x.stop());await s.close()})
  return {s,device}
}
test('D3: fork plus two offline edits does not overwrite remote edits, survives restart, resolves once',async ctx=>{
  const {device}=await setup(ctx)
  const a=await device(),disk=memory()
  const o=await a.save('record',{text:'头版'})
  await a.sync()
  const b=await device(disk)
  assert.equal(b.get(o.id).data.text,'头版')
  await b.save('record',{text:'手机重写'},o.id)
  await b.save('record',{text:'手机再改'},o.id)
  await a.save('record',{text:'电脑改写'},o.id)
  await a.sync();await b.sync()
  const c=b.status.conflicts[0]
  assert.equal(c.local.data.text,'手机再改');assert.equal(c.remote.data.text,'电脑改写')
  const reloaded=await new Store().init(disk);reloaded.stop()
  assert.equal(reloaded.status.conflicts.length,1)
  await reloaded.resolve(o.id,{text:'核对后的版本'})
  await reloaded.sync();await a.sync()
  assert.equal(a.get(o.id).data.text,'核对后的版本')
  assert.equal(a.history(o.id).length,3)
})
test('D13 D14: pair one-shot, offline edits, deletion precedence, local-only exclusion, revocation',async ctx=>{
  const {s,device}=await setup(ctx),a=await device()
  const local=await a.save('record',{text:'不上行'},undefined,{local:true})
  const o=await a.save('record',{text:'明天下午三点开会'})
  const slot=a.list('action')[0]
  await a.save('action',{...slot.data,title:'手改的新时间',start:new Date(Date.now()+1000000).toISOString()},slot.id)
  await a.sync()
  const code=await a.invite()
  const b=await new Store().init(memory())
  await b.pair(s.origin,code,'second');b.stop()
  await assert.rejects(b.pair(s.origin,code,'again'))
  assert(!b.get(local.id));assert.equal(b.list('action').length,1)
  assert.equal(b.get(slot.id).data.title,'手改的新时间')
  await b.save('record',{text:'迟到的离线版本'},o.id)
  await a.purge(o.id);await a.sync();await b.sync()
  assert(!b.get(o.id));assert.equal(b.history(o.id).length,0)
  assert(!JSON.stringify(b.export()).includes('迟到的离线版本'))
  assert(b.get(slot.id))
  await a.revoke(b.status.deviceId)
  await assert.rejects(b.sync(),/重新配对/)
  assert(b.get(slot.id))
})
test('D11: replay command after lost receipt does not fan out work; altered replay rejected',async ctx=>{
  const {s,device}=await setup(ctx)
  const disk=memory(),d=await device(disk)
  const o=await d.save('record',{text:'重试'})
  const command=Object.values(disk.rows).find(x=>x.command).command
  await d.sync()
  const post=()=>fetch(s.origin+'/api/sync',{method:'POST',headers:{Authorization:'Bearer '+disk.rows.auth.token,'Content-Type':'application/json'},
    body:JSON.stringify({command,cursor:0})})
  assert.equal((await post()).status,200)
  command.changes[0].data.text='内容被换过'
  assert.equal((await post()).status,400)
  await s.db.tx(t=>{assert.equal(t.history(o.id).length,1);assert.equal(t.list('work').length,1)})
})
test('D7 D11: cross-device artifact, per-work compensation skips a manually edited item, undo receipt persists',async ctx=>{
  const {s,device}=await setup(ctx)
  const a=await device()
  const [first,second]=await s.db.tx(t=>['A','B'].map(title=>t.put('artifact',{title,text:'草案'},undefined,{author:'bot',workId:'w'})))
  await a.sync()
  await a.save('artifact',{title:'手改',text:'保留'},first.id)
  await a.sync()
  assert.deepEqual(await a.undoWork('w'),{undone:1,skipped:1})
  await a.sync()
  const b=await device()
  assert(!b.get(second.id))
  assert.equal(b.get(first.id).data.text,'保留')
  assert.equal(b.activities().filter(x=>x.compensates).length,1)
})
test('D12: persistent server closes, reopens with same vault, device and ordered history intact',async ctx=>{
  const dir=await mkdtemp(join(tmpdir(),'prism-test-'))
  const db=join(dir,'test.db'),disk=memory()
  const a=await start({sqlite:db})
  const c=await new Store().init(disk)
  await c.pair(a.origin,(await a.invite()).code,'A');c.stop()
  const conv=await c.save('conversation',{title:'话题'})
  const first=await c.save('message',{role:'user',conversationId:conv.id,text:'第一句'})
  await c.sync();await a.close()
  const b=await start({sqlite:db,port:Number(new URL(a.origin).port)})
  ctx.after(async()=>{await b.close();await rm(dir,{recursive:true,force:true})})
  await c.save('message',{role:'user',conversationId:conv.id,text:'第二句'})
  await c.sync()
  assert.equal(c.list('message').length,2)
  assert.equal(c.list('work').find(o=>o.data.sequence===2).data.priorIds[0],first.id)
  assert(!c.status.bot)
})
test('D10: versioned pure extension is callable only while active',async ctx=>{
  const {device}=await setup(ctx)
  const a=await device()
  const o=await a.save('tool',{title:'总数',code:'x=>x.list.reduce((a,b)=>a+b,0)',sample:{list:[3,4]},expectedResult:7})
  assert.equal(await a.invoke(o.id,{list:[1,2]}),3)
  await a.save('tool',{...o.data,status:'disabled'},o.id)
  await assert.rejects(a.invoke(o.id,{list:[4]}))
})
test('Bot works through service, host tool, real receipts, conditional publication and endpoint',async ctx=>{
  const runner={enabled:true,health:async()=>true,forget:async()=>{},turn:async({onTool,onDelta})=>{
    const r=await onTool({name:'search_memory',args:{query:'果园',type:'record'},callId:'find'})
    assert.equal(r.count,1)
    const created=await onTool({name:'apply_change',args:{type:'artifact',data:{kind:'document',title:'片段',text:'草案',refs:r.refs}},callId:'write'})
    assert.equal(created.status,'committed')
    onDelta('已')
    return {text:'已整理一份草案。',usage:{inputTokens:25,outputTokens:10}}
  }}
  const {s,device}=await setup(ctx,{runner,runtimeOptions:{intervalMs:99999,tidy:false}})
  const a=await device()
  const r=await a.save('record',{text:'果园里的树'})
  const c=await a.save('conversation',{title:'建议'})
  await a.save('message',{role:'user',conversationId:c.id,text:'请帮我查一下',refs:[ref(r)]})
  await a.sync();await s.runtime.tick();await s.runtime.idle();await a.sync()
  assert.equal(a.list('artifact').length,1)
  assert(a.list('message').some(m=>m.data.role==='assistant'))
  assert(a.activities().find(e=>e.operation==='codex.finish').usage)
  assert.equal(a.list('botstate').length,0)
  await a.purge(r.id);await a.sync()
  const b=await device()
  assert.equal(b.list('artifact').length,0)
  assert.equal(b.list('message').filter(x=>x.data.role==='assistant').length,0)
})
test('A policy conflict prevents new content reaching any model or queue until resolved',async ctx=>{
  const {device,s}=await setup(ctx)
  const a=await device(),b=await device()
  await a.save('policy',{rules:[]},'policy');await a.sync()
  await b.save('policy',{rules:[{type:'record',mode:'denied'}]},'policy')
  const x=await b.save('record',{text:'不得分析'})
  await b.sync()
  assert.equal(b.status.conflicts[0].id,'policy')
  assert.equal(b.status.pending,1)
  await s.db.tx(t=>assert(!t.get(x.id)))
  await b.resolve('policy','local');await b.sync()
  await s.db.tx(t=>{assert(t.get(x.id));assert(!t.list('work').some(w=>w.data.sourceId===x.id))})
})
