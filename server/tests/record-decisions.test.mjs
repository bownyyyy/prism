import {test} from 'node:test'
import assert from 'node:assert/strict'
import {Store} from '../app/store.js'
import {uuid,explicitSlots,fragment} from '../app/domain.js'
import {captureClauses} from '../bot/clauses.mjs'
import {start} from '../core/service.mjs'

const text='明天下午三点开会。\n近期要办：送修镜头📷。长期方向：学会自己冲洗胶卷。'
const sample=(data={},v=1)=>({id:'note',type:'record',v,author:'user',created:new Date().toISOString(),data:{text,...data}})
test('D13: only an unambiguous first capture can authorize a new floating item or direction',()=>{
  const o=sample()
  const [slot,task,direction]=captureClauses(o,Date.now())
  assert.equal(slot.sourceClause,explicitSlots(o)[0].sourceClause)
  assert.equal(fragment(text,task),'近期要办：送修镜头📷。')
  assert.equal(fragment(text,direction),'长期方向：学会自己冲洗胶卷。')
  for(const flag of ['quote','just','source','occurred','imported','originalAuthor']){
    const flagged=sample({[flag]:true})
    assert.deepEqual(captureClauses(flagged,Date.now()),[])
    assert.deepEqual(explicitSlots(flagged),[])
  }
  for(const raw of ['以后想去学摄影','长期方向：学摄影。算了','待办：冲印照片吗','例如\n待办：送修','“长期目标：整理资料”']){
    assert.deepEqual(captureClauses(sample({text:raw}),Date.now()),[])
  }
  assert.deepEqual(captureClauses(sample({},2),Date.now()),[])
  assert.deepEqual(captureClauses(o,Date.now()+86400000),[])
})

test('D13: real offline sync, read-back from Bot, manual reschedule preserved, later undo and no reminders',async ctx=>{
  let answer
  const runner={enabled:true,forget:async()=>{},turn:async input=>{
    const {decisions}=JSON.parse(input.text)
    const apply=sourceClause=>input.onTool({name:'record_decision',callId:uuid(),args:{sourceClause,title:'未经本人确认',start:'2051-01-01'}})
    const results=[]
    for(const option of decisions)results.push(await apply(option.sourceClause))
    results.push(await apply(decisions[1].sourceClause),await apply('not-an-anchor'))
    answer=results
    return {text:'NO_REPLY'}
  }}
  const server=await start({sqlite:':memory:',runner,runtimeOptions:{lookDelay:0,intervalMs:60000,tidy:false}})
  const s=await new Store().init({load:()=>({}),write:()=>{}})
  ctx.after(async()=>{s.stop();await server.close()})
  const record=await s.save('record',{text})
  const action=s.list('action')[0]
  const moved=new Date(Date.parse(action.data.start)+7200000).toISOString()
  await s.save('action',{...action.data,start:moved},action.id)
  await s.pair(server.origin,(await server.invite()).code,'测试')
  s.stop()
  await server.runtime.tick()
  await server.runtime.idle()
  await s.sync()
  assert.equal(answer[0].manual,true)
  assert.equal(answer[1].status,'committed')
  assert.equal(answer[2].status,'committed')
  assert.equal(answer[3].duplicate,true)
  assert.equal(answer[4].error,'denied')
  assert.equal(s.list('action').length,2)
  assert.equal(s.get(action.id).data.start,moved)
  const task=s.get(answer[1].id)
  assert.equal(task.data.title,'送修镜头📷')
  assert.equal(task.data.start,undefined)
  assert.equal(task.refs[0].id,record.id)
  assert.equal(s.list('direction')[0].data.title,'学会自己冲洗胶卷')
  assert.equal(s.list('reminder').length,0)
  assert.equal(s.list('message').length,0)
  const work=s.list('work')[0]
  assert.equal(work.data.receipts.length,2)
  await s.undoWork(work.id)
  await s.sync()
  assert.deepEqual(s.list('action').map(x=>x.id),[action.id])
  assert.equal(s.list('direction').length,0)
  assert.equal(s.get(record.id).data.text,text)
})
