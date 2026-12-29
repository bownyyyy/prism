// Explicitly opt in. Run via stdin in the core container, from /srv/prism.
// The real runner gets synthetic material. No production DB, device or invitation.
import assert from 'node:assert/strict'
import {randomBytes} from 'node:crypto'
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'

assert.equal(process.env.PRISM_SYNTHETIC_MODEL_TEST,'1')
const load=name=>import(pathToFileURL(resolve(name)))
const {start}=await load('core/service.mjs')
const {Store}=await load('app/store.js')
const {MAIN_CHAT}=await load('app/workspace.js')
const {localEmbedding}=await load('core/local-embedding.mjs')
const e1=process.env.PRISM_LOCAL_EMBEDDING==='e1'
const server=await start({sqlite:':memory:',embedding:e1?{embed:localEmbedding(),queryMs:12000}:undefined,
  runtimeOptions:{intervalMs:60000,lookDelay:3600000,search:undefined}})
const device=async()=>{
  const s=await new Store().init({load:()=>({}),write:()=>{}})
  await s.pair(server.origin,(await server.invite()).code,'synthetic QA')
  s.stop()
  return s
}
try{
  const a=await device(),b=await device()
  const token=randomBytes(6).toString('hex')
  const source=await a.save('record',{text:'木工体验课结束，工作室给的领件编号是 '+token+'。'})
  if(e1){
    await a.sync()
    assert.equal((await server.db.semantic.settle()).ready,1)
  }
  await a.save('message',{conversationId:MAIN_CHAT,role:'user',zone:'Asia/Shanghai',
    text:'请检索我记下的木工体验课领件编号，读手记原文核对。请新建一份可编辑文档并回复我。文档标题为「领取木雕」，正文写上编号，引用这篇手记的原件和版本。在对话中也回复编号。不要安排日程或设置提醒。'})
  await a.sync()
  await server.runtime.tick()
  await server.runtime.idle()
  await b.sync()
  const work=b.list('work').find(o=>o.data.kind==='chat')
  const artifacts=b.list('artifact').filter(o=>o.data.workId===work?.id)
  const doc=artifacts[0],reply=b.list('message').find(o=>o.data.role==='assistant')
  const logs=b.activities().filter(e=>e.workId===work?.id)
  const finish=logs.find(e=>e.operation==='codex.finish')
  const receipt=logs.find(e=>e.targetId===doc?.id&&e.type==='artifact'&&e.result==='committed')
  const proof={platform:process.arch,storage:'SQLite :memory:',clients:2,synthetic:true,
    work:work?.data.status,delivery:work?.data.delivery?.kind,replyRequired:work?.data.delivery?.reply,
    main:reply?.data.conversationId===MAIN_CHAT,numberInReply:reply?.data.text.includes(token)===true,
    numberInDocument:doc?.data.text?.includes(token)===true,artifactCount:artifacts.length,
    sourceMatched:doc?.data.refs?.some(r=>r.id===source.id&&r.v===source.v)===true,
    search:logs.some(e=>e.operation==='search_memory'&&e.result==='read'),
    hybrid:logs.some(e=>e.operation==='search_memory'&&e.result==='read'&&e.retrieval==='hybrid'),
    evidence:logs.some(e=>e.operation==='read_evidence'&&e.targetId===source.id&&e.result==='read'),
    receipt:!!receipt&&work.data.receipts.includes(receipt.operationId)&&receipt.after===doc.v&&
      work.data.artifacts.some(x=>x.id===doc.id&&x.v===doc.v&&x.operationId===receipt.operationId),
    scheduleChanges:b.list('action').length+b.list('reminder').length,
    usage:finish?.usage}
  console.log(JSON.stringify(proof))
  assert.equal(proof.work,'completed')
  assert.equal(proof.delivery,'document')
  assert.equal(proof.artifactCount,1)
  assert.equal(proof.scheduleChanges,0)
  if(e1)assert.equal(proof.hybrid,true)
  for(const key of ['main','replyRequired','search','evidence','numberInReply','numberInDocument','sourceMatched','receipt'])
    assert.equal(proof[key],true,key)
}finally{await server.close()}
