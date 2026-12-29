// Opt-in, entirely synthetic. No personal workspace, customer data or credentials read by Prism.
import {openSession} from '../bot/codex.mjs'
import {randomBytes} from 'node:crypto'
import assert from 'node:assert/strict'
if(process.env.PRISM_SYNTHETIC_MODEL_TEST!=='1') throw new Error('Set PRISM_SYNTHETIC_MODEL_TEST=1 for a metered, synthetic-only round trip')
const key=randomBytes(5).toString('hex')
const tools=[{type:'function',name:'search_memory',description:'Look up the test reference by keyword',inputSchema:{type:'object',properties:{query:{type:'string'}},required:['query'],additionalProperties:false}}]
const session=await openSession({binary:process.env.PRISM_CODEX_BIN,syntheticLogin:process.env.PRISM_TEST_CLI_PROVIDER||'openai',instructions:'You are Prism. Use the tools to resolve test references. Only synthetic test data are in scope.',tools})
let called=0
const onTool=async({name,args})=>{
  if(name!=='search_memory'||!args.query.includes('桔梗')) return {error:'not_found'}
  called++
  return {text:key}
}
try{
  const first=await session.turn({text:'请查找手记中「桔梗」的测试编号。仅回复工具返回的编号。',onTool,signal:AbortSignal.timeout(90000)})
  assert.ok(called>0&&first.text.includes(key))
  console.log(JSON.stringify({step:1,model:first.model,dynamicToolCalls:called,syntheticReferenceMatched:true,usage:first.usage}))
  const second=await session.turn({text:'直接说出刚才测试编号的最后三位，不要再查询。',onTool,signal:AbortSignal.timeout(90000)})
  assert.ok(second.text.includes(key.slice(-3)))
  console.log(JSON.stringify({step:2,threadRecallMatched:true,usage:second.usage}))
}finally{await session.close()}

