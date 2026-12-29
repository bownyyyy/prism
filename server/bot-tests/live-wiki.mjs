import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {withSyntheticCore} from './synthetic.mjs'

await withSyntheticCore(async({core,post,change})=>{
  const a=change('record',{text:'去图书馆写读后感，刚落座写了四页。'})
  a.at='2026-10-11T08:00:00Z'
  const b=change('record',{text:'图书馆今天很安静，读后感还是没动笔。书签夹在开头那页。'})
  b.at='2026-11-11T08:00:00Z'
  const c=change('record',{text:'换到图书馆写读后感，先抄了一句引文，接下来很顺。'})
  c.at='2026-12-11T08:00:00Z'
  const chat=change('conversation',{title:'写作观察'})
  const message=change('message',{conversationId:chat.id,role:'user',zone:'Asia/Shanghai',
    text:'请翻出我今年在图书馆写读后感的手记，整理成一份个人 Wiki，题目是「在哪里能开个头」。把例外单独放在例外字段，注明每一篇来源。不要把观察当成我的定论。'})
  const command={id:randomUUID(),changes:[a,b,c,chat,message]}
  const synced=await post('sync',{cursor:0,command})
  assert.equal(synced.receipt?.status,'committed')
  await core.runtime.tick()
  await core.runtime.idle()
  const page=await post('sync',{cursor:synced.cursor})
  const records=page.rows.map(([,x])=>x)
  const wiki=records.find(x=>x.type==='wiki'&&x.data)
  const logs=records.filter(x=>x.operation).map(({operation,result,usage})=>({operation,result,usage}))
  const proof={provider:process.env.PRISM_TEST_CLI_PROVIDER,isolatedDynamicTools:true,synthetic:true,sqlite:'memory',
    wikiCreated:!!wiki,exception:wiki?.data.exception,title:wiki?.data.title,
    allSourcesMatched:[a,b,c].every(item=>wiki?.data.refs?.some(r=>r.id===item.id&&r.v===1)),logs}
  console.log(JSON.stringify(proof))
  assert.ok(proof.wikiCreated&&proof.allSourcesMatched&&proof.exception)
})
