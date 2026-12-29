import test from 'node:test'
import assert from 'node:assert/strict'
import {ref,uuid,memoryTier} from '../app/domain.js'
import {Workspace,ownerChange,visibleToOwner} from '../app/workspace.js'
import {invoke} from '../core/gateway.mjs'
import {start} from '../core/service.mjs'
import {quantize} from '../core/local-embedding.mjs'

const now=Date.parse('2026-12-27T08:00:00Z'),day=86400000
const at=ms=>new Date(ms).toISOString()
function setup(){
  const t=new Workspace().begin()
  const owner=(type,data,id=uuid())=>ownerChange(t,{type,id,data,expected:t.get(id)?.v??0,operationId:uuid(),at:at(now)},'device')
  const chat=owner('conversation',{title:'海岸回忆'})
  const message=owner('message',{role:'user',text:'海岸回忆中我最喜欢的片段',conversationId:chat.id})
  const run={kind:'chat',id:uuid(),workId:uuid(),conversationId:chat.id,messageId:message.id,policy:1,started:now}
  const call=(name,args)=>invoke(t,{name,args,run,operationId:uuid()})
  const write=(type,data,old)=>t.get(call('apply_change',{type,data,id:old?.id,expected:old?.v}).id)
  const search=(query,type)=>call('search_memory',{query,type}).items.map(o=>o.id)
  return {t,owner,chat,message,run,call,write,search}
}

test('笔记仅经本人采纳，忽略后不可读，普通检索排除未采纳的提案和原始会话',()=>{
  const {t,owner,chat,message,run,call,write,search}=setup()
  const note={kind:'note_proposal',origin:'conversation_distilled',text:'海岸回忆里，我记住了风。',occurred:'2026-12-23'}
  assert.throws(()=>write('record',note),{code:'denied'})
  assert.equal(t.list('record').length,0)
  for(const bad of [{text:'  '},{origin:'other'},{occurred:'yesterday'},{title:5}])
    assert.throws(()=>write('artifact',{...note,...bad}),{code:'invalid'})
  const other=owner('conversation',{title:'不同话题'})
  const foreign=owner('message',{conversationId:other.id,role:'user',text:'这是另一次对话'})
  assert.throws(()=>write('artifact',{...note,refs:[ref(foreign)]}),{code:'denied'})
  const work=t.put('work',{text:'海岸回忆',conversationId:chat.id})
  const draft=write('artifact',{...note,conversationId:other.id,workId:'foreign',status:'adopted'})
  assert.deepEqual(draft.data,{...note,conversationId:chat.id,workId:run.workId,status:'draft',refs:[ref(message)]})
  assert.deepEqual(search('海岸回忆'),[])
  assert.deepEqual(search('海岸回忆','message'),[message.id])
  assert.deepEqual(search('海岸回忆','conversation'),[chat.id])
  assert.deepEqual(search('海岸回忆','work'),[work.id])
  assert.deepEqual(search('海岸回忆','artifact'),[draft.id])
  const adopted=owner('artifact',{status:'adopted',text:'海岸回忆里，我记住了晚风。'},draft.id)
  assert.equal(adopted.data.kind,'note_proposal')
  assert.equal(adopted.data.origin,note.origin)
  assert.throws(()=>write('artifact',{kind:'document',text:'改写'},adopted),{code:'denied'})
  assert.deepEqual(search('海岸回忆'),[adopted.id])
  assert.equal(t.list('record').length,0)
  const second=write('artifact',{...note,origin:'personal_polish',refs:[ref(message)]})
  const dismissed=owner('artifact',{...second.data,status:'dismissed'},second.id)
  assert.ok(visibleToOwner(t,dismissed))
  assert.throws(()=>call('read_evidence',ref(dismissed)),{code:'denied'})
  assert.throws(()=>write('artifact',note,dismissed),{code:'denied'})
  assert.deepEqual(search('海岸回忆','artifact'),[adopted.id])
  owner('policy',{rules:[{id:chat.id,mode:'denied'}]},'policy')
  assert.deepEqual(search('海岸回忆','message'),[])
  assert.deepEqual(search('海岸回忆','conversation'),[])
})

test('旧层级、本人锁定与显式解除、短期任务过滤、专题名与线索检索',()=>{
  const {t,owner,message,write,search}=setup()
  const refs=[ref(message)],text='我更喜欢在读完后做笔记'
  for(const [patch,tier] of [[{},'core'],[{status:'topic'},'topic'],[{title:'线索'},'clue'],[{kind:'clue'},'clue']]){
    assert.equal(memoryTier(patch),tier)
    assert.equal(write('memory',{...patch,refs,text}).data.tier,tier)
  }
  const mine=owner('memory',{text})
  assert.equal(mine.data.ownerLocked,true)
  const unlocked=owner('memory',{ownerLocked:false},mine.id)
  assert.equal(unlocked.data.ownerLocked,false)
  assert.equal(unlocked.data.text,text)
  const fixed=owner('memory',{text:'我自己纠正过的内容'},mine.id)
  assert.equal(fixed.data.ownerLocked,true)
  assert.equal(owner('memory',{title:'重命名',text:fixed.data.text},mine.id).data.ownerLocked,true)
  const bot=write('memory',{text,refs})
  assert.equal(owner('memory',{...bot.data,text:'现在偏好边读边写'},bot.id).data.ownerLocked,true)
  const locked=t.put('memory',{text,refs,ownerLocked:true},'lock',{author:'bot'})
  assert.throws(()=>write('memory',{text,refs,ownerLocked:false},locked),{code:'denied'})
  assert.throws(()=>write('memory',{text,refs,ownerLocked:true}),{code:'denied'})
  for(const bad of [{ownerLocked:'yes'},{tier:'hidden'},{topic:false}])
    assert.throws(()=>owner('memory',{...bad,text}),{code:'invalid'})
  for(const noise of ['明天下午三点开会','任务 128 已完成','Task #123 is pending','Today at 10:30 meeting',
    'Meeting tomorrow at 10','Task progress 30%','明天 10 点做演示'])
    assert.throws(()=>write('memory',{text:noise,tier:'core',refs}),{code:'denied'})
  assert.ok(write('memory',{text:'我习惯每周三下午三点开会',refs}))
  assert.ok(write('memory',{text:'我习惯在任务完成后写下反思',refs}))
  const topic=write('memory',{text,refs,tier:'topic',topic:'海洋绘画'})
  assert.deepEqual(search('海洋绘画','memory'),[topic.id])
  const original=owner('record',{text:'今晚想去哪里走走？'})
  write('memory',{text:'月光公园',refs:[ref(original)],tier:'clue'})
  assert.deepEqual(search('月光公园','record'),[original.id])
})

test('归档和停用后十四天内拦截近似复燃，数字变化与当轮本人重申例外',()=>{
  const {t,owner,message,run,write}=setup()
  const text='我喜欢清晨在湖边安静地读书 30 分钟',refs=[ref(message)]
  const add=(value=text)=>write('memory',{text:value,refs})
  const retire=(id,flags,age,value=text)=>t.put('memory',{text:value,...flags},id,{author:'user',at:at(now-age)})
  retire('old',{status:'archived'},14*day+1)
  assert.ok(add())
  retire('recent',{status:'disabled'},14*day)
  assert.throws(()=>add(text.replace('30','３０')+'。'),{code:'denied'})
  assert.throws(()=>add('我喜欢清晨在湖边安静地读书 30 分钟呀'),{code:'denied'})
  assert.ok(add(text.replace('30','45')))
  const english='I prefer keeping a second spare paper map for every long train journey'
  retire('off',{enabled:false},1,english)
  assert.throws(()=>add(english.toUpperCase()+' abroad'),{code:'denied'})
  retire('threshold',{status:'archived'},day,'I prefer quiet evenings')
  assert.throws(()=>add('I prefer quiet evenings indoors'),{code:'denied'}) // 4/5
  run.messageId=owner('message',{role:'user',conversationId:run.conversationId,text:'Please remember I prefer quiet evenings from now'}).id
  assert.ok(add('I prefer quiet evenings')) // 4/8
  const repeat=extra=>owner('message',{role:'user',conversationId:run.conversationId,text:'请记住，'+text,...extra})
  run.messageId=repeat({quote:true}).id
  assert.throws(()=>add(),{code:'denied'})
  run.messageId=repeat({}).id
  assert.ok(add())
})

test('多会话、手记来源、提案与专题元数据经校验，非法字段被拒绝',()=>{
  const {owner,chat,message}=setup()
  for(const data of [{pinned:1},{status:'deleted'},{contextId:message.id},{contextId:'missing'}])
    assert.throws(()=>owner('conversation',data),{code:'invalid'})
  for(const data of [{origin:'generated'},{sourceConversationId:55},{sourceConversationId:message.id},{archived:'yes'}])
    assert.throws(()=>owner('record',{text:'手记',...data}),{code:'invalid'})
  for(const origin of ['personal','conversation_distilled','ai_saved','quote'])
    assert.equal(owner('record',{text:'原文',origin,sourceConversationId:chat.id}).data.origin,origin)
  const topic=owner('topic',{title:'徒步'})
  assert.equal(owner('conversation',{contextId:topic.id,pinned:false}).data.contextId,topic.id)
})

test('真实配对同步、提案向量隔离、归档手记召回、会话级联清除与独立副本',async ctx=>{
  const sent=[]
  const server=await start({sqlite:':memory:',runner:{enabled:false},embedding:{paceMs:1,embed:async rows=>{
    sent.push(...rows)
    return rows.map(()=>quantize([1,...Array(1023).fill(0)]))
  }}})
  ctx.after(()=>server.close())
  let token=''
  async function post(path,body){
    const response=await fetch(server.origin+'/api/'+path,{method:'POST',headers:{
      Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(body)})
    assert.equal(response.status,200)
    return response.json()
  }
  token=(await post('pair',await server.invite())).token
  const change=(type,id,data,expected=0)=>({type,id,data,expected,at:at(now),operationId:uuid()})
  const sync=async(...changes)=>{
    const page=await post('sync',{command:{id:uuid(),changes}})
    assert.equal(page.receipt?.status,'committed',page.reason)
    return page
  }
  const note={text:'长桥回忆',origin:'personal'}
  const room={title:'与长桥有关',status:'active',pinned:true,contextId:'note'}
  await sync(change('record','note',note),change('conversation','a',room),change('conversation','b',{title:'独立会话'}),
    change('attachment','image',{title:'对话内照片'}),change('message','ma',{role:'user',conversationId:'a',text:'长桥',refs:[{id:'image',v:1}]}),
    change('message','mb',{role:'user',conversationId:'b',text:'继续另一件事'}))
  const proposal={kind:'note_proposal',text:'未确认内容',status:'draft',conversationId:'a',workId:'w',refs:[{id:'ma',v:1}]}
  await server.db.tx(t=>{
    for(const id of ['draft','adopt','dismiss'])t.put('artifact',proposal,id,{author:'bot'})
    t.put('artifact',{kind:'document',text:'普通文稿'},'doc',{author:'bot'})
  })
  await server.db.semantic.settle()
  await sync(change('artifact','adopt',{...proposal,status:'adopted'},1),
    change('record','copy',{text:'独立保存的文字',sourceConversationId:'a',origin:'conversation_distilled'}),
    change('artifact','dismiss',{status:'dismissed'},1),
    change('conversation','a',{...room,title:'新标题',status:'archived'},1))
  await server.db.semantic.settle()
  assert.ok(sent.includes('普通文稿'))
  assert.ok(!sent.some(x=>x.includes('未确认内容')))
  await server.db.tx(t=>{
    assert.equal(t.get('a').data.status,'archived')
    assert.equal(t.get('a').data.title,'新标题')
    assert.equal(t.get('a').data.pinned,true)
    assert.equal(t.get('a').data.contextId,'note')
    for(const id of ['draft','adopt','dismiss'])assert.equal(t.read('vector/'+id),undefined)
  })
  const recall=async()=> (await post('recall',{query:'长桥回忆'})).items.map(o=>o.id)
  assert.ok((await recall()).includes('note'))
  await sync(change('record','note',{...note,archived:true},1))
  assert.ok(!(await recall()).includes('note'))
  await sync(change('record','note',{...note,archived:false},2))
  assert.ok((await recall()).includes('note'))
  const page=await post('sync',{cursor:0,command:{id:uuid(),purge:'a'}})
  assert.equal(page.receipt.status,'committed')
  await server.db.tx(t=>{
    for(const id of ['a','ma','image','draft','adopt','dismiss'])assert.equal(t.get(id),undefined,id)
    assert.equal(t.get('copy').data.text,'独立保存的文字')
    assert.equal(t.get('copy').data.sourceConversationId,undefined)
    for(const id of ['b','mb','note','doc'])assert.ok(t.get(id),id)
    assert.ok(!t.list('work').some(o=>o.data.conversationId==='a'))
  })
})
