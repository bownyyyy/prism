import test from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {once} from 'node:events'
import {createServer} from 'node:http'
import {openSession,providerOptions} from '../bot/codex.mjs'
import {createRunner,runnerOptions} from '../bot/runner.mjs'
import {runnerClient} from '../bot/client.mjs'

test('Runner defaults, explicit loopback binding and strict Responses configuration',async()=>{
  const defaults=runnerOptions({})
  assert.equal(defaults.host,'0.0.0.0')
  assert.equal(defaults.port,8321)
  assert.equal(defaults.provider.baseUrl,undefined)
  const options=runnerOptions({PRISM_RUNNER_BIND:'127.0.0.1',PRISM_RUNNER_PORT:'18321',
    PRISM_CODEX_BASE_URL:'http://127.0.0.1:8080/v1/',PRISM_CODEX_REASONING_EFFORT:'xhigh'})
  assert.deepEqual(options,{host:'127.0.0.1',port:18321,provider:{baseUrl:'http://127.0.0.1:8080/v1',reasoningEffort:'xhigh'}})
  for(const baseUrl of ['https://gateway.example/v1','http://[::1]:8080/v1','http://localhost:8080/v1'])
    assert.equal(providerOptions({baseUrl}).baseUrl,baseUrl)
  for(const baseUrl of ['',' ','file:///tmp/conf','ftp://localhost/v1','http://10.0.0.1/v1',
    'http://127.0.0.1.example/v1','http://0.0.0.0/v1','http://[::]/v1','https://user:password@server.test/v1',
    'https://@server.test','https://example.test/?secret=a','https://example.test/#key','https://example.test/\nextra','https://:0']){
    assert.throws(()=>runnerOptions({PRISM_CODEX_BASE_URL:baseUrl}),{message:'invalid_PRISM_CODEX_BASE_URL'})
  }
  for(const port of ['','0','1e3','123abc','65536','-1'])assert.throws(()=>runnerOptions({PRISM_RUNNER_PORT:port}))
  for(const host of ['','localhost','*'])assert.throws(()=>runnerOptions({PRISM_RUNNER_BIND:host}))
  assert.throws(()=>runnerOptions({PRISM_CODEX_REASONING_EFFORT:'wrong'}))
  const baseUrl='http://127.0.0.1:8080/v1'
  await assert.rejects(openSession({baseUrl,fixturePort:8080}),{code:'conflicting_provider'})
  await assert.rejects(openSession({baseUrl,syntheticLogin:'test'}),{code:'conflicting_provider'})
})

test('Runner fixes endpoint and effort across sessions independently of per-turn input',async t=>{
  const seen=[],secret=randomUUID(),apiKey='local-fixture'
  const options=runnerOptions({PRISM_RUNNER_BIND:'127.0.0.1',PRISM_CODEX_BASE_URL:'https://example.test/v1',
    PRISM_CODEX_REASONING_EFFORT:'low'})
  const server=createRunner({secret,apiKey,...options.provider,open:async args=>{
    seen.push(args)
    return {turn:async()=>({text:'done'}),close:async()=>{},alive:true}
  }})
  t.after(()=>server.dispose())
  server.listen(0,options.host)
  await once(server,'listening')
  assert.equal(server.address().address,'127.0.0.1')
  const client=runnerClient({secret,url:'http://127.0.0.1:'+server.address().port})
  for(let n=0;n<2;n++){
    const result=await client.turn({instructions:'test',tools:[],text:'test',sessionId:randomUUID(),runId:randomUUID(),
      baseUrl:'https://untrusted.example/v1',reasoningEffort:'high',apiKey:'ignored'})
    assert.equal(result.text,'done')
  }
  assert.equal(seen.length,2)
  for(const entry of seen){
    assert.equal(entry.baseUrl,options.provider.baseUrl)
    assert.equal(entry.reasoningEffort,'low')
    assert.equal(entry.apiKey,apiKey)
  }
})

// Optional real binary test. Supply only a CLI path, never an account or a real key.
test('Pinned CLI sends configured effort and synthetic authorization to loopback Responses path',{
  skip:!process.env.PRISM_CODEX_BIN,timeout:45000
},async t=>{
  const requests=[]
  const model=createServer(async(req,res)=>{
    const chunks=[]
    for await(const chunk of req)chunks.push(chunk)
    if(req.url!=='/gateway/v1/responses')return res.writeHead(404).end()
    const body=JSON.parse(Buffer.concat(chunks))
    requests.push({auth:req.headers.authorization,effort:body.reasoning?.effort})
    const item={id:'msg_one',type:'message',role:'assistant',status:'completed',content:[{type:'output_text',text:'ok',annotations:[]}]}
    res.writeHead(200,{'Content-Type':'text/event-stream'})
    const events=[
      {type:'response.created',response:{id:'response_one',status:'in_progress'}},
      {type:'response.output_item.added',output_index:0,item:{...item,status:'in_progress',content:[]}},
      {type:'response.output_item.done',output_index:0,item},
      {type:'response.completed',response:{id:'response_one',status:'completed',output:[item],usage:{input_tokens:2,output_tokens:1,total_tokens:3}}}
    ]
    for(const [sequence_number,e] of events.entries())res.write('data: '+JSON.stringify({...e,sequence_number})+'\n\n')
    res.end()
  })
  model.listen(0,'127.0.0.1')
  await once(model,'listening')
  t.after(()=>{model.closeAllConnections();model.close()})
  const session=await openSession({apiKey:'local-fixture',model:'gpt-5.4',binary:process.env.PRISM_CODEX_BIN,
    baseUrl:'http://127.0.0.1:'+model.address().port+'/gateway/v1/',reasoningEffort:'high',
    instructions:'Respond to test.',tools:[]})
  try{
    for(let n=0;n<2;n++)assert.equal((await session.turn({text:'test',signal:AbortSignal.timeout(15000)})).text,'ok')
    assert.deepEqual(requests,Array(2).fill({auth:'Bearer local-fixture',effort:'high'}))
  }finally{await session.close()}
})
