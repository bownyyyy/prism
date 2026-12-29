// Real Codex app-server, model HTTP fixture confined to loopback. No model credentials.
import {createServer} from 'node:http'
import {once} from 'node:events'
import {randomUUID} from 'node:crypto'
import assert from 'node:assert/strict'
import {openSession,VERSION} from '../bot/codex.mjs'
import {createRunner} from '../bot/runner.mjs'
import {runnerClient} from '../bot/client.mjs'

const key=randomUUID(), secret=randomUUID(),tools=[{type:'function',name:'search_memory',description:'Read one fixture',inputSchema:{type:'object',properties:{query:{type:'string'}},required:['query'],additionalProperties:false}}]
let declarations,received=false,held,release,auth=true
const model=createServer(async(req,res)=>{
  if(!req.url.endsWith('/responses'))return res.writeHead(404).end()
  auth &&=req.headers.authorization==='Bearer local-fixture'
  const chunks=[]
  for await(const c of req)chunks.push(c)
  const body=JSON.parse(Buffer.concat(chunks))
  declarations=body.tools.map(t=>t.name??t.type)
  const previous=body.input.find(x=>x.type==='function_call_output')
  const tool={id:'fc_one',type:'function_call',name:'search_memory',call_id:'call_one',arguments:'{"query":"iris"}',status:'completed'}
  const answer={id:'msg_one',type:'message',role:'assistant',status:'completed',content:[{type:'output_text',text:'fixture passed',annotations:[]}]}
  const item=previous?answer:tool
  if(previous)received=JSON.stringify(previous).includes(key)
  if(held){held.resolve();await release.promise}
  res.writeHead(200,{'Content-Type':'text/event-stream'})
  const events=[
    {type:'response.created',response:{id:'response_one',status:'in_progress'}},
    {type:'response.output_item.added',output_index:0,item:{...item,status:'in_progress',...(previous?{content:[]}:{arguments:''})}},
    {type:'response.output_item.done',output_index:0,item},
    {type:'response.completed',response:{id:'response_one',status:'completed',output:[item],usage:{input_tokens:22,output_tokens:8,total_tokens:30}}}
  ]
  for(const [sequence_number,event] of events.entries())res.write('data: '+JSON.stringify({...event,sequence_number})+'\n\n')
  res.end()
})
model.listen(0,'127.0.0.1')
await once(model,'listening')
const server=createRunner({secret,apiKey:'local-fixture',open:options=>openSession({...options,fixturePort:model.address().port,
  model:'prism-fixture',binary:process.env.PRISM_CODEX_BIN,debug:console.error})})
server.listen(0,'127.0.0.1')
await once(server,'listening')
const url='http://127.0.0.1:'+server.address().port
const client=runnerClient({url,secret})
let calls=0
const input={sessionId:randomUUID(),runId:randomUUID(),instructions:'Read the fixture and reply.',tools,text:'test',signal:AbortSignal.timeout(90000),
  onDelta:()=>{},onTool:async({name,args})=>{
    assert.equal(name,'search_memory')
    assert.equal(args.query,'iris')
    calls++
    return {text:key}
  }}
try{
  assert.equal(await runnerClient({url,secret:randomUUID()}).health(),false)
  const first=await client.turn(input)
  assert.deepEqual(declarations,['search_memory'])
  assert.equal(first.text,'fixture passed')
  assert.equal(calls,1)
  assert.ok(received)
  assert.ok(auth,'missing fixture authorization')
  const abort=new AbortController()
  held=Promise.withResolvers()
  release=Promise.withResolvers()
  const secondId=randomUUID()
  const second=client.turn({...input,reuse:true,runId:secondId,signal:AbortSignal.any([abort.signal,input.signal])})
  second.catch(()=>{})
  await Promise.race([held.promise,second])
  assert.equal(await client.steer(input.runId,'old'),false)
  assert.equal(await client.steer(secondId,'change plan'),true)
  await client.forget(input.sessionId)
  release.resolve()
  await assert.rejects(second)
  assert.deepEqual(await client.turn({...input,reuse:true}),{missing:true})
  console.log(JSON.stringify({cli:VERSION,platform:process.platform,arch:process.arch,fixtureOnly:true,declarations,calls,received,
    envKeyVerified:auth,usage:first.usage,forgotten:true,interrupted:true,steerAccepted:true,staleSteerBlocked:true}))
}finally{
  release?.resolve()
  await server.dispose()
  model.closeAllConnections()
  model.close()
}

