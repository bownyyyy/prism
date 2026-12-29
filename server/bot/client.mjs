import {secret as readSecret} from './secrets.mjs'
import {Readable} from 'node:stream'
import {createInterface} from 'node:readline'

export function runnerClient({url=process.env.PRISM_RUNNER_URL,secret=readSecret('PRISM_RUNNER_SECRET')}={}){
  const enabled=!!url&&secret?.length>=32
  function post(path,data,signal=AbortSignal.timeout(15000)){
    if(!enabled) throw new Error('未连接 Codex 执行器')
    return fetch(new URL(path,url),{method:'POST',redirect:'error',signal,
      headers:{Authorization:'Bearer '+secret,'Content-Type':'application/json'},body:JSON.stringify(data)})
  }
  async function turn({onTool,onDelta,signal,...payload}){
    const response=await post('/turn',payload,signal)
    if (response.status===409) {await response.body.cancel();return {missing:true}}
    if (!response.ok) {await response.body.cancel();throw new Error('执行器没有启动')}
    const lines=createInterface({input:Readable.fromWeb(response.body),crlfDelay:Infinity})
    let result
    for await (const line of lines) {
      const event=JSON.parse(line)
      if(event.type==='delta') onDelta(event.text)
      else if(event.type==='tool'){
        const value=await onTool(event)
        const ack=await post('/tool',{key:event.key,result:value},AbortSignal.any([signal,AbortSignal.timeout(15000)]))
        await ack.body.cancel()
        if (!ack.ok) throw new Error('工具结果未送达')
      }else if(event.type==='done') result=event.output
      else if(event.type==='error') throw new Error('Codex 回合中止')
    }
    if(!result) throw new Error('未收到最终结果')
    return result
  }
  async function send(path,data){
    const response=await post(path,data)
    await response.body.cancel()
    return response.ok
  }
  return {enabled,turn,health:()=>send('/health',{}),forget:sessionId=>send('/forget',{sessionId}),steer:(runId,text)=>send('/steer',{runId,text})}
}

