// Non-mutating release audit. Synthetic inputs, SQLite memory store, no model or network.
// This reports observations without asserting that any particular defect must persist.
import {database} from '../core/database.mjs'
import {invoke,policy,visible} from '../core/gateway.mjs'
import {createRuntime} from '../bot/runtime.mjs'
import {state,schedule} from '../bot/work.mjs'
import {randomUUID} from 'node:crypto'
import {strict as assert} from 'node:assert'

const report={environment:'SQLite :memory:, synthetic runner, no network'}
const db=await database({sqlite:':memory:'})
const first=Promise.withResolvers(),resume=Promise.withResolvers()
let turn=0
const runner={enabled:true,forget:async()=>{},async turn(input){
  turn++
  if(turn===1){
    const created=await input.onTool({name:'apply_change',args:{type:'artifact',data:{title:'测试草案',text:'草案第一版'}},callId:randomUUID()})
    first.resolve(created)
    await resume.promise
    return {text:'过期回复'}
  }
  if(turn===2){
    report.amendedInputReceipts=JSON.parse(input.text).receipts?.length??0
    const result=await input.onTool({name:'get_work',args:{},callId:randomUUID()})
    report.amendedToolReceipts=result.receipts?.length??0
  }
  return {text:''}
}}
const runtime=createRuntime({tx:db.tx,invoke,policy,visible,runner,clock:()=>Date.parse('2026-12-27T12:00:00Z')})
try{
  const chat=await db.tx(t=>t.put('conversation',{title:'隔离测试'},undefined,{author:'user'}))
  const send=text=>db.tx(t=>{
    const m=t.put('message',{text,conversationId:chat.id,role:'user',zone:'UTC'},undefined,{author:'user'})
    return runtime.accept(t,m)
  })
  const work=await send('请写一份草案')
  await runtime.tick()
  const commit=await first.promise
  assert.equal(commit.status,'committed')
  await db.tx(t=>{
    const w=t.get(work.id)
    report.receiptsBeforeAmend=state(t,'run/'+w.data.runId).data.receipts?.length??0
    runtime.accept(t,{type:'control',data:{workId:w.id,expected:w.v,action:'amend',text:'请改成第二版'}})
  })
  resume.resolve()
  await runtime.idle()
  await runtime.tick()
  await runtime.idle()
  await db.tx(t=>{
    const w=t.get(work.id)
    report.savedArtifacts=t.list('artifact').length
    report.workReceipts=w.data.receipts?.length??0
    report.afterAmend=w.data.status
    report.staleAssistantResponses=t.list('message').filter(o=>o.data.role==='assistant').length
  })
  const empty=await send('请提交一份新的文档并回复我')
  await runtime.tick()
  await runtime.idle()
  await db.tx(t=>{
    const w=t.get(empty.id)
    report.emptyTurn={status:w.data.status,receipts:w.data.receipts?.length??0,
      replies:t.list('message').filter(o=>o.data.workId===empty.id).length,
      artifacts:t.list('artifact').filter(o=>o.data.workId===empty.id).length}
    const run={id:randomUUID(),kind:'chat',messageId:w.data.messageId,workId:empty.id,policy:policy(t)}
    const tool=(name,args)=>invoke(t,{run,name,args,operationId:randomUUID()})
    const origin=t.put('record',{text:'测试来源'},undefined,{author:'user'})
    const memory=t.put('memory',{title:'旧偏好',text:'旧偏好',status:'archived',refs:[{id:origin.id,v:1}]},undefined,{author:'bot'})
    const result=tool('search_memory',{query:'旧偏好',type:'memory'})
    let read=false
    try{read=tool('read_evidence',{id:memory.id}).text==='旧偏好'}catch(e){if(e.code!=='denied')throw e}
    report.archivedMemory={listed:result.items.some(o=>o.id===memory.id),readable:read}
    const generated=t.put('message',{role:'assistant',text:'助手的推测',conversationId:chat.id},undefined,{author:'bot'})
    try{
      const wiki=tool('apply_change',{type:'wiki',data:{title:'测试判断',text:'虚构说法',refs:[{id:generated.id,v:1}]}})
      report.assistantOnlyWiki=wiki.status
    }catch(e){report.assistantOnlyWiki=e.code}
    t.put('action',{title:'跨午夜',start:'2026-12-26T23:15:00Z',end:'2026-12-27T06:00:00Z'},undefined,{author:'user'})
    report.overnightOnSecondDay=tool('get_day_context',{date:'2026-12-27'}).count
    for(let i=0;i<17;i++){
      const other=t.put('record',{text:'测试资料'+i},undefined,{author:'user'})
      t.put('relation',{from:origin.id,to:other.id,kind:'related_to',status:'accepted'},undefined,{author:'user'})
      t.put('action',{title:'测试日程'+i,start:'2026-12-28T09:00:00Z'},undefined,{author:'user'})
    }
    for(const [name,args] of [['follow_links',{id:origin.id}],['get_day_context',{date:'2026-12-28'}]]){
      const a=tool(name,args),b=tool(name,{...args,cursor:a.cursor})
      report[name]={available:a.count,cursor:a.cursor,firstPage:a.items.length,uniqueAcrossTwoPages:new Set([...a.items,...b.items].map(o=>o.id)).size}
    }
    const event=t.put('record',{text:'测试等待目标'},undefined,{author:'user'})
    const wait=t.put('work',{status:'waiting',kind:'chat',eventId:event.id,eventVersion:1,refs:[]})
    t.put('record',{},event.id,{author:'user',deleted:true,expected:1})
    schedule(t,{visible,now:Date.parse('2026-12-27T12:00:00Z')+100*86400000})
    report.afterRemovedWaitTarget100Days=t.get(wait.id).data.status
  })
  console.log(JSON.stringify(report,null,2))
}finally{
  resume.resolve()
  await runtime.stop()
  await db.close()
}
