import {Worker} from 'node:worker_threads'
import {check} from '../app/extensions.js'
import {createHash} from 'node:crypto'

class Pending extends Error {
  constructor(key,code,input){super('pending');Object.assign(this,{key,code,input})}
}
const unavailable=()=>Object.assign(Error('计算服务暂时不可用'),{code:'unavailable'})

// Only the pure gateway/command transactions opt into this mechanism.
// A missing computation unwinds the transaction before any COMMIT. After
// the worker returns, replay all identity, version, policy and lease checks.
// The cache is local to that one command and keyed by exact code and input.
export function calculations(tx,{timeout=15000}={}){
  let worker,closed=false,tail=Promise.resolve(),count=0
  function execute(job){
    if(closed)throw unavailable()
    worker??=new Worker(new URL('./calculation-worker.mjs',import.meta.url),{
      env:{},execArgv:[],resourceLimits:{maxOldGenerationSizeMb:96,stackSizeMb:4}
    })
    const current=worker
    return new Promise((resolve,reject)=>{
      const timer=setTimeout(fail,timeout)
      function release(){
        clearTimeout(timer)
        current.off('message',done)
        current.off('error',fail)
        current.off('exit',fail)
      }
      function done(result){release();resolve(result)}
      function fail(){
        release()
        if(worker===current)worker=undefined
        void current.terminate()
        reject(unavailable())
      }
      current.once('message',done)
      current.once('error',fail)
      current.once('exit',fail)
      current.postMessage({code:job.code,input:job.input})
    })
  }
  async function transaction(fn){
    const cache=new Map()
    function calculate({code},input){
      const json=JSON.stringify(input)
      check(typeof code==='string'&&code.length<=32768&&json&&Buffer.byteLength(json)<=65536,'请分段计算')
      const key=createHash('sha256').update(JSON.stringify([code,json])).digest('hex')
      const result=cache.get(key)
      if(!result)throw new Pending(key,code,input)
      check(!result.error,'扩展没有通过隔离计算',result.error)
      return result.value
    }
    for(;;){
      if(closed)throw unavailable()
      try{
        return await tx(t=>{t.compute=calculate;return fn(t)})
      }catch(job){
        if(!(job instanceof Pending))throw job
        if(count>=32||cache.size>=128)throw unavailable()
        count++
        const next=tail.then(()=>execute(job))
        tail=next.catch(()=>{}).finally(()=>count--)
        cache.set(job.key,await next)
      }
    }
  }
  async function close(){
    closed=true
    await worker?.terminate()
    await tail
  }
  return {transaction,close}
}
