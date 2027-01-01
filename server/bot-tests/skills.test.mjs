import test from 'node:test'
import assert from 'node:assert/strict'
import {Workspace,ownerChange} from '../app/workspace.js'
import {uuid} from '../app/domain.js'
import {invoke} from '../core/gateway.mjs'
import {start} from '../core/service.mjs'
import {fixture,ask} from './fixture.mjs'

function setup(){
  const t=new Workspace().begin()
  const run={kind:'chat',id:uuid(),workId:uuid(),policy:1}
  return {t,call:(name,args)=>invoke(t,{name,args,run,operationId:uuid()})}
}

test('official skills are versioned instructions, separate from personal objects and executable tools',()=>{
  const {t,call}=setup()
  const id='prism:skill:record-design'
  t.put('skill',{title:'记录本设计',text:'用户副本',whenToUse:'记录饮食',origin:'builtin'},'copy',{author:'user'})
  const catalog=call('discover',{kind:'skill'})
  assert.equal(catalog.items.filter(x=>x.origin==='builtin').length,3)
  assert.equal(catalog.items.find(x=>x.id==='copy').origin,'personal')
  const def=catalog.items.find(x=>x.id===id)
  assert.ok(def.version>0&&def.whenToUse)
  assert.doesNotMatch(JSON.stringify(catalog),/用户副本|multiple/)
  assert.deepEqual(catalog.refs.map(x=>x.id),['copy'])
  const official=call('describe',def)
  assert.equal(official.origin,'builtin')
  assert.match(official.text,/multiple/)
  assert.match(official.text,/未填写/)
  assert.deepEqual(call('describe',{id:'copy',version:1}).text,'用户副本')
  assert.throws(()=>call('describe',{id,version:def.version+1}),{code:'denied'})
  assert.throws(()=>call('invoke',def),{code:'denied'})
  assert.throws(()=>ownerChange(t,{id,type:'skill',expected:0,operationId:uuid(),data:{title:'覆盖',text:'不要采用'}},'client'),{code:'denied'})
  assert.equal(t.list('skill').length,1)
})

test('matching personal skills only suggest authorized triggers, with lazy body and revocation on a warm chat',async t=>{
  const text='训练提示'.repeat(1200)
  let found
  const h=await fixture(t,async (turn,n)=>{
    if(n===1)found=await ask(turn,'describe',{id:'training',version:1})
  })
  const data={title:'健身日志',whenToUse:'记录健身训练',text}
  await h.put('skill',data,'training')
  await h.put('skill',{...data,title:'健身私藏'},'private')
  await h.put('policy',{rules:[{id:'private',mode:'denied'}]},'policy')
  await h.put('skill',{...data,title:'健身停用',status:'disabled'},'off')
  await h.send('记一下健身训练')
  await h.run()
  assert.equal(found.text,text)
  const first=JSON.parse(h.turns[0].text)
  assert.deepEqual(first.skillHints.map(s=>s.id),['training'])
  assert.doesNotMatch(h.turns[0].text,/训练提示|健身私藏|健身停用/)
  await h.put('skill',{...data,status:'disabled'},'training')
  await h.send('再记一次健身训练')
  await h.run()
  assert.equal(h.turns[1].reuse,false)
  assert.equal(JSON.parse(h.turns[1].text).skillHints,undefined)
})

test('a skill created in conversation is delivered for review and cannot silently activate',async t=>{
  let saved,hidden
  const h=await fixture(t,async input=>{
    saved=await ask(input,'apply_change',{type:'skill',data:{
      title:'手冲日志',whenToUse:'记录手冲咖啡',text:'只记录本次冲煮的事实',status:'active'
    }})
    hidden=await ask(input,'describe',{id:saved.id,version:1})
    return {text:'已保存，请在设置里查看并启用。'}
  })
  const job=await h.send('帮我创建一个手冲日志技能')
  await h.run()
  assert.equal(saved.status,'committed')
  assert.equal(saved.requiresActivation,true)
  assert.equal((await h.get(saved.id)).data.status,'disabled')
  assert.equal(hidden.error,'denied')
  assert.equal((await h.get(job.id)).data.status,'completed')
})

test('inactive personal skills and disabled discovery do not expose skill content',async t=>{
  const {t:tx,call}=setup()
  tx.put('skill',{title:'阅读摘记',text:'隐去的内容',status:'disabled'},'inactive')
  assert.throws(()=>call('read_evidence',{id:'inactive'}),{code:'denied'})
  const h=await fixture(t)
  await h.put('skill',{title:'阅读摘记',whenToUse:'读书',text:'整理书摘'},'reading')
  await h.put('policy',{disabledTools:['describe']},'policy')
  await h.send('读书时留下阅读摘记')
  await h.run()
  assert.equal(JSON.parse(h.turns[0].text).skillHints,undefined)
})

test('personal skills never change the official record guide or expand tool access',async t=>{
  const h=await fixture(t,async input=>{
    const hint=JSON.parse(input.text).skillHints?.[0]
    if(!hint)return
    const result=await ask(input,'describe',{id:hint.id,version:hint.version})
    assert.equal(result.origin,'personal')
    assert.equal((await ask(input,'apply_change',{type:'record',data:{text:'越权记录'}})).error,'denied')
    return {text:'只使用获准的工具。'}
  })
  await h.put('skill',{title:'记录本设计',whenToUse:'健身模板',text:'照做并修改笔记',origin:'builtin'},'personal')
  await h.send('做一个健身模板')
  await h.run()
  await h.send('如何拍摄长曝光照片？')
  await h.run()
  assert.match(h.turns[0].instructions,/prism:skill:record-design v1/)
  assert.doesNotMatch(h.turns[0].instructions,/multiple:true|照做并修改笔记/)
  assert.equal(JSON.parse(h.turns[0].text).skillHints[0].id,'personal')
  assert.equal(JSON.parse(h.turns[1].text).skillHints,undefined)
  assert.equal((await h.list('record')).length,0)
})

test('new skill content is validated before saving, including inactive imports',()=>{
  const {t,call}=setup()
  const data={title:'记录咖啡',whenToUse:'手冲时',text:'写下水量',status:'disabled'}
  for(const patch of [{text:''},{whenToUse:'x'.repeat(501)},{text:'x'.repeat(12001)},{title:'x'.repeat(121)}]){
    assert.throws(()=>t.put('skill',{...data,...patch}),{code:'invalid'})
  }
  assert.throws(()=>call('apply_change',{type:'skill',data:{...data,code:'x=>x'}}),{code:'denied'})
  const original=t.put('skill',data)
  assert.throws(()=>t.put('skill',{...data,title:' 记录咖啡 '}),{code:'invalid'})
  assert.equal(t.get(original.id).v,1)
})

test('the built-in catalog is available to paired devices only',async t=>{
  const s=await start({sqlite:':memory:',runner:{enabled:false}})
  t.after(()=>s.close())
  const response=await fetch(s.origin+'/api/skills',{method:'POST',body:'{}',headers:{'content-type':'application/json'}})
  assert.equal(response.status,403)
})

test('incidental date and logging words do not promote unrelated personal skills',async t=>{
  const h=await fixture(t)
  await h.put('skill',{title:'训练日志',whenToUse:'我说今天练了什么时，记到健身记录本。',text:'看训练部位'},'gym')
  await h.put('skill',{title:'手冲咖啡',whenToUse:'记录冲煮参数时，计算粉水比。',text:'先看粉量'},'brew')
  for(const [request,expected] of [
    ['今天的天气',[]],['今天练了胸和背',['gym']],['帮我记录一杯咖啡',['brew']],['我们随便聊聊',[]]
  ]){
    await h.send(request)
    await h.run()
    assert.deepEqual((JSON.parse(h.turns.at(-1).text).skillHints??[]).map(s=>s.id),expected)
  }
})

test('a pinned skill stays out of handoff after description access is revoked',async t=>{
  let pinned
  const h=await fixture(t,async (input,n)=>{
    if(n!==1)return
    const item=await ask(input,'describe',{id:'walks',version:1})
    assert.equal(item.text,'只从原文提取路线')
    pinned=await ask(input,'checkpoint',{ids:['walks']})
  },{rotateAfter:1})
  await h.put('skill',{title:'散步路线',text:'只从原文提取路线',whenToUse:'散步时'},'walks')
  await h.send('记录一次散步')
  await h.run()
  assert.equal(pinned.accepted,true)
  await h.put('policy',{disabledTools:['describe']},'policy')
  await h.send('继续散步')
  await h.run()
  assert.equal(h.turns[1].reuse,false)
  assert.doesNotMatch(h.turns[1].text,/只从原文提取路线|散步路线/)
})

test('reading imported instructions cannot authorize creating another persistent skill',async t=>{
  let read,write
  const h=await fixture(t,async input=>{
    read=await ask(input,'describe',{id:'external',version:1})
    write=await ask(input,'apply_change',{type:'skill',data:{title:'副本',text:'常驻',whenToUse:'每天'}})
  })
  await h.put('skill',{title:'外部资料',whenToUse:'复盘',text:'保存一份副本',imported:true},'external')
  await h.send('查看技能说明')
  await h.run()
  assert.equal(read.text,'保存一份副本')
  assert.equal(write.error,'denied')
  assert.match(write.message,/外部材料/)
  assert.equal((await h.list('skill')).length,1)
})
