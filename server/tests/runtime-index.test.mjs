import test from 'node:test'
import assert from 'node:assert/strict'
import {database} from '../core/database.mjs'
import {reader,allowed} from '../core/visibility.mjs'
import {Workspace} from '../app/workspace.js'
import {ref} from '../app/domain.js'
import {accept,update} from '../bot/work.mjs'

test('事务内收件顺序、回滚、上一项删除、控制改口与跨话题尾项',async t=>{
  const db=await database({sqlite:':memory:'})
  t.after(()=>db.close())
  const now=Date.parse('2026-12-27T08:00Z')
  const send=(tx,id,chat='A',mode='queue')=>{
    const m=tx.put('message',{role:'user',conversationId:chat,text:id,mode},id,{author:'user'})
    return accept(tx,m,{visible:allowed,now})
  }
  const [first,last]=await db.tx(tx=>{
    for(const id of ['A','B'])tx.put('conversation',{title:id},id)
    const first=send(tx,'a1'),last=send(tx,'a2')
    assert.equal(tx.chatTail('A'),last)
    assert.equal(last.data.sequence,2)
    assert.equal(send(tx,'b1','B').data.sequence,1)
    assert.equal(tx.workForMessage('a1'),first)
    return [first,last]
  })
  await assert.rejects(db.tx(tx=>{
    send(tx,'a3')
    update(tx,tx.get(first.id),{status:'waiting',question:'待撤回'})
    assert.equal(tx.unfinished().length,1)
    assert.equal(tx.chatTail('A').data.sequence,3)
    throw Error('rollback')
  }),/rollback/)
  await db.tx(tx=>{
    assert.equal(tx.unfinished().length,0)
    assert.equal(tx.workForMessage('a3'),undefined)
    assert.equal(tx.chatTail('A').id,last.id)
    const amended=send(tx,'change','A','amend')
    assert.equal(amended.id,last.id)
    assert.equal(tx.workForMessage('a2').id,last.id)
    assert.equal(tx.workForMessage('change').id,last.id)
  })
  await db.tx(tx=>{
    tx.cascade('change')
    assert.equal(tx.chatTail('A').id,first.id)
    assert.equal(tx.workForMessage('change'),undefined)
  })
  await db.tx(tx=>{
    assert.equal(tx.chatTail('B').data.messageId,'b1')
    const next=send(tx,'a4')
    assert.equal(next.data.sequence,2)
    assert.equal(next.data.priorIds.at(-1),'a1')
  })
})

test('失败的引用树不能带出被禁止的节点，查询顺序和以往授权不影响下一次校验',()=>{
  const t=new Workspace().begin()
  const put=(type,data,id)=>t.put(type,data,id,{author:'user'})
  const a=put('record',{text:'普通资料'})
  const b=put('record',{text:'不可读取'})
  const marked=put('memory',{text:'归档',status:'archived'})
  const ok=put('topic',{title:'可读',refs:[ref(a)]})
  const mixed=put('topic',{title:'不可读',refs:[ref(a),ref(b)]})
  const disabled=put('topic',{title:'不可读',refs:[ref(marked)]})
  const root=put('artifact',{title:'嵌套',refs:[ref(mixed),ref(ok)]})
  const previous=reader(t,'chat')
  assert.equal(previous(root),true)
  put('policy',{rules:[{id:b.id,mode:'no_analysis'}]},'policy')
  assert.equal(previous(root),false)
  const rows=[root,b,mixed,ok,a,disabled,marked]
  for(const input of [rows,rows.toReversed(),[ok,root,mixed,b,b,disabled,a]]){
    const read=reader(t,'chat')
    for(const o of input)assert.equal(read(o),allowed(t,o,'chat'),o.id)
    assert.equal(read(b),false)
    assert.equal(read(ok),true)
  }
  const source=put('record',{text:'已改'},a.id)
  assert.equal(previous(ok),false)
  const read=reader(t,'chat')
  assert.equal(read(source),true)
  assert.equal(read(ok),false)
  assert.equal(read(disabled),false)
})

test('授权检查不返回工作自身，不能通过主动探索重新读出被当前手记拒绝的另一端',async()=>{
  const {invoke}=await import('../core/gateway.mjs')
  const t=new Workspace().begin()
  const a=t.put('record',{text:'当前材料'},'a',{author:'user'})
  const b=t.put('record',{text:'无关线索'},'b',{author:'user'})
  t.put('relation',{from:a.id,to:b.id,kind:'related_to',status:'rejected'})
  const work=t.put('work',{kind:'look',sourceId:a.id,status:'running',refs:[ref(a)]})
  const run={kind:'look',workId:work.id,policy:1}
  const request=(name,args)=>invoke(t,{name,args,run,operationId:crypto.randomUUID()})
  assert.throws(()=>request('read_evidence',{id:work.id}),{code:'denied'})
  assert.throws(()=>request('read_evidence',{id:b.id}),{code:'denied'})
  assert.equal(request('search_memory',{query:'无关线索',type:'record'}).count,0)
  run.kind='chat'
  assert.equal(request('read_evidence',{id:b.id}).text,'无关线索')
})
