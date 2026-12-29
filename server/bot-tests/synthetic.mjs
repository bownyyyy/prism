// Opt-in full loop on random localhost ports, memory-only database and generated fixtures.
import {randomUUID} from 'node:crypto'
import {once} from 'node:events'
import assert from 'node:assert/strict'
import {start} from '../core/service.mjs'
import {openSession} from '../bot/codex.mjs'
import {createRunner} from '../bot/runner.mjs'
import {runnerClient} from '../bot/client.mjs'

export async function withSyntheticCore(scenario,{delay=3600000}={}){
  if(process.env.PRISM_SYNTHETIC_MODEL_TEST!=='1'||!process.env.PRISM_TEST_CLI_PROVIDER) throw Error('Select one approved CLI provider for synthetic fixtures')
  const apiSecret=randomUUID()
  const server=createRunner({secret:apiSecret,apiKey:'synthetic-test',open:options=>openSession({
    ...options,apiKey:undefined,binary:process.env.PRISM_CODEX_BIN,syntheticLogin:process.env.PRISM_TEST_CLI_PROVIDER
  })})
  server.listen(0,'127.0.0.1')
  await once(server,'listening')
  const runner=runnerClient({url:'http://127.0.0.1:'+server.address().port,secret:apiSecret})
  const core=await start({sqlite:':memory:',runner,runtimeOptions:{intervalMs:500,lookDelay:delay,search:undefined}})
  const timeout=setTimeout(()=>core.runtime.stop(),240000)
  let token
  async function post(path,data){
    const response=await fetch(core.origin+'/api/'+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+(token||'')},body:JSON.stringify(data)})
    assert.equal(response.status,200)
    return response.json()
  }
  const change=(type,data)=>({id:randomUUID(),type,data,operationId:randomUUID(),expected:0,at:new Date().toISOString()})
  try{
    token=(await post('pair',{code:(await core.invite()).code,name:'test'})).token
    await scenario({core,post,change})
  }finally{
    clearTimeout(timeout)
    await core.close()
    await server.dispose()
  }
}
