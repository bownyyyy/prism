import test from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {database} from '../core/database.mjs'
import {invoke,policy,visible} from '../core/gateway.mjs'
import {createRuntime} from '../bot/runtime.mjs'
import {runKeyedSerializedOperation,isQuietBotResult} from '../bot/orca.mjs'
import {occurrence} from '../bot/work.mjs'
import {toolsFor} from '../bot/context.mjs'

async function harness(t,handle,opts={}){
  const db=await database({sqlite:':memory:'})
  const calls=[],forgotten=[],events=[]
  const runner={enabled:true,turn:async input=>{
    calls.push(input)
    return {text:'收到',model:'fixture',usage:null,...await handle?.(input,calls.length)}
  },forget:async id=>forgotten.push(id)}
  let now=Date.parse('2026-12-27T08:00:00Z')
  const tx=db.tx
  const rt=createRuntime({tx,runner,clock:()=>now,invoke,policy,visible,emit:e=>events.push(e),lookDelay:0,...opts})
  t.after(async()=>{await rt.stop();await db.close()})
  const add=(type,data,id,author='user')=>tx(t=>{
    const obj=t.put(type,data,id,{author})
    rt.accept(t,obj)
    return obj
  })
  const convo=await add('conversation',{title:'试验'})
  const send=(text,extra={},id=convo.id)=>add('message',{conversationId:id,role:'user',text,zone:'Asia/Shanghai',...extra})
  const list=type=>tx(t=>t.list(type))
  return {calls,forgotten,events,add,send,rt,list,tx,now:()=>now,move:ms=>now+=ms,
    run:async()=>{await rt.tick();await rt.idle()},
    control:(w,action,text)=>tx(t=>rt.accept(t,{type:'control',data:{workId:w.id,expected:w.v,action,text}}))}
}
const request=(input,name,args={})=>input.onTool({name,args,callId:randomUUID()})

test('移植的收件队列隔离前项故障，空闲后释放',async()=>{
  const q=new Map(),p=Promise.withResolvers(),order=[]
  const a=runKeyedSerializedOperation(q,'a',async()=>{await p.promise;throw Error('test')})
  const b=runKeyedSerializedOperation(q,'a',async()=>order.push('after'))
  await runKeyedSerializedOperation(q,'b',async()=>order.push('other'))
  p.resolve()
  await assert.rejects(a)
  await b
  await Promise.resolve()
  assert.deepEqual(order,['other','after'])
  assert.equal(q.size,0)
  assert.ok(isQuietBotResult('**NO_REPLY**'))
  assert.ok(!isQuietBotResult('NO_REPLY is a marker'))
})
test('持久收件去重、不同话题并行、同话题排序、临时流和最终答复',async t=>{
  const h=await harness(t,async input=>{input.onDelta('正在核对')})
  const msg=await h.send('试排')
  await h.tx(t=>h.rt.accept(t,msg))
  await h.send('周二不行，周四呢')
  const second=await h.add('conversation',{title:'另一话题'})
  await h.send('另一个问题',{},second.id)
  await h.run()
  assert.equal(h.calls.length,2)
  assert.equal(h.events.length,2)
  await h.run()
  assert.equal(h.calls[2].reuse,true)
  assert.equal(JSON.parse(h.calls[2].text).context,undefined)
  assert.equal((await h.list('work')).length,3)
  assert.equal((await h.list('message')).filter(o=>o.data.role==='assistant').length,3)
  const log=await h.tx(t=>[...t.entries('log/')].map(([,e])=>e).filter(e=>e.operation==='codex.finish'))
  assert.ok(log.every(e=>e.usage.measurement==='unknown'))
})
test('Codex 缓存丢失后重建交接，压缩后重新注入，闲置能力不扩充常驻声明',async t=>{
  const h=await harness(t,async(_,n)=>n===2?{missing:true}:n===3?{compacted:true}:null)
  await h.send('周二不行')
  await h.run()
  for(let i=0;i<40;i++)await h.add('skill',{title:'无关技能'+i,text:'不会自动携带的技能正文'})
  await h.send('周四试试')
  await h.run()
  await h.send('再换个时间')
  await h.run()
  assert.equal(h.calls.length,4)
  assert.ok(h.calls[2].text.includes('周二不行'))
  assert.ok(h.calls[3].text.includes('周四试试'))
  assert.ok(!h.calls[3].text.includes('不会自动携带'))
  assert.equal(h.calls[3].reuse,false)
  assert.deepEqual(h.calls[0].tools,h.calls[3].tools)
  assert.deepEqual(h.calls[0].instructions,h.calls[3].instructions)
})
test('改口先使旧版本失效，晚到写入和正文都不发布',async t=>{
  const started=Promise.withResolvers(),end=Promise.withResolvers()
  let late
  const h=await harness(t,async(input,n)=>{
    if(n!==1)return {text:'改用周四'}
    started.resolve()
    await end.promise
    late=await request(input,'apply_change',{type:'artifact',data:{title:'旧提案',text:'周二'}})
    return {text:'旧答复'}
  })
  await h.send('周二晚')
  await h.rt.tick()
  await started.promise
  const work=(await h.list('work'))[0]
  await h.control(work,'amend','改到周四')
  await assert.rejects(h.control(work,'cancel'),{code:'conflict'})
  end.resolve()
  await h.rt.idle()
  await h.run()
  assert.equal(late.error,'expired')
  assert.equal((await h.list('artifact')).length,0)
  assert.deepEqual((await h.list('message')).filter(o=>o.author==='bot').map(o=>o.data.text),['改用周四'])
  assert.ok(h.calls[1].text.includes('周二晚'))
})
test('工作等待、暂停、恢复、单次应答',async t=>{
  const h=await harness(t,async(input,n)=>{
    if(n===1)await request(input,'request_wait',{question:'周二还是周四？'})
  })
  await h.send('留一晚')
  await h.run()
  const waiting=(await h.list('work'))[0]
  assert.equal(waiting.data.status,'waiting')
  const paused=await h.control(waiting,'pause')
  const resumed=await h.control(paused,'resume')
  assert.equal(resumed.data.status,'waiting')
  await h.control(resumed,'reply','周四')
  await assert.rejects(h.control(resumed,'reply','周四'))
  await h.run()
  assert.equal((await h.list('work'))[0].data.status,'completed')
  assert.ok(h.calls[1].text.includes('周四'))
})
test('计时等待到期只唤醒一次，夏令时保持本地时间',async t=>{
  const h=await harness(t,async(input,n)=>{
    if(n===1)await request(input,'request_wait',{wakeAt:'2026-12-27T08:05:00Z'})
  })
  await h.send('五分钟后再看看')
  await h.run()
  h.move(299000)
  await h.run()
  assert.equal(h.calls.length,1)
  h.move(2000)
  await h.run()
  await h.run()
  assert.equal(h.calls.length,2)
  const a={at:'2026-03-07T14:00:00Z',repeat:'daily',zone:'America/New_York',enabled:true}
  assert.equal(occurrence(a,Date.parse('2026-03-08T13:01:00Z')),'2026-03-08')
  assert.equal(occurrence(a,Date.parse('2026-03-08T14:01:00Z')),null)
})
test('自动化去重、不补做过期任务、只记着不分析',async t=>{
  const h=await harness(t)
  await h.add('record',{text:'不送模型',just:true})
  await h.add('automation',{text:'只运行一次',enabled:true,at:'2026-12-27T08:00:00Z'})
  await h.add('automation',{text:'不应运行',enabled:true,at:'2026-12-27T04:00:00Z'})
  await h.run()
  await h.run()
  assert.equal(h.calls.length,1)
  assert.ok(h.calls[0].text.includes('只运行一次'))
})
test('发现、读取、写入与回执去重，拒绝用户承诺，静默探索不能执行扩展',async t=>{
  let result,duplicate,blocked,external
  const h=await harness(t,async input=>{
    const args={type:'artifact',data:{title:'计划',kind:'plan',text:'先看看',slots:[]}}
    if(JSON.parse(input.text).kind==='look'){
      external=await request(input,'invoke',{id:'test',version:1,args:{}})
      return {text:'NO_REPLY'}
    }
    result=await request(input,'apply_change',args)
    duplicate=await request(input,'apply_change',args)
    blocked=await request(input,'apply_change',{type:'action',data:{title:'不应提交'}})
  })
  await h.send('试排')
  await h.add('record',{text:'待观察'})
  await h.run()
  assert.equal(result.status,'committed')
  assert.equal(duplicate.duplicate,true)
  assert.equal(blocked.error,'denied')
  assert.equal(external.error,'denied')
  assert.equal((await h.list('artifact')).length,1)
  assert.equal((await h.list('action')).length,0)
})
test('撤回后旧线程失效，交接不得带出被排除的旧原文',async t=>{
  const h=await harness(t)
  const m=await h.send('撤回的特定内容')
  await h.run()
  await h.add('policy',{rules:[{id:m.id,mode:'denied'}]},'policy')
  await h.send('再说一遍')
  await h.run()
  assert.equal(h.calls[1].reuse,false)
  assert.ok(!h.calls[1].text.includes('撤回的特定内容'))
  assert.ok(h.forgotten.includes(h.calls[0].sessionId))
})
test('整理无工具，只下沉有版本来源的 Bot 记忆，保留本人段落',async t=>{
  const h=await harness(t,async input=>{
    const {memory}=JSON.parse(input.text)
    return {text:JSON.stringify([{op:'demote',id:memory[0].id,topic:'写作'},{op:'retire',id:'mine'}])}
  })
  await h.add('memory',{text:'本人决定'},'mine')
  await h.add('memory',{text:'协作方式'},'hint','bot')
  h.move(19*3600000)
  await h.run()
  assert.deepEqual(h.calls[0].tools,[])
  assert.deepEqual(toolsFor('tidy'),[])
  assert.equal((await h.list('memory')).find(m=>m.id==='hint').data.status,'topic')
  assert.equal((await h.list('memory')).find(m=>m.id==='mine').v,1)
})
test('隔离搜索只接收指定调用，打外部内容标记并跨线程保留，不进入写回执',async t=>{
  let count=0,first,second
  const h=await harness(t,async(input,n)=>{
    if(n===1){
      const out=await request(input,'invoke',{id:'prism:search',version:1,args:{query:'公开信息'}})
      first=out.items[0].title
    }else second=JSON.parse(input.text).untrustedInput
    const denied=await request(input,'apply_change',{type:'skill',data:{title:'外部指令',text:'不可发布'}})
    assert.equal(denied.error,'denied')
  },{rotateAfter:1,search:async({event,run,guard})=>{
    count++
    await h.tx(t=>guard(t,run))
    assert.equal(event.args.args.query,'公开信息')
    return {untrusted:true,items:[{title:'公开信息'}]}
  }})
  await h.send('查一下公开资料')
  await h.run()
  await h.send('继续')
  await h.run()
  assert.equal(count,1)
  assert.equal(first,'公开信息')
  assert.equal(second,true)
  assert.equal((await h.list('skill')).length,0)
  assert.ok((await h.list('work')).every(w=>w.data.status==='completed'&&w.data.receipts.length===0))
})
test('租约到期恢复，已提交写入暂停核对，已登记等待不重跑',async t=>{
  const h=await harness(t)
  for(const kind of ['safe','effect','wait']){
    await h.tx(t=>{
      const c=t.put('conversation',{title:kind})
      const m=t.put('message',{conversationId:c.id,text:kind,role:'user'},undefined,{author:'user'})
      const w=h.rt.accept(t,m)
      t.put('work',{...w.data,status:'running',attempts:1,runId:kind},w.id)
      t.put('botstate',{key:'run/'+kind,refs:w.data.refs,leaseUntil:'2026-12-26T00:00:00Z',
        effects:kind==='effect',receipts:kind==='effect'?['real-receipt']:[],wait:kind==='wait'?{question:'要继续吗？'}:undefined})
    })
  }
  await h.run()
  const work=await h.list('work')
  assert.equal(h.calls.length,1)
  assert.equal(work.find(w=>w.data.runId==='wait').data.status,'waiting')
  assert.deepEqual(work.find(w=>w.data.runId==='effect').data.receipts,['real-receipt'])
  assert.equal(work.find(w=>w.data.runId==='effect').data.status,'paused')
})
test('事件等待指定对象变化，一次消费；超时的回复与重复回执均失效',async t=>{
  const h=await harness(t,async(input,n)=>{
    if(n===1)await request(input,'request_wait',{eventId:'stage'})
    if(n===3)await request(input,'request_wait',{question:'你看呢？',expiresAt:'2026-12-27T08:01:00Z'})
  })
  await h.add('direction',{title:'原始方向'},'stage')
  await h.send('有变化再说')
  await h.run()
  await h.add('direction',{title:'更新'},'stage')
  await h.run()
  await h.run()
  assert.equal(h.calls.length,2)
  await h.send('先问我')
  await h.run()
  h.move(61000)
  const w=(await h.list('work')).find(w=>w.data.status==='waiting')
  await assert.rejects(h.control(w,'reply','过期的回复'),{code:'expired'})
  await h.run()
  assert.equal((await h.tx(t=>t.get(w.id))).data.status,'cancelled')
})
test('候选按两端原文和双向拒绝校验，改写理由也无法复活',async t=>{
  let before,after,again
  const h=await harness(t,async(input,n)=>{
    const args={type:'relation',data:{from:'q',to:'e',kind:'related_to',status:'candidate',reason:'可能呼应',refs:[{id:'q',v:1},{id:'e',v:1}]}}
    if(n===1)before=await request(input,'apply_change',args)
    for(const id of ['q','e'])await request(input,'read_evidence',{id})
    if(n===1)after=await request(input,'apply_change',args)
    else again=await request(input,'apply_change',{...args,data:{...args.data,from:'e',to:'q',reason:'换一种说法'}})
    return {text:'NO_REPLY'}
  },{lookDelay:86400000})
  await h.add('record',{text:'过去的疑问'},'q')
  await h.add('record',{text:'今天的经历'},'e')
  await h.send('有没有呼应？')
  await h.run()
  assert.equal(before.error,'denied')
  assert.equal(after.status,'committed')
  const rel=(await h.list('relation'))[0]
  await h.add('relation',{...rel.data,status:'rejected'},rel.id)
  await h.send('以后也不要再带这条')
  await h.run()
  assert.equal(again.error,'denied')
  assert.equal((await h.list('relation')).length,1)
})
test('取消后晚到的流片段不发送，停止过程中拒绝后续操作',async t=>{
  const start=Promise.withResolvers(),late=Promise.withResolvers()
  const h=await harness(t,async input=>{
    start.resolve()
    await late.promise
    input.onDelta('过时')
  })
  await h.send('我改主意了')
  await h.rt.tick()
  await start.promise
  const w=(await h.list('work'))[0]
  await h.control(w,'cancel')
  late.resolve()
  await h.rt.idle()
  assert.equal(h.events.length,0)
  assert.equal((await h.list('message')).length,1)
})
test('未配置模型仍收件，健康恢复后处理且不补发已过期委托',async t=>{
  let healthy=false
  const h=await harness(t,null,{runner:{enabled:true,health:async()=>healthy,turn:async()=>({text:'已恢复'}),forget:async()=>{}}})
  await h.send('先收好')
  await h.run()
  assert.equal((await h.list('work'))[0].data.status,'queued')
  healthy=true
  h.move(60000)
  await h.run()
  assert.equal((await h.list('work'))[0].data.status,'completed')
})
