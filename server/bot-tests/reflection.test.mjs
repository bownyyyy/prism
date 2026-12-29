import test from 'node:test'
import assert from 'node:assert/strict'
import {ref} from '../app/domain.js'
import {state,setState} from '../bot/work.mjs'
import {deliveryFor} from '../bot/delivery.mjs'
import {fixture,ask,draft} from './fixture.mjs'

const day=86400000,night=Date.parse('2026-12-28T03:00:00Z')
const iso=ms=>new Date(ms).toISOString()
const cursor='tidy/reflection_cursor'
async function nightly(t,turn){
  const h=await fixture(t,turn)
  h.advance(night-h.now())
  const put=(type,data,id,author='user',at=h.now()-1)=>h.put(type,data,id,author,{at:iso(at)})
  const message=(id,text,extra={},at)=>put('message',{conversationId:h.chat.id,text,role:'user',...extra},id,'user',at)
  return {...h,put,message,cursor:()=>h.tx(tx=>state(tx,cursor)?.data)}
}
const output=data=>({text:JSON.stringify(data)})

test('中英文明确存笔记意图只要求一张提案，否定、引用与一般问答不要求提案',async t=>{
  for(const text of ['记成笔记','请帮我存为笔记','存成笔记','写成笔记','记入笔记','记到笔记',
    '把这个报告整理成笔记草案','把刚才聊的决定记下来','请提炼为一篇笔记','save as note','Turn into note','Save this as a note','Turn it into a note']){
    const request=deliveryFor('chat',{data:{text}})
    assert.equal(request.kind,'note_proposal',text)
    assert.deepEqual(request.kinds,['note_proposal'],text)
  }
  for(const text of ['别记成笔记','不要把刚才的内容记下来','如何整理成笔记？','“存为笔记”是什么意思？',
    'how to save as note','Do not turn this into a note','有没有笔记？','请介绍这本书']){
    assert.equal(deliveryFor('chat',{data:{text}}).kinds,undefined,text)
  }
  assert.equal(deliveryFor('chat',{data:{text:'记入笔记',quote:true}}).kinds,undefined)
  const writes=[]
  const h=await fixture(t,async(input,n)=>{
    const {input:message}=JSON.parse(input.text)
    if(n===1)writes.push(await draft(input))
    else{
      writes.push(await ask(input,'apply_change',{type:'record',data:{text:'不要自动保存'}}))
      writes.push(await draft(input,{kind:'note_proposal',text:'   '}))
      writes.push(await draft(input,{kind:'note_proposal',text:'我决定去海边走一走。',refs:[ref(message)]}))
    }
    return {text:'NO_REPLY'}
  })
  const first=await h.send('记成笔记')
  await h.run()
  assert.deepEqual((await h.get(first.id)).data.missing,['note_proposal'])
  const second=await h.send('我决定去海边走一走，请存为笔记')
  await h.run()
  assert.equal(writes[1].error,'denied')
  assert.equal(writes[2].error,'invalid')
  assert.equal(writes[3].status,'committed')
  const work=await h.get(second.id)
  assert.equal(work.data.status,'completed')
  assert.deepEqual(work.data.artifacts.map(r=>r.kind),['note_proposal'])
  assert.equal((await h.list('record')).length,0)
  assert.match(h.turns[1].instructions,/第一人称/)
  assert.match(h.turns[1].instructions,/不设固定字数/)
})

test('没有旧记忆也会静默反思，只给本人原件和相应回复，拒绝非本批证据与敏感内容',async t=>{
  let denied
  const long='我最看重的是过程里的尊重和信任。'.repeat(160)+'尤其是面对分歧时。'
  const h=await nightly(t,async input=>{
    denied=await ask(input,'apply_change',{type:'memory',data:{text:'工具不得写入'}})
    const candidate={title:'偏好',text:'真实偏好',refs:[{id:'mine',v:1}]}
    const bad=['assistant','quote','old','image','external','hidden','private','archived','fake'].map(id=>
      ({...candidate,text:'不合格来源 '+id,refs:[{id,v:1}]}))
    return output({additions:[...bad,
      {...candidate,refs:[...candidate.refs,{id:'assistant',v:1}]},
      {...candidate,refs:[{id:'mine',v:2}]},{...candidate,refs:[{id:'mine',v:1,start:0,end:9999}]},
      {...candidate,refs:[]},{...candidate,tier:'clue'},{...candidate,text:'明天三点开会'},
      {...candidate,title:'密码：保密内容'},{...candidate,text:'API_KEY='+'x'.repeat(20)},
      {...candidate,topic:'sk-'+'x'.repeat(35)},
      {...candidate,text:long,ownerLocked:true,extra:'不保留',refs:[{id:'mine',v:1,extra:'不能偷带'}]},
      {...candidate,text:'每周有空时想去海边走一走',tier:'topic',topic:'散步',refs:[{id:'record',v:1}]}
    ]})
  })
  await h.tx(tx=>setState(tx,cursor,{reflectionCursor:iso(night-1000)}))
  await h.message('old','过往不再重复',{},night-2000)
  await h.message('mine','我很看重信任')
  await h.put('message',{conversationId:h.chat.id,role:'assistant',text:'这是对应回复',replyTo:'mine'},'assistant','bot')
  await h.put('message',{conversationId:h.chat.id,role:'assistant',text:'无关的回复'},'other','bot')
  await h.put('record',{text:'我喜欢在海边散步'},'record')
  await h.put('attachment',{title:'附件'},'binary')
  await h.message('image','带外部附件',{refs:[{id:'binary',v:1}]})
  await h.put('topic',{title:'附有材料',refs:[{id:'binary',v:1}]},'linked')
  await h.message('nested','引用了外部附件的主题',{refs:[{id:'linked',v:1}]})
  await h.message('quote','引用外部消息',{quote:true})
  await h.message('external','外部工具污染',{untrusted:true})
  await h.message('hypothetical','假设我喜欢冬泳')
  await h.put('record',{text:'外来摘录',origin:'quote'},'copied')
  await h.put('record',{text:'助手长文',origin:'ai_saved'},'ai')
  await h.put('record',{text:'经提案生成的文字',origin:'conversation_distilled'},'distilled')
  await h.put('record',{text:'受限记录'},'hidden')
  await h.put('record',{text:'仅供保存',just:true},'private')
  await h.put('record',{text:'归档资料',archived:true},'archived')
  await h.put('record',{text:'照片记录',photo:'example'},'photo')
  await h.put('record',{text:'密码：不要外发'},'secret')
  await h.put('policy',{rules:[{id:'hidden',mode:'no_analysis'}]},'policy')
  await h.run()
  await h.run()
  assert.equal(h.turns.length,1)
  const [turn]=h.turns,payload=JSON.parse(turn.text)
  assert.deepEqual(turn.tools,[])
  assert.equal(denied.error,'denied')
  assert.equal(payload.kind,'tidy')
  assert.deepEqual(payload.corpus.map(o=>o.id).sort(),['mine','record'])
  assert.equal(payload.corpus.find(o=>o.id==='mine').reply.text,'这是对应回复')
  assert.doesNotMatch(turn.text,/无关的回复|外部附件|工具污染|外来摘录|仅供保存|受限记录|不要外发|助手长文/)
  assert.match(turn.instructions,/不设固定字数/)
  const memories=await h.list('memory')
  assert.equal(memories.length,2)
  const core=memories.find(o=>o.data.tier==='core')
  assert.equal(core.data.text,long)
  assert.deepEqual(core.data.refs,[{id:'mine',v:1}])
  assert.equal(core.data.ownerLocked,undefined)
  assert.equal(core.data.extra,undefined)
  assert.equal(core.data.evidence.basis[0].role,'user')
  assert.equal(memories.find(o=>o.data.tier==='topic').data.topic,'散步')
  assert.equal((await h.cursor()).reflectionCursor,iso(night))
  const [work]=await h.list('work')
  assert.equal(work.data.receipts.length,2)
  assert.equal(work.data.status,'completed')
  assert.equal(h.events.length,0)
  assert.equal((await h.list('message')).filter(o=>o.author==='bot').length,2)
})

test('水位不越过同一时刻后到的原件，每夜最多六条，重试不重复，次日只读增量',async t=>{
  const h=await nightly(t,async(input,n)=>{
    const {corpus}=JSON.parse(input.text)
    if(n===1)await h.message('late','同一时间稍后送达',{},night)
    return output({additions:Array.from({length:9},(_,i)=>({
      title:'习惯',text:'长期偏好 '+n+'-'+i,refs:[ref(corpus[0])]
    }))})
  })
  await h.message('first','第一条',{},night)
  await h.run()
  assert.equal((await h.list('memory')).length,6)
  await h.put('work',{kind:'tidy',status:'queued',occurrence:'2026-12-27',refs:[]},'delayed','system')
  await h.run()
  assert.equal((await h.list('memory')).length,6)
  assert.deepEqual(JSON.parse(h.turns[1].text).corpus.map(o=>o.id),['late'])
  h.advance(day)
  await h.message('next','第二天的新消息')
  await h.run()
  assert.deepEqual(JSON.parse(h.turns[2].text).corpus.map(o=>o.id),['next'])
  assert.equal((await h.list('memory')).length,12)
  assert.equal((await h.cursor()).added,6)
})

test('同一时间戳跨批的原话不丢失不重复，空闲夜不再次反思',async t=>{
  const h=await nightly(t,async()=>output({additions:[],ops:[]}))
  await h.tx(tx=>{
    for(let i=0;i<127;i++)tx.put('record',{text:'独立原话 '+i},'batch-'+i,{at:iso(night-1),author:'user'})
  })
  await h.run()
  h.advance(day)
  await h.run()
  h.advance(day)
  await h.run()
  const batches=h.turns.map(turn=>JSON.parse(turn.text).corpus)
  assert.deepEqual(batches.map(b=>b.length),[120,7])
  assert.equal(new Set(batches.flat().map(o=>o.id)).size,127)
  assert.equal((await h.cursor()).reflectionCursor,iso(night+day))
  assert.equal(await h.tx(tx=>tx.history(state(tx,cursor).id).length),1)
})

test('反思只接受归档后重新强调的证据，修改数字不误拦，退役原件可追溯',async t=>{
  const text='我习惯清晨骑自行车 30 分钟'
  const h=await nightly(t,async(_,n)=>output({additions:[
    {title:'骑行',text,refs:[{id:n===1?'before':'after',v:1}]},
    {title:'骑行',text:text.replace('30','45'),refs:[{id:'other',v:1}]}
  ]}))
  await h.message('before',text,{},night-3*day)
  await h.message('other',text.replace('30','45'))
  await h.put('memory',{title:'旧记忆',text,status:'archived'},'old','bot',night-day)
  await h.run()
  assert.deepEqual((await h.list('memory')).filter(o=>o.id!=='old').map(o=>o.data.text),[text.replace('30','45')])
  h.advance(day)
  await h.message('after','请记住，'+text)
  await h.run()
  assert.ok((await h.list('memory')).some(o=>o.data.text===text&&o.data.status==='active'))
  assert.equal((await h.get('old')).data.status,'archived')
})

test('无工具写入仍受只读策略和本人拒绝的关联限制',async t=>{
  const h=await nightly(t,async(input,n)=>{
    const refs=JSON.parse(input.text).corpus.map(ref)
    return output({additions:[{title:'观察',text:'不能连在一起的两段话',refs},
      {title:'观察',text:'独立原话的线索 '+n,refs:refs.slice(0,1)}],ops:[{op:'retire',id:'existing'}]})
  })
  await h.put('memory',{text:'只读记忆'},'existing','bot')
  await h.put('record',{text:'独立记录'},'first')
  await h.put('policy',{rules:[{type:'memory',mode:'read_only'}]},'policy')
  await h.run()
  assert.equal((await h.list('memory')).length,1)
  assert.equal((await h.get('existing')).v,1)
  h.advance(day)
  await h.put('policy',{rules:[{id:'existing',mode:'read_only'}]},'policy')
  await h.put('record',{text:'另一篇独立记录'},'a')
  await h.put('record',{text:'无关的独立记录'},'b')
  await h.put('relation',{from:'a',to:'b',kind:'related_to',status:'rejected'},'reject')
  await h.run()
  const memories=await h.list('memory')
  assert.equal(memories.length,2)
  assert.equal((await h.get('existing')).v,1)
  assert.equal(memories.find(o=>o.id!=='existing').data.text,'独立原话的线索 2')
})

test('整理只动未锁定的锚点，保留原文，升降层，合并与淘汰共用 20% 上限并留回执',async t=>{
  const h=await nightly(t,async()=>output({ops:[
    {op:'retire',id:'mine'},{op:'merge',id:'m2',keep:'locked'},{op:'retire',id:'locked'},
    {op:'demote',id:'locked',topic:'拒绝'},{op:'merge',id:'locked',keep:'m2'},
    {op:'demote',id:'m0',topic:'散步',text:'篡改原意'},{op:'promote',id:'m1'},
    {op:'merge',id:'m3',keep:'m2'},{op:'retire',id:'m2'},{op:'retire',id:'m4'},{op:'retire',id:'m5'}
  ]}))
  await h.put('memory',{text:'我的决定'},'mine')
  await h.put('memory',{text:'锁定的原则',ownerLocked:true},'locked','bot')
  for(let i=0;i<10;i++)await h.put('memory',{text:'原文'+i,...(i===1?{status:'topic',topic:'习惯'}:{})},'m'+i,'bot')
  await h.run()
  assert.doesNotMatch(h.turns[0].text,/我的决定|锁定的原则/)
  const demoted=await h.get('m0'),promoted=await h.get('m1')
  assert.equal(demoted.data.text,'原文0')
  assert.equal(demoted.data.tier,'topic')
  assert.equal(demoted.data.status,'topic')
  assert.equal(demoted.data.topic,'散步')
  assert.equal(promoted.data.tier,'core')
  assert.equal(promoted.data.status,'active')
  for(const id of ['mine','locked','m2','m5'])assert.equal((await h.get(id)).v,1,id)
  for(const id of ['m3','m4'])assert.equal((await h.get(id)).data.status,'archived')
  assert.equal((await h.list('work'))[0].data.receipts.length,4)
  assert.deepEqual(await h.tx(tx=>tx.history('m3').map(o=>o.v)),[2,1])
})

test('沿用旧数组整理，空批次和后台限制安静跳过，格式失败或证据失效不前移水位',async t=>{
  const h=await nightly(t,async(_,n)=>{
    if(n===1)return {text:'not JSON'}
    if(n===2)await h.put('record',{text:'已改写原意'},'source')
    return output([{op:'demote',id:'legacy',topic:'旧专题'}])
  })
  await h.put('record',{text:'摘录',quote:true},'external')
  await h.run()
  assert.equal(h.turns.length,0)
  await h.put('record',{text:'本人原话'},'source')
  await h.put('policy',{background:false},'policy')
  await h.run()
  await h.put('policy',{disabledTools:['apply_change']},'policy')
  await h.run()
  assert.equal(h.turns.length,0)
  await h.put('policy',{},'policy')
  await h.put('memory',{text:'旧记忆'},'legacy','bot')
  await h.run()
  assert.equal(await h.cursor(),undefined)
  h.advance(day)
  await h.run()
  assert.equal(await h.cursor(),undefined)
  assert.equal((await h.get('legacy')).v,1)
  h.advance(day)
  await h.run()
  assert.equal((await h.get('legacy')).data.tier,'topic')
  assert.equal((await h.cursor()).reflectionCursor,iso(h.now()))
})
