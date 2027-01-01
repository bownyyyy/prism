import test from 'node:test'
import assert from 'node:assert/strict'
import {Workspace} from '../app/workspace.js'
import {ref,uuid} from '../app/domain.js'
import {ask,fixture} from './fixture.mjs'
import {toolsFor,resolveZone} from '../bot/context.mjs'
import {sanitizeForm,sanitizeAnswers,waitPatch,setState} from '../bot/work.mjs'
import {invoke,visible} from '../core/gateway.mjs'
import {adoptionReceipt} from '../core/adoption.mjs'
import {mutate,broadcast,safeWrite} from '../core/service.mjs'

const zone='Asia/Shanghai'
const slot={title:'模拟面试',start:'2099-02-01T15:00:00+08:00',end:'2099-02-01T16:00:00+08:00'}
const shorter={...slot,end:'2099-02-01T15:30:00+08:00'}
const payload=input=>JSON.parse(input.text)
const reply=(h,w,data)=>h.tx(t=>h.rt.accept(t,{type:'control',data:{workId:w.id,expected:w.v,action:'reply',...data}}))
const form={
  submitLabel:'按此试排',fields:[
    {id:'time_slot',label:'时段',kind:'single',options:['上午',{value:'pm',label:'下午',description:'午饭后'}],default:'pm'},
    {id:'frequency',label:'频率',kind:'single',options:['每天','每周'],default:'每周'},
    {id:'count',label:'次数',kind:'text',placeholder:'共几次',default:'3'},
    {id:'online',label:'线上',kind:'toggle',default:false,required:false}
  ]
}
const answers={time_slot:'pm',frequency:'每周',count:'3',online:false}

test('建记录本的聊天回合要求精简追问，并区分空表与真实数据',async t=>{
  const h=await fixture(t)
  await h.send('做个健身记录表，之后我自己填动作和重量')
  await h.run()
  const {instructions,tools}=h.turns[0]
  assert.match(instructions,/discover.*记录本.*复用/)
  assert.match(instructions,/空表.*不写入.*示例/)
  assert.match(instructions,/缺失.*留空.*不.*编造/)
  assert.match(instructions,/只问.*关键/)
  const wait=tools.find(tool=>tool.name==='request_wait')
  assert.match(wait.description,/只问.*必要/)
  assert.match(wait.inputSchema.properties.form.properties.fields.items.properties.options.description,/2.*3/)
})

test('8315a09f 记忆写入后、工具回调返回前执行 poll 也能看到新的 run.refs',async t=>{
  const gate=Promise.withResolvers()
  let written,polled,aborted
  const h=await fixture(t,async input=>{
    await gate.promise
    written=await ask(input,'apply_change',{type:'memory',id:'preference',expected:1,
      data:{title:'阅读偏好',text:'我喜欢在清晨读纸质书',refs:[ref(source)]}})
    aborted=input.signal.aborted
  },{
    computeTx:async fn=>{
      // Queue the real poll behind the write. Hold the tool continuation
      // until guard() has inspected the freshly committed memory version.
      const pending=h.tx(fn)
      await h.rt.tick()
      polled=(await h.get('preference')).v
      return pending
    }
  })
  const source=await h.put('record',{text:'我喜欢在清晨读纸质书'})
  await h.put('memory',{title:'阅读偏好',text:'喜欢读书',tier:'core',refs:[ref(source)]},'preference','bot')
  const work=await h.send('更新阅读偏好')
  await h.rt.tick()
  gate.resolve()
  await h.rt.idle()
  assert.equal(payload(h.turns[0]).context.coreMemory[0].v,1)
  assert.equal(polled,2)
  assert.equal(written.v,2)
  assert.equal(aborted,false)
  assert.equal((await h.get(work.id)).data.status,'completed')
  assert.deepEqual(await h.log('codex.stop'),[])
})

test('onDelta 遇到断开的响应流时丢弃坏连接，其他订阅者和当前工作继续',async t=>{
  let writes=0,destroyed=false
  const broken={write(){writes++;throw Error('EPIPE')},destroy(){destroyed=true}}
  const lines=[]
  const healthy={write:line=>lines.push(JSON.parse(line))}
  const streams=new Map([[broken,1],[healthy,2]])
  const h=await fixture(t,async input=>{
    input.onDelta('一')
    input.onDelta('二')
    await h.tx(()=>{})
    return {text:'一二'}
  },{emit:event=>broadcast(streams,event)})
  const w=await h.send('继续')
  await h.run()
  assert.equal(writes,1)
  assert.equal(destroyed,true)
  assert.deepEqual([...streams.keys()],[healthy])
  assert.deepEqual(lines.map(e=>[e.seq,e.text]),[[1,'一'],[2,'二']])
  assert.equal(h.turns[0].signal.aborted,false)
  assert.equal((await h.get(w.id)).data.status,'completed')
  assert.deepEqual(await h.log('codex.stop'),[])
  const full={writableLength:512001,end(){throw Error('disconnected')}}
  streams.set(full,3)
  safeWrite(streams,full,'\n')
  assert.ok(!streams.has(full))
})

test('d74b77b2 → 71cbca0a → 1fb5c9f4 一次试排、沿用时区改时长、首次确认直接采纳',async t=>{
  let proposed,updated,committed,day
  const h=await fixture(t,async(input,n)=>{
    if(n===1)proposed=await ask(input,'propose_schedule',{slots:[{...slot,id:'meeting'}]})
    if(n===2){
      day=await ask(input,'get_day_context',{date:'2099-02-01'})
      updated=await ask(input,'propose_schedule',{artifactId:proposed.id,expected:1,slots:[{...shorter,id:'meeting',v:1}]})
    }
    if(n===3){
      const [d]=payload(input).activeDrafts
      committed=await ask(input,'commit_schedule',{artifactId:d.id,expectedVersion:d.v})
    }
    return {text:n===3?'已采纳':'请看草案'}
  })
  await h.put('action',{...slot,fixed:false},'meeting')
  const first=await h.send('请帮我试排日程，把面试移到下午三点',{zone})
  await h.run()
  assert.equal(proposed.status,'committed')
  assert.equal(proposed.type,'artifact')
  assert.equal(proposed.kind,'plan')
  assert.equal(proposed.v,1)
  assert.equal(proposed.hasConflicts,false)
  assert.deepEqual(proposed.slots,[{...slot,id:'meeting',v:1,busy:false}])
  assert.ok(!Object.hasOwn(payload(h.turns[0]),'activeDrafts'))
  const plan=await h.get(proposed.id)
  assert.deepEqual(plan.data.slots,[{...slot,id:'meeting',v:1}])
  assert.equal(plan.data.workId,first.id)
  assert.equal(plan.data.conversationId,h.chat.id)
  assert.equal(plan.data.status,'draft')
  const firstDone=await h.get(first.id)
  assert.equal(firstDone.data.status,'completed')
  assert.equal(firstDone.data.artifacts[0].kind,'plan')
  assert.deepEqual(firstDone.data.receipts,[proposed.operationId])
  const second=await h.send('时长缩短到三十分钟',{zone:undefined})
  await h.run()
  assert.equal(day.zone,zone)
  assert.equal(day.items[0].id,'meeting')
  const turn2=payload(h.turns[1])
  assert.equal(turn2.zone,zone)
  assert.equal(turn2.activeDrafts[0].v,1)
  assert.equal(turn2.activeDrafts[0].slotCount,1)
  assert.equal(turn2.context?.activeDrafts,undefined)
  assert.equal(updated.id,plan.id)
  assert.equal(updated.v,2)
  assert.equal(updated.hasConflicts,false)
  assert.equal((await h.get('meeting')).v,1)
  assert.equal((await h.get(plan.id)).data.workId,second.id)
  const assistant=(await h.list('message')).find(o=>o.data.workId===second.id)
  const third=await h.send('确认采纳',{zone:undefined,replyTo:assistant.id})
  await h.run()
  assert.equal(payload(h.turns[2]).zone,zone)
  assert.equal(payload(h.turns[2]).activeDrafts[0].v,2)
  assert.equal(committed.status,'committed')
  assert.deepEqual(committed.refs,[{id:'meeting',v:2},{id:plan.id,v:3}])
  const action=await h.get('meeting')
  assert.equal(action.data.zone,zone)
  assert.equal(action.data.end,'2099-02-01T07:30:00.000Z')
  assert.equal((await h.list('action')).length,1)
  assert.equal((await h.get(plan.id)).data.status,'adopted')
  assert.equal((await h.get(third.id)).data.status,'completed')
  assert.deepEqual((await h.log('codex.finish')).map(e=>e.usage.toolCalls),[1,2,1])
  assert.deepEqual(await h.log('codex.stop'),[])
})

test('多草案返回可纠正的编号与版本提示，同一确认只采纳一次',async t=>{
  let a,b,ambiguous,missing,stale,committed,again,repeat
  const h=await fixture(t,async(input,n)=>{
    if(n===1){
      a=await ask(input,'propose_schedule',{title:'甲',slots:[slot]})
      b=await ask(input,'propose_schedule',{title:'乙',slots:[shorter]})
    }else if(n===2){
      ambiguous=await ask(input,'commit_schedule')
      missing=await ask(input,'commit_schedule',{artifactId:'missing'})
      stale=await ask(input,'commit_schedule',{artifactId:b.id,expectedVersion:2})
      committed=await ask(input,'commit_schedule',{artifactId:b.id,expectedVersion:1})
      again=await ask(input,'commit_schedule',{artifactId:b.id,expectedVersion:1})
    }else repeat=await ask(input,'commit_schedule',{artifactId:b.id})
  })
  await h.send('试排两个选项')
  await h.run()
  await h.send('好的，确认采纳！')
  await h.run()
  assert.equal(ambiguous.reason,'ambiguous_drafts')
  assert.equal(ambiguous.field,'artifactId')
  assert.equal(ambiguous.retryable,true)
  for(const key of [a.id,b.id,'甲','乙'])assert.ok(ambiguous.hint.includes(key))
  assert.equal(missing.error,'not_found')
  assert.equal(missing.reason,'draft_not_found')
  assert.equal(stale.reason,'version_mismatch')
  assert.equal(stale.field,'expectedVersion')
  assert.match(stale.hint,/v1/)
  assert.equal(committed.status,'committed')
  await h.send('采纳')
  await h.run()
  for(const error of [again,repeat]){
    assert.equal(error.error,'conflict')
    assert.equal(error.reason,'already_adopted')
    assert.equal(error.retryable,false)
  }
  assert.equal((await h.get(a.id)).data.status,'draft')
  assert.equal((await h.get(b.id)).data.status,'adopted')
  assert.equal((await h.list('action')).length,1)
})

test('只结清明确等待这一版草案的提问，保留其他问题、定时等待和历史回执',async t=>{
  const h=await fixture(t)
  const waiting={kind:'chat',status:'waiting',conversationId:h.chat.id,question:'采纳吗？',form,reason:'请确认',runId:'run',
    expiresAt:'2099-01-01T00:00:00Z',artifacts:[]}
  const draft=await h.put('artifact',{kind:'plan',conversationId:h.chat.id,workId:'owner',status:'draft',slots:[slot]},'plan','bot')
  const target=ref(draft)
  await h.put('work',{...waiting,waitPlanTargets:[target]},'owner','system')
  await h.put('work',{...waiting,waitPlanTargets:[target]},'related','system',{refs:[target]})
  await h.put('work',{...waiting,refs:[target],artifacts:[target]},'unrelated','system')
  await h.put('work',{...waiting,refs:[target],waitPlanTargets:[{id:draft.id,v:3}]},'other-version','system')
  await h.put('work',{...waiting,refs:[target],question:null,wakeAt:'2098-10-01T00:00:00Z'},'timer','system')
  await h.put('work',{...waiting,status:'completed',refs:[target,{id:draft.id}],artifacts:[target]},'completed','system')
  const change={id:draft.id,type:'artifact',expected:1,at:'2099-01-02T00:00:00Z',operationId:uuid(),data:{status:'adopted'}}
  const command={id:uuid(),adopt:true,changes:[change]}
  await h.tx(tx=>mutate(tx,'device',command,h.rt))
  assert.deepEqual((await h.get(draft.id)).data,{...draft.data,status:'adopted',adoption:{actions:[]}})
  for(const id of ['owner','related']){
    const work=await h.get(id)
    assert.equal(work.data.status,'completed')
    for(const key of ['question','form','expiresAt','waitPlanTargets','reason','runId'])assert.equal(work.data[key],null)
  }
  const adopted={id:draft.id,v:2}
  assert.deepEqual((await h.get('related')).refs,[adopted])
  await h.run()
  for(const id of ['unrelated','other-version','timer']){
    const {data}=await h.get(id)
    assert.equal(data.status,'waiting')
    assert.deepEqual(data.refs,[adopted])
    assert.deepEqual(data.form,form)
    assert.equal(data.expiresAt,waiting.expiresAt)
    assert.equal(data.question,id==='timer'?null:waiting.question)
  }
  assert.equal((await h.get('timer')).data.wakeAt,'2098-10-01T00:00:00Z')
  assert.deepEqual((await h.get('other-version')).data.waitPlanTargets,[{id:draft.id,v:3}])
  const completed=await h.get('completed')
  assert.deepEqual(completed.data.refs,[adopted,{id:draft.id}])
  assert.deepEqual(completed.data.artifacts,[target])
  assert.equal(completed.data.status,'completed')
})

for(const [mode,text] of [['reply',undefined],['reply','我选下午，每周三次'],['amend','  ']]){
  test('一张表单收集时段、频率、次数及开关，'+mode+(text?.trim()?'保留正文':'合成中文摘要'),async t=>{
    const question='怎样安排模拟练习？'
    let accepted
    const h=await fixture(t,async(input,n)=>{
      if(n===1)accepted=await ask(input,'request_wait',{question,form,goal:'排练习'})
      return {text:n===1?'NO_REPLY':'了解'}
    })
    const work=await h.send('帮我安排练习')
    await h.run()
    const waiting=await h.get(work.id)
    assert.equal(accepted.accepted,true)
    assert.equal(waiting.data.status,'waiting')
    assert.deepEqual(waiting.data.form,accepted.wait.form)
    assert.equal(waiting.data.form.allowDefaultSubmit,true)
    assert.equal(waiting.data.form.fields[0].required,true)
    assert.equal(waiting.data.form.fields[0].allowCustom,false)
    assert.deepEqual(waiting.data.form.fields[0].options[0],{value:'上午',label:'上午'})
    const history=(await h.list('message')).filter(o=>o.data.role==='assistant')
    assert.equal(history.length,1)
    assert.equal(history[0].data.workId,work.id)
    assert.equal(history[0].data.text,question)
    assert.deepEqual(history[0].data.waitForm,waiting.data.form)
    const next=await reply(h,waiting,{action:mode,answers,text})
    assert.equal(next.data.form,null)
    assert.equal(next.data.question,null)
    assert.equal(next.data.status,'queued')
    const m=await h.get(next.data.messageId)
    assert.deepEqual(m.data.answers,answers)
    assert.equal(m.data.answerSummary,true)
    assert.equal(m.data.text,text?.trim()?text:'时段：下午\n频率：每周\n次数：3\n线上：否')
    await h.run()
    const {wait,input}=payload(h.turns[1])
    assert.equal(wait.priorMessageId,work.data.messageId)
    assert.equal(wait.question,question)
    assert.equal(wait.goal,'排练习')
    assert.deepEqual(wait.form,waiting.data.form)
    assert.deepEqual(wait.answers,answers)
    assert.equal(input.text,m.data.text)
    assert.equal((await h.get(work.id)).data.status,'completed')
  })
}

test('表单与回答验证拒绝越界和错误类型，允许多选、自定义和空默认值',async t=>{
  const base={id:'theme',kind:'multi',label:'主题',options:['练习',{value:'b',label:'复习'}],default:['练习','b']}
  const make=patch=>({fields:[{...base,...patch}]})
  assert.deepEqual(sanitizeForm(make({})).fields[0].default,base.default)
  assert.equal(sanitizeForm(make({kind:'single',allowCustom:true,default:'独立'})).fields[0].default,'独立')
  assert.equal(sanitizeForm(make({kind:'toggle',default:null})).fields[0].default,null)
  for(const invalid of [null,[],{fields:[]},{fields:[base,base]},{fields:Array(7).fill(base)},
    {...form,submitLabel:'练'.repeat(25)},{...form,allowDefaultSubmit:'yes'},
    ...[{id:'bad id'},{id:'a'.repeat(41)},{kind:'number'},{required:0},{label:' '},{label:'测'.repeat(41)},
      {options:[]},{options:Array(13).fill('a')},{options:['a',{value:'a'}]},{options:[{value:'a',label:''}]},
      {options:[{value:'v'.repeat(65),label:'字'}]},{options:[{value:'a',description:'a'.repeat(81)}]},
      {allowCustom:'yes'},{placeholder:'a'.repeat(81)},{default:['a','a']},{default:['']},{default:[1]},
      {kind:'single',default:'不存在'},{kind:'toggle',default:'true'},{kind:'text',default:'x'.repeat(241)}].map(make)])
    assert.throws(()=>sanitizeForm(invalid),{code:'invalid',reason:'invalid_form',retryable:true})
  const wait=args=>waitPatch(null,args,{conversationId:'room'},visible,0)
  assert.throws(()=>wait({form,wakeAt:'2099-01-01T00:00Z'}),{field:'form',hint:'form 只能与 question 一起使用'})
  assert.throws(()=>wait({question:'选择',eventId:'two',form}),{code:'invalid'})
  const h=await fixture(t,async input=>{await ask(input,'request_wait',{question:'继续？',form})})
  const work=await h.send('练习')
  await h.run()
  const waiting=await h.get(work.id)
  for(const invalid of [null,[],false,'text',{a:{}},{a:[false]},{a:Infinity},{a:undefined},{'':true},
    {a:'练'.repeat(1400),b:'练'.repeat(1400)}])
    await assert.rejects(reply(h,waiting,{answers:invalid,text:'有正文也要校验'}),{code:'invalid',field:'answers'})
  await assert.rejects(reply(h,waiting,{answers:{}}),/请先写下补充内容/)
  assert.equal((await h.list('message')).length,2)
  const next=await reply(h,waiting,{answers:{time_slot:['上午','pm'],count:0,other:null}})
  assert.equal((await h.get(next.data.messageId)).data.text,'时段：上午、下午\n次数：0\nother: 未填写')
})

test('租约恢复保留表单，等待到期清掉表单',async t=>{
  const h=await fixture(t)
  const w=await h.send('继续练习')
  await h.tx(tx=>{
    tx.put('work',{...w.data,status:'running',runId:'lost'},w.id)
    setState(tx,'run/lost',{workId:w.id,leaseUntil:'2026-01-01',wait:{question:'请选择',form,expiresAt:'2026-12-27T08:01:00Z'}})
  })
  await h.run()
  assert.deepEqual((await h.get(w.id)).data.form,form)
  h.advance(61000)
  await h.run()
  const ended=await h.get(w.id)
  assert.equal(ended.data.status,'cancelled')
  assert.equal(ended.data.form,null)
  assert.equal(h.turns.length,0)
})

test('工具目录按编号、英文、中文用途可查，describe 返回参数和使用场景',()=>{
  const t=new Workspace().begin(),run={kind:'chat',policy:1}
  const call=(name,args)=>invoke(t,{name,args,run,operationId:uuid()})
  for(const [name,terms] of Object.entries({
    decision:['日程','采纳','confirm'], 'plan.preview':['日程','试排','preview'],calculate:['计算'],read_file:['附件','attachment']
  })){
    const id='prism:'+name
    for(const query of [name,id,...terms]){
      const found=call('discover',{query,kind:'tool'})
      assert.ok(found.items.some(x=>x.id===id),query+' 应找到 '+id)
      if(query===id)assert.equal(found.items[0].id,id)
    }
    const {data}=call('describe',{id,version:1})
    assert.ok(data.keywords.length&&data.whenToUse&&data.usage)
    assert.equal(data.inputSchema.type,'object')
    assert.ok(Object.keys(data.inputSchema.properties).length)
  }
})

test('工具的纠错字段与活动结果一致，日志不保留私密参数、正文、回答和提示内容',async t=>{
  const errors=[]
  const h=await fixture(t,async input=>{
    const fail=async(name,args)=>errors.push(await ask(input,name,args))
    await fail('propose_schedule',{artifactId:'draft',expected:1,slots:[{...slot,title:'机密事项',end:'无效'}]})
    await fail('propose_schedule',{artifactId:'draft',expected:5,slots:[slot],text:'机密摘要'})
    await fail('apply_change',{id:'locked',type:'action',data:{text:'机密参数'},'机密键':42})
    await fail('propose_schedule',{artifactId:'unavailable',expected:1,slots:[slot]})
    return {text:'机密答复'}
  })
  await h.put('artifact',{kind:'plan',status:'draft',slots:[slot],conversationId:h.chat.id},'draft','bot')
  const work=await h.send('机密问题')
  await h.run()
  const activity=await h.tx(tx=>Array.from(tx.entries('log/'),([,event])=>event).filter(e=>e.workId===work.id))
  const failed=activity.filter(e=>['propose_schedule','apply_change'].includes(e.operation))
  assert.deepEqual(errors.map(e=>e.error),['invalid','conflict','denied','not_found'])
  assert.deepEqual(failed.map(e=>e.targetId),['draft','draft','locked','unavailable'])
  for(const [i,e] of errors.entries()){
    assert.ok(e.message&&e.reason&&e.field&&e.hint)
    assert.equal(typeof e.retryable,'boolean')
    assert.equal(failed[i].result,e.error)
    assert.equal(failed[i].reason,e.reason)
    assert.equal(failed[i].field,e.field)
    assert.ok(failed[i].argKeys.length)
  }
  assert.deepEqual(failed[2].argKeys,['data','id','type'])
  assert.doesNotMatch(JSON.stringify(activity),/机密|当前最新版本|无效/)
})

function scheduling(){
  const t=new Workspace().begin()
  const chat=t.put('conversation',{title:'练习'},'room')
  const send=(text,extra={},at)=>t.put('message',{conversationId:chat.id,role:'user',text,...extra},undefined,{author:'user',at})
  const draft=(id='draft',patch={},at)=>t.put('artifact',{kind:'plan',title:'提案',workId:'w',status:'draft',
    conversationId:chat.id,slots:[slot],...patch},id,{author:'bot',at})
  const call=(m,name,args={},opts={},operationId=uuid())=>invoke(t,{operationId,name,args,
    run:{id:'run',kind:'chat',policy:1,conversationId:chat.id,workId:'w',messageId:m.id,refs:[ref(m)],...opts}})
  const commit=(m,...args)=>call(m,'commit_schedule',...args)
  return {t,chat,draft,send,call,commit}
}

test('独立中英文文本确认可采纳，模型传的标题和时间无效',()=>{
  const confirmations=['确认采纳','确认','采纳','好的','好','可以','行','没问题','同意','就这么定','就这样','就按这个',
    '按这个来','按这个安排','采纳这份安排','确认安排','放进日程','留这一次','ok','okay','yes','confirm','adopt',
    'sounds good','好的，确认采纳！','好的，请帮我放进日程吧。','OK, confirm!']
  for(const text of confirmations){
    const {t,draft,send,commit}=scheduling()
    draft()
    const result=commit(send(text),{start:'2099-02-03T12:00Z',title:'伪造'})
    assert.equal(t.get(result.id).data.title,slot.title,text)
    assert.equal(t.get(result.id).data.start,'2099-02-01T07:00:00.000Z')
  }
})

test('否定、转述、疑问、试排和不可信材料均不授权采纳，也不能偷换成直接登记',()=>{
  const {t,draft,send,commit}=scheduling()
  draft()
  for(const text of ['不要采纳','别安排','先看看','试排','取消','算了','如果可以','可能吧','确认？','adopt?',
    '“确认”','「采纳」','"confirm"','http://example.test','暂时考虑','maybe later','no thanks',
    '请帮我试排明天下午三点开会','请安排明天下午三点开会？']){
    assert.throws(()=>commit(send(text)),{code:'denied',retryable:false})
  }
  for(const data of [{quote:true},{source:'other'},{imported:true},{untrusted:true},{just:true},{answers:{decision:false}}])
    assert.throws(()=>commit(send('确认',data)))
  assert.throws(()=>commit(send('确认'),{},{untrusted:true}),{reason:'untrusted_input'})
  for(const data of [{answerSummary:true},{answers:{}},{answers:{online:true,frequency:'yes'}},{answers:{decision:'adopt'}}])
    assert.throws(()=>commit(send('确认采纳',data)),{code:'denied',reason:'form_reply_cannot_authorize',retryable:false})
  assert.throws(()=>commit(send('好像可以改一下')),{reason:'no_explicit_schedule'})
  assert.equal(t.list('action').length,0)
})

test('草案必须来自本对话、确认前的可用版本，回复其他工作时需传正确编号',()=>{
  const {t,chat,draft,send,commit}=scheduling()
  const other=t.put('conversation',{title:'另一个话题'})
  draft('foreign',{conversationId:other.id})
  const m=send('采纳')
  assert.throws(()=>commit(m),{reason:'no_active_draft'})
  assert.throws(()=>commit(m,{artifactId:'foreign'}),{reason:'draft_not_found'})
  draft('future',{},new Date(Date.parse(m.created)+5000).toISOString())
  assert.throws(()=>commit(m,{artifactId:'future'}),{reason:'draft_modified_after_confirmation'})
  draft('closed',{status:'dismissed'})
  assert.throws(()=>commit(m,{artifactId:'closed'}),{reason:'draft_inactive'})
  draft('current')
  const follow=t.put('message',{conversationId:chat.id,role:'assistant',text:'再核对一次',workId:'other'},'follow',{author:'bot'})
  const next=send('确认采纳',{replyTo:follow.id})
  assert.throws(()=>commit(next),{reason:'reply_target_mismatch'})
  assert.equal(commit(next,{artifactId:'current',expectedVersion:1}).status,'committed')
  assert.throws(()=>commit(send('确认')),{reason:'already_adopted'})
})

test('直接登记依次使用本人、本次对话、可见事项和 UTC 的时区，跳过不可见或无效来源',()=>{
  const {t,chat,send,call,commit}=scheduling()
  assert.equal(resolveZone(t,null,chat.id),'UTC')
  t.put('action',{title:'可见',zone:'Asia/Tokyo'},'old',{at:'2025-01-01'})
  t.put('action',{title:'排除',zone:'America/Los_Angeles'},'hidden',{at:'2025-01-02'})
  t.put('policy',{rules:[{id:'hidden',mode:'denied'}]},'policy')
  assert.equal(resolveZone(t,{data:{zone:'bad/zone'}},chat.id),'Asia/Tokyo')
  send('项目时区',{zone})
  const m=send('请安排明天下午三点开会')
  assert.equal(resolveZone(t,m,chat.id),zone)
  assert.equal(call(m,'get_day_context',{date:'2099-01-01'}).zone,zone)
  const result=commit(m)
  const action=t.get(result.id)
  assert.equal(action.data.zone,zone)
  assert.match(action.data.start,/T07:00:00.000Z$/)
  assert.equal(m.data.zone,undefined)
  assert.equal(resolveZone(t,send('切换时区',{zone:'Europe/Paris'}),chat.id),'Europe/Paris')
})

test('试排只标记可见冲突和内部重叠，存储干净时段，重放不重复写入',()=>{
  const {t,send,call,commit}=scheduling()
  const m=send('试排')
  for(const id of ['hidden','busy','done','moving'])t.put('action',{...shorter,done:id==='done',fixed:false},id)
  t.put('policy',{rules:[{id:'hidden',mode:'denied'}]},'policy')
  const args={slots:[{...slot,id:'moving',busy:true,private:'忽略'},shorter]}
  const propose=()=>call(m,'propose_schedule',args,{},'op')
  const result=propose()
  assert.equal(result.hasConflicts,true)
  assert.deepEqual(result.slots.map(s=>s.busy),[true,true])
  assert.deepEqual(result.slots[0].conflictsWith.map(o=>o.id),['busy',undefined])
  assert.ok(!JSON.stringify(result).includes('hidden'))
  assert.deepEqual(t.get(result.id).data.slots,[{...slot,id:'moving',v:1},shorter])
  assert.deepEqual(t.get(result.id).data.refs,[ref(m)])
  assert.deepEqual(propose(),result)
  assert.equal(t.list('artifact').length,1)
  assert.throws(()=>commit(send('确认')),{reason:'schedule_conflict'})
  assert.equal(t.get('moving').v,1)
  for(const expected of [undefined,'1',2])assert.throws(()=>call(m,'propose_schedule',{...args,artifactId:result.id,expected}),
    e=>e.code==='conflict'&&e.field==='expected'&&e.hint.includes('v1'))
  assert.throws(()=>call(m,'propose_schedule',{slots:[{...slot,id:'moving',v:2}]}),{reason:'slot_version_mismatch'})
  t.put('action',{...slot,manual:true,fixed:false},'moving')
  assert.throws(()=>call(m,'propose_schedule',args),{reason:'slot_action_locked'})
  assert.throws(()=>commit(send('确认')),{reason:'slot_action_locked_or_stale'})
  for(const slots of [[],Array(15).fill(slot),[null],[{...slot,title:' '}],[{...slot,end:slot.start}],
    [{...slot,start:'2025-02-31T00:00Z'}],[{...slot,start:'2099-02-01 15:00'}]])
    assert.throws(()=>call(m,'propose_schedule',{slots}),{code:'invalid'})
})

test('日程工具遵守两个权限开关及新建交付要求，无法通过修改旧草案绕过',async t=>{
  for(const [name,policy] of [['propose_schedule','apply_change'],['commit_schedule','prism:decision']]){
    const has=(kind,disabled)=>toolsFor(kind,disabled).some(tool=>tool.name===name)
    assert.ok(has('chat')&&has('automation')&&!has('look')&&!has('tidy'))
    for(const disabled of [name,policy]){
      assert.equal(has('chat',[disabled]),false)
      const {t,send,call}=scheduling()
      t.put('policy',{disabledTools:[disabled]},'policy')
      assert.throws(()=>call(send('确认'),name),{code:'denied',reason:'tool_disabled'})
    }
  }
  let denied,created,duplicate
  const h=await fixture(t,async input=>{
    denied=await ask(input,'propose_schedule',{artifactId:'old',expected:1,slots:[slot]})
    created=await ask(input,'propose_schedule',{slots:[slot]})
    duplicate=await ask(input,'propose_schedule',{slots:[slot]})
  })
  const old=await h.put('artifact',{kind:'plan',status:'draft',conversationId:h.chat.id,slots:[shorter]},'old','bot')
  const w=await h.send('请新建一份日程草案')
  await h.run()
  assert.equal(denied.reason,'fresh_required')
  assert.equal(denied.error,'denied')
  assert.equal((await h.get(old.id)).v,1)
  assert.equal((await h.get(w.id)).data.status,'completed')
  assert.equal((await h.list('artifact')).length,2)
  assert.equal(duplicate.duplicate,true)
  assert.equal(duplicate.id,created.id)
  assert.deepEqual(duplicate.slots,created.slots)
})

for(const [id,label,value,option,action] of [
  ['slot','安排','pm','明天下午三点开会','reply'],
  ['confirm','确认','yes','确认采纳','reply'],
  ['decision','决定','adopt','采纳','amend']
]){
  test('客户端表单摘要和选项值不能通过任一入口授权日程变更 '+id,async t=>{
    const denied=[]
    let draft
    const h=await fixture(t,async(input,n)=>{
      if(n===1){
        if(id!=='slot')draft=await ask(input,'propose_schedule',{slots:[slot]})
        await ask(input,'request_wait',{question:'请选择',form:{fields:[
          {id,label,kind:'single',options:[{value,label:option}],default:value}
        ]}})
      }else{
        const args=draft?{artifactId:draft.id,expectedVersion:draft.v}:{}
        denied.push(await ask(input,'commit_schedule',args))
        denied.push(await ask(input,'invoke',{id:'prism:decision',version:1,args}))
      }
    })
    const work=await h.send('给我几个选项')
    await h.run()
    const next=await reply(h,await h.get(work.id),{action,answers:{[id]:value},text:label+'：'+option})
    assert.equal((await h.get(next.data.messageId)).data.answerSummary,true)
    await h.run()
    assert.equal(denied.length,2)
    for(const result of denied){
      assert.equal(result.error,'denied')
      assert.equal(result.reason,'form_reply_cannot_authorize')
      assert.equal(result.retryable,false)
      assert.match(result.hint,/propose_schedule/)
    }
    assert.equal((await h.list('action')).length,0)
    if(id==='slot')assert.equal((await h.list('artifact')).length,0)
    else assert.equal((await h.get(draft.id)).data.status,'draft')
  })
}

test('草案投影只在聊天输入中提供最近五份可读草案，排除其他会话和已处理项',async t=>{
  const h=await fixture(t)
  const other=await h.put('conversation',{title:'无关'})
  const base={kind:'plan',slots:[slot],status:'draft',conversationId:h.chat.id,workId:'work'}
  for(let i=0;i<6;i++)await h.put('artifact',{...base,title:'日程'+i},'plan'+i,'bot',{at:'2026-01-0'+(i+1)})
  await h.put('artifact',{...base,kind:'note_proposal',slots:undefined,text:'笔记',refs:[]},'note','bot',{at:'2026-02-01'})
  await h.put('artifact',{...base,conversationId:other.id},'foreign','bot')
  await h.put('artifact',{...base,status:'adopted'},'done','bot')
  await h.put('artifact',base,'hidden','bot')
  await h.put('policy',{rules:[{id:'hidden',mode:'denied'}]},'policy')
  await h.send('查看草案')
  await h.run()
  const {activeDrafts,context}=payload(h.turns[0])
  assert.deepEqual(activeDrafts.map(o=>o.id),['note','plan5','plan4','plan3','plan2'])
  assert.equal(activeDrafts[0].slotCount,0)
  assert.equal(activeDrafts[0].slots,undefined)
  assert.deepEqual(activeDrafts[1].slots,[slot])
  assert.equal(context.activeDrafts,undefined)
})

test('表单拒绝保留字段和不可选的多选默认值，回答按码点与 UTF-8 字节数限长',()=>{
  const field={id:'topics',label:'专题',kind:'multi',options:['a'],default:['b']}
  const parse=patch=>sanitizeForm({fields:[{...field,...patch}]})
  assert.throws(()=>parse({}),{code:'invalid',field:'form.fields[0].default'})
  assert.deepEqual(parse({allowCustom:true}).fields[0].default,['b'])
  const invalid={code:'invalid',field:'answers'}
  for(const id of ['draft','drafts','local','type']){
    assert.throws(()=>parse({id,default:['a']}),{code:'invalid',reason:'reserved_field_id',field:'form'})
    assert.throws(()=>sanitizeAnswers({[id]:'a'}),invalid)
  }
  const keys=n=>Object.fromEntries(Array.from({length:n},(_,i)=>['key'+i,i]))
  const mixed='🌱'.repeat(1024)+'a'.repeat(1024)
  const limit={a:'中'.repeat(2048),b:'a'.repeat(2033)}
  assert.equal(Buffer.byteLength(JSON.stringify(limit)),8192)
  for(const valid of [keys(64),{['🌱'.repeat(80)]:false},{a:Array(64).fill('x')},{a:mixed},limit])
    assert.deepEqual(sanitizeAnswers(valid),valid)
  for(const value of [keys(65),{['🌱'.repeat(81)]:false},{a:Array(65).fill('x')},{a:mixed+'x'},
    {a:[mixed+'x']},{...limit,b:limit.b+'x'}])assert.throws(()=>sanitizeAnswers(value),invalid)
})

async function waitingPlan(t,{followup,disconnect=false,request='试排',independent=false}={}){
  let plan,answer
  const h=await fixture(t,async(input,n)=>{
    if(n===1){
      const action=await ask(input,'read_evidence',{id:'movable'})
      plan=await ask(input,'propose_schedule',{slots:[{...shorter,...ref(action)}],refs:[ref(action)]})
      const question=independent?{question:'Which notebook?'}:
        {question:'Confirm?',confirmArtifactId:plan.id,confirmArtifactVersion:plan.v}
      await ask(input,'request_wait',{...question,form,expiresAt:'2098-01-01T00:00:00Z'})
      if(disconnect)throw Error('runner disconnected')
    }else if(followup){
      await ask(input,'request_wait',{question:followup,form,expiresAt:'2098-02-01T00:00:00Z'})
    }else answer=await ask(input,'commit_schedule',{artifactId:plan.id,expectedVersion:plan.v})
  })
  const action=await h.put('action',{...slot,fixed:false},'movable')
  const work=await h.send(request)
  await h.run()
  const waiting=await h.get(work.id)
  assert.equal(plan.status,'committed')
  assert.equal(waiting.data.status,'waiting')
  assert.deepEqual(waiting.data.waitPlanTargets,independent?null:[ref(plan)])
  assert.deepEqual((await h.get(plan.id)).refs,[ref(action)])
  assert.deepEqual((await h.get(plan.id)).data.refs,[ref(action)])
  for(const target of [action,plan])assert.deepEqual(waiting.data.refs.find(r=>r.id===target.id),ref(target))
  return {h,waiting,action,plan,answer:()=>answer}
}

function adoptCommand(action,plan,patch={}){
  const at=new Date().toISOString()
  return {id:uuid(),adopt:true,changes:[
    {type:'action',id:action.id,expected:action.v,at,operationId:uuid(),data:{...shorter,fixed:false}},
    {type:'artifact',id:plan.id,expected:plan.v,at,operationId:uuid(),data:{status:'adopted'},...patch}
  ]}
}

async function checkAdoption(h,work,plan,action){
  const adopted=await h.get(plan.id),moved=await h.get(action.id),after=await h.get(work.id)
  assert.equal(moved.v,2)
  assert.equal(adopted.v,2)
  assert.equal(adopted.data.status,'adopted')
  assert.equal(adopted.data.workId,work.id)
  assert.deepEqual(adopted.data.adoption.actions,[{...ref(moved),previous:{v:action.v,...slot,fixed:false}}])
  assert.deepEqual(adopted.data.refs,[ref(moved)])
  assert.deepEqual(adopted.refs,[ref(moved)])
  for(const target of [adopted,moved])assert.deepEqual(after.data.refs.find(r=>r.id===target.id),ref(target))
  assert.equal(await h.tx(tx=>[after,adopted,moved].every(o=>visible(tx,o))),true)
  return after
}

for(const disconnect of [false,true]){
  test('同轮试排和独立的笔记本问题，界面采纳只推进引用 '+(disconnect?'断线恢复':'正常结束'),async t=>{
    const {h,waiting,action,plan}=await waitingPlan(t,{independent:true,disconnect})
    const command=adoptCommand(action,plan)
    await h.tx(tx=>mutate(tx,'device',command,h.rt))
    const after=await checkAdoption(h,waiting,plan,action)
    assert.equal(after.data.status,'waiting')
    assert.equal(after.data.question,'Which notebook?')
    assert.equal(after.data.waitPlanTargets,null)
    assert.deepEqual(after.data.form,waiting.data.form)
    assert.deepEqual(after.data,{...waiting.data,refs:after.data.refs})
    await h.run()
    await h.run()
    assert.deepEqual(await h.get(waiting.id),after)
  })
}

for(const mode of ['原始引用','客户端已推进引用','运行器断开']){
  test('界面采纳同步更新草案、事项和等待工作的引用，历史回执保持原版本 '+mode,async t=>{
    const {h,waiting,action,plan}=await waitingPlan(t,{disconnect:mode==='运行器断开'})
    const advanced=[{id:action.id,v:2}]
    const command=adoptCommand(action,plan,mode==='客户端已推进引用'?{refs:advanced,data:{status:'adopted',refs:advanced}}:{})
    if(mode==='客户端已推进引用')command.changes.reverse()
    const send=()=>h.tx(tx=>mutate(tx,'device',command,h.rt))
    const receipt=await send()
    assert.deepEqual(receipt.targets.map(r=>r.id),command.changes.map(c=>c.id))
    assert.deepEqual(await send(),receipt)
    const after=await checkAdoption(h,waiting,plan,action)
    assert.equal(after.data.status,'completed')
    for(const key of ['question','form','expiresAt','waitPlanTargets','reason','runId'])assert.equal(after.data[key],null)
    assert.deepEqual(after.data.artifacts,waiting.data.artifacts)
    if(mode!=='运行器断开')assert.deepEqual(after.data.artifacts.map(ref),[ref(plan)])
  })
}

for(const request of ['试排','请帮我试排日程']){
  test('同一工作第二轮询问笔记本，采纳第一轮草案后问题和表单跨轮询保持有效 '+request,async t=>{
    const {h,waiting,action,plan}=await waitingPlan(t,{followup:'Which notebook?',request})
    const queued=await reply(h,waiting,{text:'先选择笔记本'})
    assert.equal(queued.data.waitPlanTargets,null)
    await h.run()
    const later=await h.get(waiting.id)
    assert.equal(later.data.question,'Which notebook?')
    assert.equal(later.data.waitPlanTargets,null)
    if(request==='试排')assert.deepEqual(later.data.artifacts,[])
    const command=adoptCommand(action,plan)
    await h.tx(tx=>mutate(tx,'device',command,h.rt))
    const after=await checkAdoption(h,later,plan,action)
    assert.deepEqual(after.data,{...later.data,refs:after.data.refs})
    await h.run()
    await h.run()
    assert.deepEqual(await h.get(later.id),after)
    assert.equal(after.data.status,'waiting')
    assert.equal(after.data.question,'Which notebook?')
    assert.deepEqual(after.data.form,later.data.form)
  })
}

for(const sameWork of [false,true]){
  test('独立文字确认移动草案所引用的事项并同步工作版本 '+(sameWork?'原工作继续':'新工作确认'),async t=>{
    const {h,waiting,action,plan,answer}=await waitingPlan(t)
    const turn=sameWork?await reply(h,waiting,{text:'确认采纳'}):await h.send('确认采纳')
    await h.run()
    assert.equal(answer().status,'committed')
    const after=await checkAdoption(h,waiting,plan,action)
    assert.equal(after.data.status,'completed')
    assert.equal(after.data.waitPlanTargets,null)
    assert.equal((await h.get(turn.id)).data.status,'completed')
    if(!sameWork)assert.deepEqual(after.data.artifacts,waiting.data.artifacts)
    assert.deepEqual(await h.log('codex.stop'),[])
  })
}

test('批前过期的事项不能被客户端覆盖引用或聊天确认绕过',async t=>{
  const {h,waiting,action,plan,answer}=await waitingPlan(t)
  const edited=await h.put('action',{...slot,title:'本人已有修改',fixed:false},action.id)
  const forged=[{id:edited.id,v:edited.v+1}]
  const command=adoptCommand(edited,plan,{refs:forged,data:{status:'adopted',refs:forged}})
  await assert.rejects(h.tx(tx=>mutate(tx,'device',command,h.rt)),{code:'conflict',reason:'stale_draft_refs'})
  assert.deepEqual(await h.get(waiting.id),waiting)
  await h.send('确认采纳')
  await h.run()
  assert.equal(answer().error,'conflict')
  assert.equal(answer().reason,'stale_draft_refs')
  assert.deepEqual(await h.get(action.id),edited)
  assert.equal((await h.get(plan.id)).data.status,'draft')
})

test('批前核对新增的两处证据，其他资料不能借用事项的版本推进',async t=>{
  const {h,waiting,action,plan}=await waitingPlan(t)
  const record=await h.put('record',{text:'其他证据'})
  const wrong=[{id:record.id,v:record.v+1}]
  for(const patch of [{refs:wrong},{data:{status:'adopted',refs:wrong}}]){
    const command=adoptCommand(action,plan,patch)
    await assert.rejects(h.tx(tx=>mutate(tx,'device',command,h.rt)),{code:'conflict'})
    assert.deepEqual(await h.get(action.id),action)
    assert.deepEqual(await h.get(waiting.id),waiting)
    assert.equal((await h.get(plan.id)).data.status,'draft')
  }
})

test('确认目标须为本对话可读的日程草案，版本可省略，失败后能修正再提交',async t=>{
  const question='Confirm?',errors=[]
  let accepted
  const h=await fixture(t,async input=>{
    const wait=args=>ask(input,'request_wait',args)
    for(const args of [
      {wakeAt:'2099-01-01T00:00:00Z',confirmArtifactId:'selected'},
      {eventId:'selected',confirmArtifactVersion:2},
      {question,confirmArtifactVersion:2},
      ...['','missing','foreign','hidden','closed','wrong-kind','other-object'].map(confirmArtifactId=>({question,confirmArtifactId})),
      {question,confirmArtifactId:'selected',confirmArtifactVersion:'2'},
      {question,confirmArtifactId:'selected',confirmArtifactVersion:1}
    ])errors.push(await wait(args))
    accepted=await wait({question,confirmArtifactId:'selected'})
  })
  const data={kind:'plan',status:'draft',conversationId:h.chat.id,slots:[slot],workId:'prior'}
  const room=await h.put('conversation',{title:'其他对话'})
  await h.put('artifact',data,'selected','bot')
  const selected=await h.put('artifact',{...data,slots:[shorter]},'selected','bot')
  await h.put('artifact',{...data,conversationId:room.id},'foreign','bot')
  await h.put('artifact',data,'hidden','bot')
  await h.put('artifact',{...data,status:'adopted'},'closed','bot')
  await h.put('artifact',{...data,kind:'document'},'wrong-kind','bot')
  await h.put('record',{text:'其他资料'},'other-object')
  await h.put('policy',{rules:[{id:'hidden',mode:'denied'}]},'policy')
  for(let i=0;i<6;i++)await h.put('artifact',data,'recent'+i,'bot',{at:'2099-01-01'})
  const work=await h.send('请先核对我的选项')
  await h.run()
  const schema=h.turns[0].tools.find(o=>o.name==='request_wait').inputSchema
  assert.equal(schema.properties.confirmArtifactId.type,'string')
  assert.equal(schema.properties.confirmArtifactVersion.type,'integer')
  assert.equal(schema.required.length,0)
  assert.equal(errors.length,12)
  for(const rejected of errors){
    assert.ok(rejected.hint&&rejected.reason&&rejected.retryable)
    assert.equal(rejected.error,rejected===errors.at(-1)?'conflict':'invalid')
  }
  assert.equal(errors.at(-1).field,'confirmArtifactVersion')
  assert.match(errors.at(-1).hint,/v2/)
  assert.deepEqual(accepted.wait.waitPlanTargets,[ref(selected)])
  assert.ok(!payload(h.turns[0]).activeDrafts.some(o=>o.id===selected.id))
  const waiting=await h.get(work.id)
  assert.deepEqual(waiting.data.waitPlanTargets,[ref(selected)])
  assert.deepEqual(waiting.data.refs.find(o=>o.id===selected.id),ref(selected))
  const adopt=plan=>{
    const command={id:uuid(),adopt:true,changes:[
      {id:plan.id,expected:plan.v,operationId:uuid(),at:new Date().toISOString(),type:'artifact',data:{status:'adopted'}}
    ]}
    return h.tx(tx=>mutate(tx,'device',command,h.rt))
  }
  await adopt(await h.get('recent0'))
  assert.equal((await h.get(work.id)).data.status,'waiting')
  await adopt(selected)
  const completed=await h.get(work.id)
  assert.equal(completed.data.status,'completed')
  assert.equal(completed.data.waitPlanTargets,null)
  assert.equal(completed.data.refs.find(o=>o.id===selected.id).v,3)
})

test('移动前未设置的来源、开始时间和时区保持缺省，显式空结束时间保留',()=>{
  const previous={v:1,data:{title:'未定时',fixed:false,end:null}}
  const receipt=adoptionReceipt([{id:'floating',v:2}],new Map([['floating',{previous}]]))
  assert.deepEqual(receipt.actions[0].previous,{v:1,title:'未定时',end:null,fixed:false})
})

for(const via of ['command.adopt','commit_schedule','prism:decision']){
  test(via+' 同步回执仅含实际写入的事项和移动前的日程字段',async t=>{
    const original={title:'旧面试',start:'2099-02-01T08:00:00+08:00',end:'2099-02-01T08:45:00+08:00',fixed:false,zone,
      sourceId:'original-source',sourceClause:'original-source:1:0:3'}
    const added={title:'新增练习',start:'2099-02-01T10:00:00+08:00',end:'2099-02-01T11:00:00+08:00'}
    let draft,result
    const h=await fixture(t,async(input,n)=>{
      if(n===1)draft=await ask(input,'propose_schedule',{slots:[added,{...shorter,...ref(old)}],refs:[ref(old)]})
      else{
        const args={artifactId:draft.id,expectedVersion:draft.v}
        result=via==='commit_schedule'?await ask(input,via,args):await ask(input,'invoke',{id:via,version:1,args})
      }
    })
    await h.put('record',{text:'旧面试'},original.sourceId)
    const old=await h.put('action',{...original,notes:'不能进入撤销回执',deadline:'2099-02-02'},'existing')
    await h.send('请试排日程')
    await h.run()
    assert.equal(draft.status,'committed')
    const moved={id:old.id,v:2,previous:{v:1,...original}}
    if(via==='command.adopt'){
      const adoption={actions:[{id:'new',v:1},moved]}
      const command=adoptCommand(old,draft,{data:{status:'adopted',adoption}})
      command.changes.unshift({id:'new',type:'action',expected:0,data:{...added,fixed:false},
        operationId:uuid(),at:new Date().toISOString()})
      const send=cmd=>h.tx(tx=>mutate(tx,'device',cmd,h.rt))
      for(const tamper of [
        a=>a.actions.push(ref(draft)),a=>a.actions[0].id='foreign',a=>a.actions[1].previous.title='伪造'
      ]){
        const bad=structuredClone(command)
        tamper(bad.changes.at(-1).data.adoption)
        await assert.rejects(send(bad),{code:'conflict',reason:'adoption_mismatch'})
        assert.equal(await h.get('new'),undefined)
        assert.equal((await h.get(old.id)).v,1)
        assert.equal((await h.get(draft.id)).data.status,'draft')
      }
      await send(command)
    }else{
      await h.send('确认采纳')
      await h.run()
      assert.equal(result.status,'committed')
    }
    const created=(await h.list('action')).find(o=>o.id!==old.id)
    assert.equal(created.v,1)
    const expected={actions:[ref(created),moved]}
    const adopted=await h.get(draft.id)
    assert.equal(adopted.data.status,'adopted')
    assert.deepEqual(adopted.data.adoption,expected)
    assert.equal(adopted.data.adoption.actions.some(a=>a.id===draft.id),false)
    // Read the serialized head sent to a fresh peer, independently of the
    // in-memory object returned to the initiating turn.
    const page=await h.db.page(0,null,true,true)
    const persisted=new Map(page.rows).get('rev/'+draft.id+'/2')
    assert.equal(JSON.stringify(persisted.data.adoption),JSON.stringify(expected))
    const edit={id:draft.id,expected:adopted.v,type:'artifact',operationId:uuid(),at:new Date().toISOString(),
      data:{status:'adopted',adoption:{actions:[{id:'foreign',v:1}]}}}
    const patch={id:uuid(),changes:[edit]}
    await h.tx(tx=>mutate(tx,'device',patch,h.rt))
    assert.deepEqual((await h.get(draft.id)).data.adoption,expected)
  })
}

for(const status of ['adopted','dismissed']){
  test('流式输出期间'+status+'笔记提案不会中断主对话，显式笔记交付与后续历史保持完整',async t=>{
    const created=Promise.withResolvers(),resume=Promise.withResolvers()
    const deltas=[]
    let proposal
    const h=await fixture(t,async(input)=>{
      const body=payload(input)
      if(body.kind!=='chat')return {text:'NO_REPLY'}
      if(!proposal){
        const msg=body.input
        proposal=await ask(input,'apply_change',{type:'artifact',data:{
          kind:'note_proposal',origin:'conversation_distilled',title:'为什么想去小米',
          text:'我是真的喜欢这家公司，也在意大结果。',occurred:'2026-12-31',refs:[{id:msg.id,v:msg.v}]
        }})
        input.onDelta('第一段流式回复。')
        created.resolve(proposal)
        await resume.promise
        input.onDelta('第二段流式回复。')
        return {text:'第一段流式回复。第二段流式回复。'}
      }
      return {text:'第二轮继续聊'}
    },{emit:e=>{if(e.type==='delta')deltas.push(e.text)}})
    const work=await h.send('请把这段想法整理成笔记并回复我')
    await h.rt.tick()
    await created.promise
    const runningBefore=await h.get(work.id)
    assert.equal(runningBefore.data.status,'running')
    const changes=[
      ...(status==='adopted'?[{id:uuid(),type:'record',expected:0,operationId:uuid(),at:new Date().toISOString(),
        data:{origin:'conversation_distilled',sourceConversationId:h.chat.id,text:'我是真的喜欢这家公司，也在意大结果。',title:'为什么想去小米',just:false}}]:[]),
      {id:proposal.id,type:'artifact',expected:proposal.v,operationId:uuid(),at:new Date().toISOString(),
        data:{status}}
    ]
    const command={id:uuid(),changes}
    await h.tx(tx=>mutate(tx,'device',command,h.rt))
    // Poll while streaming must keep the running work revision untouched and
    // must not abort the active turn with stale/denied.
    await h.rt.tick()
    const runningAfter=await h.get(work.id)
    assert.equal(runningAfter.data.status,'running')
    assert.equal(runningAfter.v,runningBefore.v)
    resume.resolve()
    await h.rt.idle()
    const done=await h.get(work.id)
    assert.equal(done.data.status,'completed')
    assert.deepEqual(done.data.missing,[])
    assert.deepEqual(await h.log('codex.stop'),[])
    assert.deepEqual(deltas,['第一段流式回复。','第二段流式回复。'])
    const replies=(await h.list('message')).filter(m=>m.data.role==='assistant')
    assert.equal(replies.length,1)
    assert.equal(replies[0].data.text,'第一段流式回复。第二段流式回复。')
    // Follow-up turn still reads the first assistant reply; adopted keeps warm
    // session reuse, dismissed forces cold rebuild while keeping the reply.
    await h.send('那我下周发邮件跟进吗')
    await h.run()
    const chatTurns=h.turns.filter(turn=>payload(turn).kind==='chat')
    assert.equal(chatTurns.length,2)
    assert.equal(chatTurns[1].reuse,status==='adopted')
    await h.tx(tx=>{
      assert.equal(visible(tx,tx.get(replies[0].id),'chat'),true)
      assert.equal(visible(tx,tx.get(proposal.id),'chat'),status==='adopted')
    })
  })
}

test('流式输出期间篡改笔记提案正文或撤销原消息仍会立即中止，采纳日程草案不会中断流式回复',async t=>{
  // 1. Direct text edit of a draft note_proposal (not a pure status change) still aborts.
  {
    const created=Promise.withResolvers(),release=Promise.withResolvers()
    let proposal
    const h=await fixture(t,async input=>{
      const msg=payload(input).input
      proposal=await ask(input,'apply_change',{type:'artifact',data:{
        kind:'note_proposal',origin:'conversation_distilled',title:'笔记',
        text:'原始提案正文',refs:[{id:msg.id,v:msg.v}]
      }})
      created.resolve()
      await release.promise
      return {text:'不应发布'}
    })
    const work=await h.send('聊一段想法')
    await h.rt.tick()
    await created.promise
    const badCmd={id:uuid(),changes:[
      {id:proposal.id,type:'artifact',expected:proposal.v,operationId:uuid(),at:new Date().toISOString(),
        data:{status:'adopted',text:'被篡改的正文'}}
    ]}
    await h.tx(tx=>mutate(tx,'device',badCmd,h.rt))
    await h.rt.tick()
    release.resolve()
    await h.rt.idle()
    assert.equal((await h.get(work.id)).data.status,'paused')
    assert.equal((await h.log('codex.stop'))[0].reason,'stale')
  }
  // 2. Adopting a schedule plan mid-stream keeps work.v stable and lets the reply finish.
  {
    const created=Promise.withResolvers(),resume=Promise.withResolvers()
    const deltas=[]
    let draft
    const h=await fixture(t,async input=>{
      draft=await ask(input,'propose_schedule',{slots:[{...shorter,...ref(old)}],refs:[ref(old)]})
      input.onDelta('我已帮你试排。')
      created.resolve()
      await resume.promise
      input.onDelta('你可以直接确认。')
      return {text:'我已帮你试排。你可以直接确认。'}
    },{emit:e=>{if(e.type==='delta')deltas.push(e.text)}})
    const old=await h.put('action',{title:'旧日程',start:'2099-02-01T08:00:00+08:00',end:'2099-02-01T09:00:00+08:00',fixed:false,zone},'move-mid')
    const work=await h.send('请帮我试排日程并说明原因')
    await h.rt.tick()
    await created.promise
    const runningBefore=await h.get(work.id)
    assert.equal(runningBefore.data.status,'running')
    const planCmd=adoptCommand(old,draft)
    await h.tx(tx=>mutate(tx,'device',planCmd,h.rt))
    await h.rt.tick()
    const runningAfter=await h.get(work.id)
    assert.equal(runningAfter.data.status,'running')
    assert.equal(runningAfter.v,runningBefore.v)
    resume.resolve()
    await h.rt.idle()
    const done=await h.get(work.id)
    assert.equal(done.data.status,'completed')
    assert.deepEqual(done.data.missing,[])
    assert.deepEqual(await h.log('codex.stop'),[])
    assert.deepEqual(deltas,['我已帮你试排。','你可以直接确认。'])
    const replies=(await h.list('message')).filter(m=>m.data.role==='assistant')
    assert.equal(replies.length,1)
    assert.equal(replies[0].data.text,'我已帮你试排。你可以直接确认。')
  }
})
