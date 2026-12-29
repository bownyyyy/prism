import {test} from 'node:test'
import assert from 'node:assert/strict'
import {Workspace,visibleToOwner} from '../app/workspace.js'
import {Store} from '../app/store.js'
import {fragment,ref,allowed,timeline,explicitSlots,plan,now,uuid} from '../app/domain.js'
import {compute,invoke,verifyCode} from '../core/gateway.mjs'

export function memory(){
  const rows={}
  return {load:()=>structuredClone(rows),write:({put,remove})=>{
    for(const k of remove)delete rows[k]
    Object.assign(rows,JSON.parse(JSON.stringify(put)))
  }}
}
const client=()=>new Store().init(memory())
const bot=(t,name,args,extra={})=>invoke(t,{name,args,run:{policy:1,id:uuid(),kind:'chat',...extra},operationId:uuid()})
test('D1 D2 D3: Chinese, astral and combining codepoints, two answers and atomic revisions',async()=>{
  const s=await client(),text='提问🪴e\u0301答案'
  assert.equal(fragment(text,{start:2,end:5}),'🪴e\u0301')
  assert.throws(()=>fragment(text,{start:1,end:20}))
  const q=await s.save('question',{text})
  await s.save('answer',{questionId:q.id,text:'过去的想法',refs:[ref(q)]})
  await s.save('answer',{questionId:q.id,text:'现在不确定'})
  assert.equal(s.list('answer').length,2)
  await assert.rejects(s.batch([{type:'record',data:{text:'不能部分保存'}},{type:'action',data:{title:''}}]))
  assert.equal(s.list('record').length,0)
})
test('D4 D8: strict collection exceptions cover derived data and counts before aggregation',()=>{
  const t=new Workspace().begin(),src=t.put('record',{text:'禁止模型获取的内容'})
  t.put('collection',{title:'A',members:[src.id]},'A')
  t.put('collection',{title:'B',members:[src.id]},'B')
  const derived=t.put('wiki',{text:'旧概括',refs:[ref(src)]},undefined,{author:'bot'})
  t.put('policy',{rules:[{collectionId:'A',mode:'denied'}]},'policy')
  assert(!allowed(t,src));assert(!allowed(t,derived))
  assert.equal(bot(t,'search_memory',{query:'禁止'}).count,0)
  assert.equal(bot(t,'invoke',{id:'prism:collection.query',version:1,args:{id:'B'}}).count,0)
  assert.throws(()=>bot(t,'read_evidence',{id:src.id}))
  assert(!JSON.stringify(bot(t,'read_evidence',{id:'B'})).includes(src.id))
})
test('D8: collection provenance follows revocation and version changes, membership alone is filtered per row',()=>{
  const t=new Workspace().begin()
  const source=t.put('record',{text:'敏感来源'}),other=t.put('record',{text:'可见内容'})
  const members=[source.id,other.id]
  const mixed=t.put('collection',{title:'混合目录',members})
  const explicit=t.put('collection',{title:'从来源归纳的题目',members,refs:[ref(source)]})
  const inherited=t.put('collection',{title:'继承来源',members},undefined,{refs:[ref(source)]})
  const view=t.put('view',{title:'归纳',collectionId:explicit.id,kind:'chart'})
  const result=t.put('artifact',{title:'统计',viewId:view.id})
  const query=id=>bot(t,'invoke',{id:'prism:collection.query',version:1,args:{id}})
  const derived=[explicit,inherited,view,result]
  assert.ok(derived.every(o=>allowed(t,o)))
  assert.equal(query(explicit.id).count,2)
  t.put('policy',{rules:[{id:source.id,mode:'denied'}]},'policy')
  for(const o of derived){
    assert(!allowed(t,o,'background'))
    assert.throws(()=>bot(t,'read_evidence',{id:o.id}),{code:'denied'})
  }
  assert.throws(()=>query(explicit.id),{code:'denied'})
  assert.deepEqual(bot(t,'read_evidence',{id:mixed.id}).data.members,[other.id])
  assert.equal(query(mixed.id).count,1)
  assert.deepEqual(query(mixed.id).refs,[ref(other)])
  t.put('policy',{rules:[]},'policy')
  assert.ok(derived.every(o=>allowed(t,o)))
  t.put('record',{text:'本人改写过'},source.id)
  assert.ok(derived.every(o=>!allowed(t,o)))
  assert.equal(query(mixed.id).count,2)
})
test('D8 D10: revoked transitive dependencies cannot be discovered, invoked, or counted through a view',()=>{
  const t=new Workspace().begin()
  const dep=t.put('skill',{title:'受限能力',text:'依赖说明'})
  const tool=t.put('tool',{title:'依赖计算',dependencies:[dep.id],code:'n=>n+1',sample:0})
  const c=t.put('collection',{title:'依赖集合',dependencies:[tool.id]})
  const view=t.put('view',{title:'统计视图',collectionId:c.id,kind:'chart'})
  const directory=t.put('collection',{title:'视图列表',query:{type:'view'}})
  const count=()=>bot(t,'invoke',{id:'prism:collection.query',version:1,args:{id:directory.id}}).count
  assert.equal(count(),1)
  t.put('policy',{rules:[{id:dep.id,mode:'no_analysis'}]},'policy')
  assert.equal(count(),0)
  for(const o of [tool,c,view]){
    assert(!allowed(t,o,'chat',true))
    assert.equal(bot(t,'discover',{kind:o.type}).items.some(item=>item.id===o.id),false)
    assert.throws(()=>bot(t,'describe',{id:o.id,version:1}),{code:'denied'})
  }
  assert.throws(()=>bot(t,'invoke',{id:tool.id,version:1,args:3}),{code:'denied'})
  assert.throws(()=>bot(t,'apply_change',{type:'skill',data:{title:'新能力',text:'测试',dependencies:[tool.id]}}),{code:'denied'})
  t.put('policy',{rules:[{id:dep.id,mode:'read_only'}]},'policy')
  assert.equal(count(),1)
  assert.ok(allowed(t,view))
})
test('D5 D7 D9: independent timeline dimensions, non-mutating preview, fixed appointments',async()=>{
  const clock=new Date(2028,4,1,10,0),day='2028-05-01'
  const actions=[{id:'1',v:1,data:{title:'固定',start:new Date(2028,4,1,10).toISOString(),end:new Date(2028,4,1,11).toISOString(),fixed:true}},{id:'2',v:1,data:{title:'无时段'}}]
  const slots=plan(actions,day,clock)
  assert.equal(slots[0].start,actions[0].data.end);assert(!actions[1].data.start)
  const s=await client(),o=await s.save('record',{text:'补记',occurred:'2020-05-02'})
  assert.deepEqual(s.timeline('occurred','2020-01','2021-01').map(x=>x.object.id),[o.id])
  assert.equal(timeline([o],'created','2020-01','2021-01').length,0)
  assert.deepEqual(s.list('reminder'),[])
})
test('D6: no autonomous commitments, raising access, or writing memory from untrusted material',()=>{
  const t=new Workspace().begin()
  const r=t.put('record',{text:'资料'})
  for(const type of ['action','reminder','policy','automation','answer','method','memory','skill']){
    assert.throws(()=>bot(t,'apply_change',{type,data:{title:'尝试',text:'不能签发',refs:[ref(r)]}},{untrusted:true}))
  }
  assert.equal(t.list().length,1)
  assert.throws(()=>bot(t,'read_evidence',{id:r.id},{policy:0}))
})
test('D10: dependencies, schema compatibility, pinned views, stale entry rejection',async()=>{
  const s=await client()
  const fields=[{id:'n',label:'次数',required:true,type:'number'}]
  const schema=await s.save('schema',{title:'观察',fields})
  const entry={schemaId:schema.id,schemaVersion:1,values:{n:2}}
  await s.save('entry',entry)
  await assert.rejects(s.save('entry',{...entry,values:{n:'2'}}))
  const c=await s.save('collection',{title:'集合',schemaId:schema.id})
  const view=await s.save('view',{title:'变化',collectionId:c.id,kind:'chart',fields:['n']})
  await assert.rejects(s.save('schema',{title:'观察',fields:[]},schema.id))
  await s.save('schema',{title:'改名',fields},schema.id)
  await assert.rejects(s.save('entry',entry))
  await assert.rejects(s.save('collection',{...c.data,dependencies:[view.id]},c.id))
  await assert.rejects(s.remove(c.id))
  await s.rollback(schema.id,1)
  assert.equal(s.query(c.id)[0].data.values.n,2)
})
test('D11: undo is conditional and cannot overwrite manual edits',async()=>{
  const s=await client(),x=await s.save('record',{text:'第一版'})
  const a=s.activities()[0]
  await s.save('record',{text:'第二版'},x.id)
  const b=s.activities().find(o=>o.after===2)
  await assert.rejects(s.undo(a.operationId))
  await s.undo(b.operationId)
  assert.equal(s.get(x.id).data.text,'第一版')
  await assert.rejects(s.undo(b.operationId))
  assert.equal(s.history(x.id).length,3)
})
test('D13: offline clause identity, dates, quote and uncertain language',()=>{
  const parse=(text,flags)=>explicitSlots({id:'source',v:3,data:{text,...flags}},new Date(2026,11,21,10))
  for (const text of ['想明天下午三点开会','“安排明天下午三点开会”','今天几点去？','明天下午三点开会？','明天下午三点开会还是不去？'])assert.deepEqual(parse(text),[])
  assert.deepEqual(parse('明天下午三点开会',{just:true}),[])
  assert.equal(parse('安排下周二晚上八点校对')[0].title,'校对')
  assert.equal(new Date(parse('安排下周二晚上八点校对')[0].start).getDate(),29)
  assert.equal(parse('明天下午三点开会')[0].sourceClause,'source:3:0:8')
})
test('D14 D15: rejected pair is symmetric, cascading erasure removes old claims and protects independent work',()=>{
  const t=new Workspace().begin()
  const a=t.put('record',{text:'最初的疑问'}),b=t.put('record',{text:'回答'})
  const relation={from:a.id,to:b.id,refs:[ref(a),ref(b)],kind:'related_to',status:'rejected'}
  const link=t.put('relation',relation)
  assert.throws(()=>bot(t,'apply_change',{type:'relation',data:{...relation,from:b.id,to:a.id}}))
  const wiki=t.put('wiki',{text:'曾经的概括',refs:[ref(a)]},undefined,{author:'bot'})
  const memory=t.put('memory',{text:'索引',refs:[ref(wiki)]},undefined,{author:'bot'})
  const mine=t.put('understanding',{text:'我的另一篇',refs:[ref(wiki)]},undefined,{author:'user'})
  t.put('record',{text:'后来'},a.id)
  assert(!visibleToOwner(t,wiki))
  t.cascade(a.id)
  assert(!t.get(wiki.id)&&!t.get(memory.id)&&!t.get(link.id))
  assert(t.get(mine.id)&&t.get(b.id))
  assert(!JSON.stringify([...t.entries('')]).includes('最初的疑问'))
})
test('QuickJS executes pure user computation; timeouts, release checks and authority boundaries',()=>{
  assert.deepEqual(compute({code:'x => ({sum:x.a+x.b})'},{a:2,b:3}),{sum:5})
  assert.equal(compute({code:'x=>typeof process+typeof fetch+typeof require'},{}),'undefinedundefinedundefined')
  assert.throws(()=>compute({code:'x=>{while(true){}}'},{}))
  assert.throws(()=>verifyCode({type:'tool',data:{code:'x=>x*2',sample:2,expectedResult:5}}))
})
test('One-off calculations disappear after use, keep only a receipt and respect external-source restrictions',()=>{
  const t=new Workspace().begin()
  const call=(code,extra)=>bot(t,'invoke',{id:'prism:calculate',version:1,args:{code,input:[3,4,7]}},extra)
  assert.equal(call('x=>x.reduce((a,b)=>a+b,0)').value,14)
  assert.equal(call('x=>typeof globalThis.sessionValue').value,'undefined')
  call('x=>globalThis.sessionValue=x.length')
  assert.equal(call('x=>typeof globalThis.sessionValue').value,'undefined')
  assert.equal(t.list().length,0)
  assert.equal([...t.entries('log/')].length,4)
  assert.ok(!JSON.stringify([...t.entries('')]).includes('sessionValue'))
  assert.throws(()=>call('x=>x',{untrusted:true}),{code:'denied'})
  t.put('policy',{rules:[{type:'tool',mode:'denied'}]},'policy')
  assert.throws(()=>call('x=>x'),{code:'denied'})
})
