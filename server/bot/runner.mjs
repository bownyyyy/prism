import {secret} from './secrets.mjs'
import {createServer} from 'node:http'
import {randomUUID,timingSafeEqual,createHash} from 'node:crypto'
import {pathToFileURL} from 'node:url'
import {openSession,providerOptions} from './codex.mjs'
import {runKeyedSerializedOperation} from './orca.mjs'

const hash=s=>createHash('sha256').update(s).digest()
const secure=(a,b)=>timingSafeEqual(hash(a),hash(b))
async function read(req){
  let size=0
  const chunks=[]
  for await (const c of req) {
    if ((size+=c.length)>32*1024*1024) throw new Error('too_large')
    chunks.push(c)
  }
  return JSON.parse(Buffer.concat(chunks).toString('utf8'))
}

// The model process has no core credentials. The runner never opens a connection to core.
export function createRunner({secret,apiKey,model,binary,open=openSession,max=4,idleMs=600000,baseUrl,reasoningEffort}){
  const provider=providerOptions({baseUrl,reasoningEffort})
  if (!secret||secret.length<32) throw new Error('PRISM_RUNNER_SECRET 至少需要 32 字符')
  const live=new Map(), queues=new Map(), callbacks=new Map(), active=new Map()
  async function drop(key){
    const entry=live.get(key)
    if(entry){live.delete(key);entry.abort?.abort();await entry.session.close()}
  }
  const sweep=setInterval(()=>{
    for (const [key,e] of live) if(!e.abort&&Date.now()-e.used>idleMs) drop(key).catch(()=>{})
  },Math.min(30000,idleMs))
  sweep.unref()
  const server=createServer(async(req,res)=>{
    const end=(code,data={})=>{res.writeHead(code,{'Content-Type':'application/json'});res.end(JSON.stringify(data))}
    try{
      if(req.method!=='POST'||!secure(req.headers.authorization??'','Bearer '+secret)) return end(403)
      const body=await read(req)
      if(req.url==='/health') return end(apiKey?200:503,{configured:!!apiKey})
      if(req.url==='/tool'){
        const cb=callbacks.get(body.key)
        if(!cb) return end(410)
        cb(body.result)
        return end(200)
      }
      if(req.url==='/forget'){
        await drop(body.sessionId)
        return end(200)
      }
      if(req.url==='/steer'){
        const turn=active.get(body.runId)
        if(!turn||typeof body.text!=='string') return end(409)
        await turn.steer(body.text)
        return end(200)
      }
      if(req.url!=='/turn') return end(404)
      if(!apiKey) return end(503)
      const {sessionId,runId,instructions,tools,text,images,reuse}=body
      if(typeof sessionId!=='string'||typeof runId!=='string'||typeof instructions!=='string'||!Array.isArray(tools)||typeof text!=='string') return end(400)
      const abort=new AbortController()
      res.once('close',()=>{if(!res.writableEnded) abort.abort()})
      const signature=hash(JSON.stringify([instructions,tools,model]))
      const entry=await runKeyedSerializedOperation(queues,'open',async()=>{
        let e=live.get(sessionId)
        if(e?.abort) throw new Error('busy')
        if(e&&(!e.session.alive||!reuse||!timingSafeEqual(e.signature,signature))){
          await drop(sessionId)
          e=null
        }
        if(!e&&reuse) return null
        if(!e){
          if(live.size>=max){
            const idle=[...live.entries()].filter(([,item])=>!item.abort).sort((a,b)=>a[1].used-b[1].used)
            if(!idle.length) throw new Error('busy')
            await drop(idle[0][0])
          }
          const debug=(stage,category,exit)=>{
            const safe=/^[a-zA-Z_]{1,40}$/.test(category)?category:'unknown'
            console.warn('[prism runner]',stage,safe,...(exit?[exit.code,exit.sig]:[]))
          }
          const session=await open({instructions,tools,model,binary,apiKey,debug,...provider})
          e={session,signature}
          live.set(sessionId,e)
        }
        e.abort=abort
        return e
      })
      if(!entry) return end(409,{error:'session_missing'})
      active.set(runId,entry.session)
      const send=msg=>{if(!res.destroyed)res.write(JSON.stringify(msg)+'\n')}
      const heartbeat=setInterval(()=>send({type:'heartbeat'}),10000)
      const onTool=async call=>{
        const key=randomUUID()
        const done=Promise.withResolvers()
        callbacks.set(key,done.resolve)
        const cancel=()=>done.reject(new Error('cancelled'))
        const timeout=setTimeout(cancel,60000)
        abort.signal.addEventListener('abort',cancel,{once:true})
        try{
          send({type:'tool',key,...call})
          return await done.promise
        }finally{
          clearTimeout(timeout)
          callbacks.delete(key)
          abort.signal.removeEventListener('abort',cancel)
        }
      }
      try{
        res.writeHead(200,{'Content-Type':'application/x-ndjson','Cache-Control':'no-store'})
        send({type:'start'})
        const output=await entry.session.turn({text,images,onDelta:text=>send({type:'delta',text}),onTool,signal:abort.signal})
        if(abort.signal.aborted) throw new Error('interrupted')
        entry.abort=null
        entry.used=Date.now()
        send({type:'done',output})
      }catch(err){
        send({type:'error',error:err.code==='interrupted'?'interrupted':'model_failed'})
        await drop(sessionId)
      }finally{
        clearInterval(heartbeat)
        active.delete(runId)
        res.end()
      }
    }catch{
      if(!res.headersSent)end(500,{error:'runner_failed'})
      else res.end()
    }
  })
  server.dispose=async()=>{
    clearInterval(sweep)
    server.close()
    await Promise.all([...live.keys()].map(drop))
    server.closeAllConnections()
  }
  return server
}

export function runnerOptions(env){
  const host=env.PRISM_RUNNER_BIND??'0.0.0.0',port=env.PRISM_RUNNER_PORT??'8321'
  if(!['127.0.0.1','::1','0.0.0.0'].includes(host))throw new Error('invalid_PRISM_RUNNER_BIND')
  if(!/^[1-9][0-9]{0,4}$/.test(port)||Number(port)>65535)throw new Error('invalid_PRISM_RUNNER_PORT')
  const provider=providerOptions({baseUrl:env.PRISM_CODEX_BASE_URL,reasoningEffort:env.PRISM_CODEX_REASONING_EFFORT})
  return {host,port:Number(port),provider}
}

if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
  const env=process.env,{host,port,provider}=runnerOptions(env)
  const server=createRunner({secret:secret('PRISM_RUNNER_SECRET'),apiKey:secret('OPENAI_API_KEY'),model:env.PRISM_CODEX_MODEL||undefined,binary:env.PRISM_CODEX_BIN,...provider})
  server.listen(port,host)
  process.on('SIGTERM',()=>server.dispose())
}

