import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {withSyntheticCore} from './synthetic.mjs'

await withSyntheticCore(async({core,post,change})=>{
  const q=change('record',{text:'究竟怎样才能在下班后停止反复琢磨白天的工作？'})
  q.at='2026-09-13T11:00:00Z'
  const unrelated=change('record',{text:'同事下班后买了本《白天的工作》，扉页印刷错了。'})
  unrelated.at='2026-10-11T11:00:00Z'
  const episode=change('record',{text:'进门直接去阳台给月季修枝。绿叶间冒出两枚花苞，抬头已近八点，竟忘了午间那场争论。'})
  episode.at='2026-12-11T11:00:00Z'
  const write=async change=>{
    const page=await post('sync',{cursor:0,command:{id:randomUUID(),changes:[change]}})
    assert.equal(page.receipt?.status,'committed')
    await core.runtime.tick()
    await core.runtime.idle()
  }
  const results=()=>core.db.tx(t=>{
    const links=t.list('relation').filter(o=>o.data.kind==='related_to'&&o.data.status==='candidate')
    const paired=o=>[o.data.from,o.data.to].every(id=>[q.id,episode.id].includes(id))
    const hit=links.find(paired)
    const logs=[...t.entries('log/')].map(([,x])=>x)
    const reads=logs.filter(l=>l.operation==='read_evidence')
    const proof={provider:process.env.PRISM_TEST_CLI_PROVIDER,isolatedDynamicTools:true,synthetic:true,
      candidates:links.length,pairFound:!!hit,reason:hit?.data.reason,
      bothOriginalsRead:[q,episode].every(x=>reads.some(e=>e.targetId===x.id&&e.result==='read')),
      distractorRejected:!links.some(o=>[o.data.from,o.data.to].includes(unrelated.id)),
      memory:t.list('memory').length,wiki:t.list('wiki').length,messages:t.list('message').length,
      usage:logs.filter(e=>e.operation==='codex.finish').map(e=>e.usage),
      failed:logs.filter(e=>e.operation==='codex.stop').length}
    return {hit,proof}
  })
  for(const item of [q,unrelated,episode]) await write(item)
  const {hit,proof}=await results()
  console.log(JSON.stringify({phase:'first',...proof}))
  assert.ok(hit&&proof.bothOriginalsRead&&proof.distractorRejected)
  assert.equal(proof.messages,0)
  await write({...change('relation',{...hit.data,status:'rejected'}),id:hit.id,expected:hit.v})
  await write({...change('record',{...episode.data,text:episode.data.text+'花瓣上还有几滴雨。'}),id:episode.id,expected:1})
  const after=await results()
  console.log(JSON.stringify({phase:'after-rejection',...after.proof}))
  assert.equal(after.proof.pairFound,false)
  assert.equal(after.proof.candidates,0)
  assert.equal(after.proof.failed,0)
},{delay:0})
