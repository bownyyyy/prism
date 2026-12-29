import test from 'node:test'
import assert from 'node:assert/strict'
import {Workspace,visibleToOwner} from '../app/workspace.js'
import {fragment,ref,uuid} from '../app/domain.js'
import {invoke,visible} from '../core/gateway.mjs'
import {toolsFor} from '../bot/context.mjs'

function setup(zone='UTC'){
  const t=new Workspace().begin()
  const put=(type,data,author='user',id)=>t.put(type,data,id,{author})
  const c=put('conversation',{title:'当前话题'})
  const message=put('message',{role:'user',text:'本人交代',zone,conversationId:c.id})
  const run={workId:uuid(),messageId:message.id,conversationId:c.id,id:uuid(),policy:1,kind:'chat'}
  const tool=(name,args)=>invoke(t,{name,args,run,operationId:uuid()})
  const builtin=(id,args)=>tool('invoke',{id:'prism:'+id,version:1,args})
  return {put,t,run,tool,builtin,message}
}
test('本人仍能查看停用记忆，检索、集合、时间线、活动、关联及动态引用均隔离',()=>{
  const {t,put,tool,builtin}=setup()
  const original=put('record',{text:'保存的原文'})
  const hidden=put('memory',{text:'无法检索的线索',status:'archived',refs:[ref(original)]},'bot')
  const off=put('memory',{text:'无法检索的线索',enabled:false})
  const quote=put('wiki',{text:'无法检索的线索',refs:[ref(hidden)]},'bot')
  const derived=put('claim',{text:'无法检索的线索',refs:[ref(quote)]},'bot')
  const link=put('relation',{from:original.id,to:hidden.id,status:'accepted',kind:'references'})
  const schema=put('schema',{title:'指向',fields:[{id:'citation',label:'引用',type:'ref'}]})
  const entry=put('entry',{schemaId:schema.id,schemaVersion:schema.v,values:{citation:hidden.id}})
  const objects=[hidden,off,quote,derived,link,entry]
  assert.ok(visibleToOwner(t,hidden))
  for(const item of objects){
    assert.equal(visible(t,item,'background'),false)
    assert.throws(()=>tool('read_evidence',{id:item.id}),{code:'denied'})
  }
  const group=put('collection',{title:'目录',members:[original.id,...objects.map(o=>o.id)]})
  assert.deepEqual(tool('read_evidence',{id:group.id}).data.members,[original.id])
  assert.deepEqual(builtin('collection.query',{id:group.id}).refs,[ref(original)])
  assert.equal(tool('follow_links',{id:original.id}).count,0)
  assert.equal(builtin('timeline',{dimension:'created',type:'memory'}).count,0)
  assert.equal(tool('search_memory',{query:'无法检索的线索'}).count,0)
  assert.ok(!JSON.stringify(builtin('activity',{})).includes(hidden.id))
})
test('知识证据按角色与版本判定，重复原件只计一次，助手和摘录只能保留归属',()=>{
  const {put,tool,message,t}=setup()
  const bot=put('message',{role:'assistant',text:'助手猜测',conversationId:message.data.conversationId},'bot')
  const original=put('record',{text:'🌱今天去图书馆了'})
  const quote=put('record',{text:'没有归属的摘录',quote:true})
  const copied=put('record',{text:'助手猜测',originalAuthor:'bot'})
  const story=put('experience',{text:'推演',refs:[ref(bot)]},'bot')
  const assumed=put('message',{role:'user',text:'假设我很讨厌图书馆',conversationId:message.data.conversationId})
  for(const type of ['memory','claim','wiki']){
    const legacy=put(type,{text:'旧版助手的无依据推测',refs:[ref(bot)]},'bot')
    assert.equal(visible(t,legacy),false)
    assert.ok(visibleToOwner(t,legacy))
    assert.equal(tool('search_memory',{query:'旧版助手的无依据推测',type}).count,0)
  }
  const write=(type,refs)=>tool('apply_change',{type,data:{title:'一点观察',text:'待核实',refs,evidence:{basis:['伪造']}}})
  for(const type of ['wiki','claim','memory']){
    for(const item of [bot,quote,copied,story,assumed]){
      assert.throws(()=>write(type,[ref(item)]),{code:'denied'})
    }
    assert.throws(()=>write(type,[{...ref(original),v:0}]),{code:'conflict'})
    const r=write(type,[ref(bot),ref(quote),ref(original),{...ref(original),start:1,end:3}])
    const d=t.get(r.id).data
    assert.equal(d.evidence.basis.length,1)
    assert.equal(d.evidence.basis[0].id,original.id)
    assert.equal(d.evidence.context[0].role,'assistant')
    assert.equal(d.evidence.context[1].attribution,'external')
    assert.equal(fragment(original.data.text,d.refs[3]),'今天')
  }
  put('record',{text:'本人改过了'},'user',original.id)
  assert.throws(()=>write('wiki',[ref(original)]),{code:'conflict'})
  assert.equal(tool('search_memory',{query:'待核实'}).count,0)
})
test('已拒绝的关联、两端组合和衍生线索在移除关系后也不重新出现',()=>{
  const {put,t,tool}=setup()
  const a=put('record',{text:'第一页'}),b=put('record',{text:'第二页'}),refs=[ref(a),ref(b)]
  const claim=put('claim',{text:'站不住的归因',refs},'bot')
  const link=put('relation',{from:b.id,to:a.id,kind:'related_to',status:'rejected',refs})
  assert.equal(visible(t,link),false)
  assert.equal(visible(t,claim),false)
  t.put('relation',{},link.id,{author:'user',deleted:true})
  assert.equal(visible(t,claim),false)
  assert.throws(()=>tool('apply_change',{type:'wiki',data:{title:'换名',text:'换说法',refs}}),{code:'denied'})
  assert.equal(tool('read_evidence',{id:a.id}).text,'第一页')
})
test('日程按时区的半开交集处理夏令时、跨午夜、点事项、截止与无时段事项',()=>{
  const {put,tool}=setup('America/New_York')
  const action=(title,start,end,extra={})=>put('action',{title,start,end,...extra})
  action('开始前结束','2026-03-08T03:00Z','2026-03-08T05:00Z')
  action('跨两天','2026-03-07T22:00Z','2026-03-09T20:00Z')
  action('零点','2026-03-08T05:00Z')
  action('最后一刻','2026-03-09T03:59:59.999Z')
  action('次日零点','2026-03-09T04:00Z')
  action('截止',undefined,undefined,{deadline:'2026-03-08'})
  action('明天截止',undefined,undefined,{deadline:'2026-03-09'})
  action('浮动')
  action('已办','2026-03-08T10:00Z',undefined,{done:true})
  const secret=action('不公开','2026-03-08T10:00Z')
  put('policy',{rules:[{id:secret.id,mode:'denied'}]},'user','policy')
  const query=date=>tool('get_day_context',{date}).items.map(o=>o.title).sort()
  assert.deepEqual(query('2026-03-08'),['跨两天','零点','最后一刻','浮动','截止'].sort())
  action('第一次一点半','2026-11-01T05:30Z')
  action('第二次一点半','2026-11-01T06:30Z')
  assert.deepEqual(query('2026-11-01'),['第一次一点半','第二次一点半','浮动'].sort())
  assert.throws(()=>query('2026-02-30'),{code:'invalid'})
  for(const name of ['get_day_context','follow_links']){
    const def=toolsFor('chat').find(t=>t.name===name)
    assert.deepEqual(def.inputSchema.properties.cursor,{type:'integer',minimum:0})
    assert.throws(()=>tool(name,{date:'2026-03-08',id:secret.id,cursor:-1}),e=>['invalid','denied'].includes(e.code))
  }
})
