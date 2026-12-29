import test from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {database} from '../core/database.mjs'
import {invoke,policy,visible} from '../core/gateway.mjs'
import {createRuntime} from '../bot/runtime.mjs'

const day=86400000, start=Date.parse('2026-12-27T02:00:00Z')
const ask=(input,name,args)=>input.onTool({name,args,callId:randomUUID()})

async function host(t,turn){
  t.mock.timers.enable({apis:['Date'],now:start})
  const db=await database({sqlite:':memory:'}),events=[]
  const runner={enabled:true,turn,forget:async()=>{}}
  const rt=createRuntime({tx:db.tx,runner,invoke,policy,visible,emit:e=>events.push(e)})
  t.after(async()=>{await rt.stop();await db.close()})
  const tick=async()=>{await rt.tick();await rt.idle()}
  const add=(type,data,id)=>db.tx(tx=>rt.accept(tx,tx.put(type,data,id,{author:'user'})))
  return {tx:db.tx,tick,events,add}
}

test('§6.4 安静：十天无人打开，后台发现和整理不发消息，重开两次不重复预约',async t=>{
  const writes=[],kinds=[]
  const h=await host(t,async input=>{
    const {kind}=JSON.parse(input.text)
    kinds.push(kind)
    if(kind==='tidy')return {text:'[]'}
    input.onDelta('你有一条新发现')
    const refs=['older','today'].map(id=>({id,v:1}))
    for(const r of refs)await ask(input,'read_evidence',r)
    writes.push(await ask(input,'apply_change',{type:'relation',data:{from:'older',to:'today',
      kind:'related_to',status:'candidate',reason:'两次都在沿河寻找安静的路',refs}}))
    writes.push(await ask(input,'apply_change',{type:'memory',data:{title:'线索',text:'沿河的步道',refs}}))
    return {text:'欢迎回来，有新发现。'}
  })
  // Use the actual Store and native request/receipt protocol. No OS alarm is set.
  const disk=new Map(),scheduled=[]
  globalThis.window=new EventTarget()
  globalThis.PrismPlatform={post(raw){
    const {id,method,args}=JSON.parse(raw)
    let result
    if(method==='load')result=[...disk]
    if(method==='commit'){
      for(const k of args.remove)disk.delete(k)
      for(const [k,v] of args.entries)disk.set(k,v)
    }
    if(method==='schedule')scheduled.push(args)
    if(method==='reminders')result=scheduled.map(r=>({id:r.id,status:r.at<=Date.now()?'posted':'scheduled'}))
    window.__prismReply({id,result})
  }}
  t.after(()=>{delete globalThis.PrismPlatform;delete globalThis.window})
  const {Store}=await import('../app/store.js')
  const device=await new Store().init()
  const action=await device.save('action',{title:'取书'})
  const alarm=await device.remind(action.id,new Date(start+day).toISOString())
  assert.equal(alarm.data.status,'scheduled')
  await h.tx(tx=>tx.put('record',{text:'桥下有没有听不见车声的路？'},'older',{author:'user'}))
  await h.add('record',{text:'沿河走到尽头，周围只剩水声。'},'today')
  for(let n=0;n<10;n++){
    t.mock.timers.setTime(start+n*day+3600000)
    await h.tick()
    await h.tick()
  }
  t.mock.timers.setTime(start+10*day)
  await h.tick()
  assert.deepEqual(writes.map(r=>r.status),['committed','committed'])
  assert.deepEqual(kinds,['look',...Array(10).fill('tidy')])
  assert.deepEqual(h.events,[])
  await h.tx(tx=>{
    assert.equal(tx.list('relation')[0].data.status,'candidate')
    assert.ok(tx.list('work').every(w=>w.data.status==='completed'))
    for(const type of ['conversation','message','reminder','notification','unread'])assert.equal(tx.list(type).length,0)
    for(const [key,o] of tx.entries('rev/'))if(o.type!=='botstate')disk.set(key,JSON.stringify(o))
  })
  for(let n=0;n<2;n++){
    const reopened=await new Store().init()
    assert.equal(reopened.list('relation').length,1)
    assert.equal(reopened.list('message').length,0)
    assert.equal(reopened.list('reminder').length,1)
    assert.equal(reopened.get(alarm.id).data.status,'posted')
  }
  assert.deepEqual(scheduled,[{id:alarm.id,at:start+day}])
})

test('§6.4 上下文规模：扩充无关工具和历史后初始声明与输入不变，定义与原件按需读取',async t=>{
  const turns=[]
  const h=await host(t,async input=>{
    const payload=JSON.parse(input.text)
    const entry={instructions:input.instructions,tools:input.tools,payload}
    turns.push(entry)
    entry.directory=await ask(input,'discover',{kind:'skill',query:'星轨标定'})
    entry.definition=await ask(input,'describe',{id:'guide',version:1})
    entry.search=await ask(input,'search_memory',{type:'record',query:'观测站'})
    entry.evidence=await ask(input,'read_evidence',{id:'source',v:1,start:300,end:304})
    return {text:'NO_REPLY'}
  })
  await h.tx(tx=>{
    tx.put('skill',{title:'星轨标定',text:'按北极星校准角度'},'guide')
    tx.put('record',{text:'观测站'+'星'.repeat(297)+'东侧入口'},'source')
    tx.put('conversation',{title:'旧话题'},'archive')
  })
  for(const suffix of ['A','B']){
    if(suffix==='B')await h.tx(tx=>{
      for(let i=0;i<512;i++){
        tx.put('tool',{title:'无关工具'+i,code:'x=>x',sample:i})
        tx.put('message',{conversationId:'archive',role:'user',text:'无关历史'+i})
      }
    })
    await h.add('conversation',{title:'观星'},'chat'+suffix)
    await h.add('message',{conversationId:'chat'+suffix,role:'user',text:'帮我核对位置'},'input'+suffix)
    await h.tick()
  }
  assert.equal(turns.length,2)
  const [small,large]=turns
  assert.deepEqual(large.tools,small.tools)
  assert.equal(large.instructions,small.instructions)
  const normalized=p=>({...p,workId:'work',conversationId:'chat',input:{...p.input,id:'input'}})
  assert.deepEqual(normalized(large.payload),normalized(small.payload))
  for(const {instructions,tools,payload,directory,definition,search,evidence} of turns){
    assert.doesNotMatch(JSON.stringify({instructions,tools,payload}),/无关工具|无关历史|星轨标定|北极星|观测站|东侧入口/)
    assert.deepEqual(directory.items.map(o=>o.id),['guide'])
    assert.doesNotMatch(JSON.stringify(directory),/北极星/)
    assert.equal(definition.text,'按北极星校准角度')
    assert.deepEqual(search.items.map(o=>o.id),['source'])
    assert.doesNotMatch(JSON.stringify(search),/东侧入口/)
    assert.equal(evidence.text,'东侧入口')
  }
})
