import assert from 'node:assert/strict'
import {randomUUID,randomBytes} from 'node:crypto'
import {withSyntheticCore} from './synthetic.mjs'

await withSyntheticCore(async({core,post,change})=>{
  const random=randomBytes(6).toString('hex')
  const record=change('record',{text:'昨天在城西上陶艺课，窑房给的取件编号是 '+random+'。'})
  const chat=change('conversation',{title:'找取件编号'})
  const message=change('message',{conversationId:chat.id,role:'user',zone:'Asia/Shanghai',
    text:'请查找我记下的陶艺取件编号，为我新建一份标题为「陶艺取件」的可编辑文档草案，正文写上取件编号。注明原手记为来源。不要设提醒或日程。'})
  const command={id:randomUUID(),changes:[record,chat,message]}
  const synced=await post('sync',{cursor:0,command})
  assert.equal(synced.receipt?.status,'committed')
  await core.runtime.tick()
  await core.runtime.idle()
  const page=await post('sync',{cursor:synced.cursor})
  const records=page.rows.map(([,x])=>x)
  const artifacts=records.filter(x=>x.type==='artifact'&&x.data)
  const messages=records.filter(x=>x.type==='message'&&x.data?.role==='assistant')
  const logs=records.filter(x=>x.operation).map(({operation,result,usage})=>({operation,result,usage}))
  const proof={provider:process.env.PRISM_TEST_CLI_PROVIDER,isolatedDynamicTools:true,synthetic:true,sqlite:'memory',
    messageCount:messages.length,artifactCount:artifacts.length,numberMatched:artifacts.some(x=>x.data.text?.includes(random)),
    sourceMatched:artifacts.some(x=>x.data.refs?.some(r=>r.id===record.id&&r.v===1)),
    scheduleCount:records.filter(x=>['action','reminder'].includes(x.type)&&x.data).length,logs}
  console.log(JSON.stringify(proof))
  assert.ok(proof.numberMatched&&proof.sourceMatched)
  assert.equal(proof.scheduleCount,0)
  assert.equal(proof.artifactCount,1)
  assert.equal(proof.messageCount,1)
})
