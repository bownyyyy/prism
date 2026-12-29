import test from 'node:test'
import assert from 'node:assert/strict'
import {state,setState,occurrence} from '../bot/work.mjs'
import {deliveryFor} from '../bot/delivery.mjs'
import {fixture,ask,draft} from './fixture.mjs'

for(const action of ['pause','cancel','amend','shutdown','disconnect']){
  test('写入后 '+action+' 保留真实回执、去重并挡住迟到结果', {timeout:4000},async t=>{
    const done=Promise.withResolvers(),release=Promise.withResolvers()
    let duplicate,late
    const h=await fixture(t,async(input,n)=>{
      if(n>1)return {text:'已核对'}
      const first=await draft(input)
      duplicate=await draft(input)
      done.resolve(first)
      await release.promise
      if(action==='disconnect')throw Error('lost acknowledgement')
      late=await draft(input,{title:'晚到的写操作'})
      return {text:'不应发布'}
    })
    const w=await h.send('请提交一份新的文档并回复我')
    await h.rt.tick()
    const receipt=await done.promise
    assert.equal(receipt.status,'committed')
    assert.equal(duplicate.duplicate,true)
    if(action==='shutdown')await h.rt.stop()
    else if(action!=='disconnect')await h.control(await h.get(w.id),action,'请换成第二版')
    release.resolve()
    await h.rt.idle()
    await new Promise(resolve=>setImmediate(resolve))
    const current=await h.get(w.id)
    const expected={pause:'paused',cancel:'cancelled',shutdown:'paused',disconnect:'paused',amend:'queued'}
    assert.equal(current.data.status,expected[action])
    assert.deepEqual(current.data.receipts,[receipt.operationId])
    if(action!=='disconnect')assert.equal(late.error,'expired')
    assert.equal((await h.list('artifact')).length,1)
    assert.equal((await h.list('message')).some(m=>m.data.role==='assistant'),false)
    if(action==='amend'||action==='pause'){
      if(action==='pause')await h.control(current,'resume')
      await h.run()
      const payload=JSON.parse(h.turns[1].text)
      assert.equal(payload.results[0].current,true)
      assert.equal(payload.results[0].id,receipt.id)
      assert.equal((await h.get(w.id)).data.status,action==='amend'?'paused':'completed')
      assert.equal((await h.list('artifact')).length,1)
    }
  })
}

test('交付类型来自本人要求，普通提问、引用和否定不触发文档交付',()=>{
  for(const text of ['怎么写一份文档？','不用写报告，只说明步骤','“请生成一份文档”是什么意思','如何创建视图','请不要试排，聊几句']){
    const need=deliveryFor('chat',{data:{text}})
    assert.equal(need.kinds,undefined,text)
  }
  for(const [text,kind] of [['请试排明天的日程','plan'],['写一份报告','document'],['帮我创建视图','view'],
    ['Please create a new document and reply','document'],['请做一个时间轴','timeline']]){
    assert.equal(deliveryFor('chat',{data:{text}}).kind,kind,text)
  }
})

test('空白、口头声明、空文档、错误类型及缺少回复都不通过交付',async t=>{
  const h=await fixture(t,async(input,n)=>{
    if(n===1)return {text:'   '}
    if(n===2)return {text:'已提交文档'}
    if(n===3)await draft(input,{text:' '})
    if(n===4)await draft(input,{kind:'timeline'})
    if(n>=5)await draft(input)
    return {text:n===5||n===7?'NO_REPLY':'已提交'}
  })
  for(let i=1;i<=7;i++){
    const w=await h.send(i===1?'你在吗？':i===7?'请写一份新文档':'请提交一份新文档并回复我')
    await h.run()
    const {data}=await h.get(w.id)
    assert.equal(data.status,i>=6?'completed':'paused','case '+i)
    assert.deepEqual(data.missing,i>=6?[]:[i===1?'result':i===5?'reply':'document'])
    if(i>=6){
      assert.equal(data.artifacts.length,1)
      assert.equal(data.artifacts[0].v,1)
      assert.deepEqual(data.receipts,[data.artifacts[0].operationId])
    }
  }
  assert.equal((await h.list('message')).filter(o=>o.author==='bot').length,1)
})
test('写入后本人接管，成果版本过期不能结案或覆盖手改',async t=>{
  let first,second
  const h=await fixture(t,async input=>{
    first=await draft(input)
    await h.put('artifact',{title:'本人保留',text:'我改过了'},first.id)
    second=await draft(input)
    return {text:'已完成'}
  })
  const w=await h.send('请生成一份文档')
  await h.run()
  assert.ok(['denied','expired'].includes(second.error))
  assert.equal((await h.get(w.id)).data.status,'paused')
  assert.equal((await h.get(first.id)).data.text,'我改过了')
  assert.deepEqual((await h.get(w.id)).data.receipts,[first.operationId])
})

test('仅心跳、相同轮询或反复拒绝不续命，执行器无视中止时仍释放同一会话', {timeout:2000},async t=>{
  const ready=Promise.withResolvers(),never=Promise.withResolvers()
  const h=await fixture(t,async(input,n)=>{
    if(n>1){input.onDelta('好');return {text:'好'}}
    await ask(input,'get_work')
    ready.resolve()
    await never.promise
    input.onDelta('过时')
    return {text:'过时'}
  },{stallMs:1000,concurrency:1})
  const w=await h.send('卡住的请求')
  const next=await h.send('继续下一项')
  await h.rt.tick()
  await ready.promise
  h.advance(900)
  await ask(h.turns[0],'get_work')
  await ask(h.turns[0],'missing')
  await h.rt.tick()
  assert.equal(h.turns[0].signal.aborted,false)
  h.advance(101)
  await h.run()
  assert.equal(h.turns[0].signal.reason,'stalled')
  assert.match((await h.get(w.id)).data.reason,/进展/)
  await h.run()
  assert.equal((await h.get(next.id)).data.status,'completed')
  never.resolve()
  await new Promise(r=>setImmediate(r))
  assert.deepEqual(h.events.map(e=>e.text),['好'])
  assert.equal((await h.log('codex.stop'))[0].usage.denials,1)
  const usage=(await h.log('codex.finish'))[0].usage
  assert.equal(usage.firstDeltaMs,0)
  assert.equal(usage.queueMs,1001)
})
test('持续有效进展允许长任务，运行计时不记录原文',async t=>{
  const start=Promise.withResolvers(),end=Promise.withResolvers()
  const h=await fixture(t,async input=>{
    start.resolve(input)
    await end.promise
    return {text:'材料提要'}
  },{stallMs:1000})
  const w=await h.send('不可记入诊断的内容')
  await h.rt.tick()
  const input=await start.promise
  for(let i=0;i<6;i++){
    h.advance(800)
    input.onDelta('有进展'+i)
    await h.rt.tick()
    assert.equal(input.signal.aborted,false)
  }
  end.resolve()
  await h.rt.idle()
  assert.equal((await h.get(w.id)).data.status,'completed')
  const [e]=await h.log('codex.finish')
  assert.equal(e.usage.firstResultMs,800)
  assert.equal(e.usage.elapsedMs,4800)
  assert.doesNotMatch(JSON.stringify(e),/材料提要|有进展|不可记入/)
})

test('结果未知时按原操作号核对，停止后仍接收真实回执，不接收其他工作或伪造回执',async t=>{
  let op
  const h=await fixture(t,async input=>{await draft(input);return {text:'已提交'}},{
    invoke:(tx,{operationId})=>{op=operationId;return {status:'unknown'}}
  })
  const w=await h.send('请写一份文档')
  await h.run()
  let current=await h.get(w.id)
  assert.equal(current.data.status,'reconciling')
  assert.deepEqual(current.data.pending,[op])
  await assert.rejects(h.control(current,'resume'),{code:'conflict'})
  await h.control(current,'cancel')
  await h.tx(tx=>{
    const o=tx.put('artifact',{title:'别的工作'},undefined,{author:'bot',workId:'other',operationId:op})
    tx.log({operationId:op,workId:w.id,runId:current.data.pendingRun,result:'committed',targetId:o.id})
  })
  await h.run()
  assert.equal((await h.get(w.id)).data.status,'reconciling')
  await h.tx(tx=>tx.put('artifact',{title:'确认提交',text:'正文',workId:w.id},undefined,
    {operationId:op,workId:w.id,runId:current.data.pendingRun,author:'bot'}))
  await h.run()
  current=await h.get(w.id)
  assert.equal(current.data.status,'cancelled')
  assert.deepEqual(current.data.receipts,[op])
  assert.equal(h.turns.length,1)
})
test('确认未执行的操作可以结束，失去操作号时绝不重跑',async t=>{
  const h=await fixture(t)
  for(const id of ['no-effect','unknown']){
    const w=await h.send(id)
    await h.tx(tx=>{
      tx.put('work',{...w.data,status:'running',runId:id,attempts:1},w.id)
      setState(tx,'run/'+id,{workId:w.id,effects:true,leaseUntil:'2026-01-01',pending:id==='no-effect'?['target']:[]})
    })
    await h.run()
    await h.control(await h.get(w.id),'cancel')
    await h.tx(tx=>setState(tx,'effect/target',{workId:w.id,runId:id,status:'not_executed'}))
    await h.run()
    const next=await h.get(w.id)
    assert.equal(next.data.status,id==='no-effect'?'cancelled':'reconciling')
    assert.deepEqual(next.data.receipts,[])
    assert.equal(h.turns.length,0)
  }
})

test('错过窗口只记录一次，离线积压的委托不补做，夏令时不重复',async t=>{
  let healthy=false
  const h=await fixture(t,null,{runner:{enabled:true,health:async()=>healthy,turn:async()=>{throw Error('不应执行')}}})
  await h.put('automation',{enabled:true,text:'错过',at:'2026-12-27T07:00:00Z'})
  await h.put('automation',{enabled:true,text:'尚来得及',at:'2026-12-27T08:00:00Z'})
  await h.run()
  healthy=true
  h.advance(301000)
  await h.run()
  await h.run()
  assert.deepEqual((await h.log('schedule')).map(e=>e.result),['missed','missed'])
  assert.equal((await h.list('work'))[0].data.status,'cancelled')
  const recurring={enabled:true,repeat:'daily',zone:'America/New_York',at:'2026-10-31T05:30:00Z'}
  assert.equal(occurrence(recurring,Date.parse('2026-11-01T05:31:00Z')),'2026-11-01')
  assert.equal(occurrence(recurring,Date.parse('2026-11-01T06:31:00Z')),null)
  const midnight={enabled:true,repeat:'weekly',at:'2026-12-20T23:59:00Z',zone:'UTC'}
  assert.equal(occurrence(midnight,Date.parse('2026-12-28T00:02:00Z')),'2026-12-27')
})

test('等待已写入但模型还没结束时暂停，恢复后仍只消费一次答复',{timeout:3000},async t=>{
  const accepted=Promise.withResolvers(),hold=Promise.withResolvers()
  const h=await fixture(t,async(input,n)=>{
    if(n===1){
      await draft(input)
      accepted.resolve(await ask(input,'request_wait',{question:'使用哪种纸张？'}))
      await hold.promise
    }
    return {text:'已核对'}
  })
  const w=await h.send('请写一份文档并回复我')
  await h.rt.tick()
  assert.equal((await accepted.promise).accepted,true)
  const paused=await h.control(await h.get(w.id),'pause')
  await h.run()
  assert.equal(paused.data.question,'使用哪种纸张？')
  assert.equal(paused.data.receipts.length,1)
  const resumed=await h.control(paused,'resume')
  assert.equal(resumed.data.status,'waiting')
  await h.control(resumed,'reply','再生纸')
  await assert.rejects(h.control(resumed,'reply','迟到的回答'),{code:'conflict'})
  await h.run()
  hold.resolve()
  assert.equal(h.turns.length,2)
  assert.equal((await h.get(w.id)).data.status,'completed')
})

test('明确要求一份新文档时更新已有文档不能冒充新建',async t=>{
  let denied
  const h=await fixture(t,async(input,n)=>{
    if(n===1)await draft(input)
    else{
      const [old]=await h.list('artifact')
      denied=await ask(input,'apply_change',{id:old.id,expected:old.v,type:'artifact',data:{title:'旧文档改名',text:'新版文字'}})
    }
    return {text:'完成'}
  })
  await h.send('写一份文档')
  await h.run()
  const w=await h.send('再新建一份文档')
  await h.run()
  assert.equal((await h.list('artifact')).length,1)
  assert.equal(denied.error,'denied')
  assert.equal((await h.list('artifact'))[0].v,1)
  assert.equal((await h.get(w.id)).data.status,'paused')
  assert.deepEqual((await h.get(w.id)).data.missing,['document'])
})

test('同一工作要求文档和草案时逐项核验，结构化条件不能被回复替代',async t=>{
  const h=await fixture(t,async(input,n)=>{
    await draft(input)
    if(n===2)await draft(input,{kind:'plan',slots:[{title:'临时安排',start:'2031-01-01T00:00Z',end:'2031-01-01T01:00Z'}]})
    return {text:'已经准备好了'}
  })
  const a=await h.send('试着做一下',{delivery:{kinds:['document','plan'],reply:true}})
  await h.run()
  assert.deepEqual((await h.get(a.id)).data.missing,['plan'])
  const b=await h.send('请写一份文档和一份日程草案并回复我')
  await h.run()
  assert.equal((await h.get(b.id)).data.status,'completed')
  assert.deepEqual((await h.get(b.id)).data.artifacts.map(o=>o.kind),['document','plan'])
  assert.equal((await h.list('action')).length,0)
})
