import {lexicalScan} from '../bot/recall.mjs'
import {allowed,reader} from './visibility.mjs'
import {references} from '../app/domain.js'
import {internal} from '../app/workspace.js'
import {signature,indexPieces,model,decoded,encoded,cosine,queryText} from './local-embedding.mjs'
import {setImmediate as yieldCpu} from 'node:timers/promises'

const kinds=new Set(['record','question','answer','experience','understanding','method','topic','direction',
  'stage','claim','wiki','memory','entry','artifact'])
const key=id=>'vector/'+id
const fields=o=>[o.data.text,o.data.title,o.data.exception,...Object.values(o.data.values??{})]
  .filter(x=>typeof x==='string'&&!x.startsWith('data:')).join('\n').replaceAll('\0',' ').toWellFormed()

// Never store a second copy of the source text. A document can be re-indexed
// under a new embedding format without changing its personal revision or cursor.
class VectorEntry{
  constructor(v,sig,parts,partial){
    this.v=v
    this.sig=sig
    this.parts=parts
    this.partial=partial
  }
  toJSON(){
    const {v,sig,parts,partial}=this
    return {model,v,sig,partial,parts:parts.map(({start,end,vector})=>({start,end,bytes:encoded(vector)}))}
  }
}
// Decode one database row at a time. Do not retain the base64 JSON until all
// current objects have loaded. This does not grant access or publish a vector.
export function loadVector(raw){
  if(!raw||raw.model!==model||typeof raw.sig!=='string'||raw.sig.length!==64)return
  try{
    if(!Array.isArray(raw.parts)||!raw.parts.length||raw.parts.length>32)return
    let previous=-1
    return new VectorEntry(raw.v,raw.sig,raw.parts.map(({start,end,bytes})=>{
      if(!Number.isSafeInteger(start)||!Number.isSafeInteger(end)||start<=previous||end<=start||end-start>460)throw Error()
      previous=start
      return {start,end,vector:decoded(bytes)}
    }),!!raw.partial)
  }catch{return}
}
function restore(raw,o){
  if(!raw||raw.v!==o.v)return
  const doc=raw instanceof VectorEntry?raw:loadVector(raw)
  if(!doc)return
  const text=fields(o)
  if(doc.sig!==signature(text)||doc.parts.some(p=>p.end>text.length))return
  return doc
}

// Only score the object set already filtered by the requesting principal.
// A refused pair never reaches this function during background exploration.
function score(doc,queries){
  let best=-Infinity,passage
  for(const part of doc.parts)for(const q of queries){
    const similarity=cosine(q,part.vector)
    if(similarity>best){best=similarity;passage=part}
  }
  return {similarity:best,start:passage.start,end:passage.end}
}
function nearest(index,queries,exploring=false){
  // Keep only the best 32 rows; global moments still cover every eligible
  // document, including weak matches and the opposite vector.
  const rows=[]
  const order=(a,b)=>b.similarity-a.similarity||a.obj.id.localeCompare(b.obj.id)
  let peak=0,second=0
  let sum=0,squares=0,n=0
  function add(obj){
    const doc=index.get(obj.id)
    if(!doc||doc.v!==obj.v)return
    const {similarity:best,start,end}=score(doc,queries)
    sum+=best
    squares+=best*best
    n++
    if(best>peak){second=peak;peak=best}else if(best>second)second=best
    if(best<=.27||rows.length===32&&best<rows[31].similarity)return
    const hit={obj,similarity:best,passage:{start,end}}
    if(rows.length===32&&order(rows[31],hit)<=0)return
    let at=rows.length
    while(at>0&&order(hit,rows[at-1])<0)at--
    rows.splice(at,0,hit)
    if(rows.length>32)rows.pop()
  }
  function finish(){
    if(!rows.length||peak<.33&&peak-second<.015)return []
    // With hundreds of notes even a question outside the library tends to
    // find a cluster of weak neighbours. Keep clear outliers, and narrow
    // the tail as the sample grows. Lexical hits are never suppressed here.
    const mean=sum/n,sd=Math.sqrt(Math.max(0,squares/n-mean*mean))
    // Document-to-document exploration has a different score distribution.
    // Its limited candidates are checked by reading both sources separately.
    if(!exploring&&n>=64&&peak<.40&&peak-second<.04)return []
    const deviations=Math.max(1.45,Math.min(2.5,Math.sqrt(Math.log(n))-.25))
    // A saved copy of the question itself must not push out older answers.
    const cutoff=n<12 ? Math.max(.36,Math.min(.48,peak-.10)) :
      exploring?Math.max(.29,Math.min(.48,mean+1.45*sd)):
      Math.max(.29,Math.min(.48,Math.max(peak-.15,Math.min(peak-.045,mean+deviations*sd))))
    return rows.filter(x=>x.similarity>=cutoff)
  }
  return {add,finish}
}
function match(index,queries,objects,exploring=false){
  if(!queries?.length)return []
  const scan=nearest(index,queries,exploring)
  for(const o of objects)scan.add(o)
  return scan.finish()
}

export function semanticIndex({tx,embed,queryMs=3500,retryMs=30000,paceMs=80}){
  const index=new Map(),pending=new Map(),recent=new Set()
  const users=new Map(),sources=new Map()
  let foregroundStreak=0,enabled=false,invalidation=0
  let timer,pumping,stopped=false,failures=0,sleepUntil=0,partial=0,ready=false
  let busy=false,activeRequest
  const priority=[]
  const cancel=new AbortController()
  // The isolated CPU service handles one request at a time. Interactive
  // requests go before the next background chunk. A UI timeout must not
  // disconnect a healthy sidecar in the middle of a computation.
  function pump(){
    if(busy||stopped||!priority.length)return
    const task=priority.shift()
    if(task.expired()){task.finish();pump();return}
    busy=true
    activeRequest=Promise.resolve().then(async()=>{
      // Authorization may have changed while waiting for the CPU. This
      // should not put the embedding service into failure backoff.
      let inputs
      try{inputs=await task.prepare()}catch{return}
      if(!inputs||task.expired()||stopped)return
      return embed(inputs,cancel.signal)
    }).then(value=>{
      if(value){failures=0;sleepUntil=0}
      task.finish(value)
    },()=>{
      failures++
      sleepUntil=Date.now()+Math.min(300000,retryMs*2**Math.min(4,failures-1))
      task.finish()
    }).finally(()=>{busy=false;pump()})
  }
  function schedule(prepare,interactive=false,signal){
    if(stopped||!embed||Date.now()<sleepUntil||priority.length>=12||signal?.aborted)return Promise.resolve()
    return new Promise(resolve=>{
      let done=false,timeout
      const finish=value=>{
        if(done)return
        done=true
        clearTimeout(timeout)
        signal?.removeEventListener('abort',abort)
        resolve(value)
      }
      const abort=()=>finish()
      const task={prepare,finish,expired:()=>done,interactive}
      if(interactive){
        timeout=setTimeout(abort,queryMs)
        signal?.addEventListener('abort',abort,{once:true})
        const i=priority.findIndex(r=>!r.interactive)
        priority.splice(i===-1?priority.length:i,0,task)
      }else priority.push(task)
      pump()
    })
  }
  function remove(id){
    if(index.get(id)?.partial)partial--
    if(index.delete(id))invalidation++
    pending.delete(id)
    recent.delete(id)
  }
  function publish(id,doc){
    if(index.get(id)?.partial)partial--
    if(doc.partial)partial++
    index.set(id,doc)
    pending.delete(id)
    recent.delete(id)
  }
  const eligible=(o,can)=>!!o&&kinds.has(o.type)&&!(o.type==='artifact'&&o.data.kind==='note_proposal')&&
    can(o)&&!!fields(o).trim()
  const permitted=t=>!!embed&&t.get('policy')?.data.background!==false&&
    !t.get('policy')?.data.disabledTools?.includes('search_memory')
  // Include inactive descendants and non-indexed intermediate objects.
  // Only IDs are retained. Both a revocation and a later grant must reach
  // all affected rows, including refs stored under an older dynamic schema.
  function dependencies(t,o){
    if(!o||o.deleted||internal(o))return []
    const ids=references(o,{includeMembers:o.type!=='collection'}).map(r=>r.id)
    if(o.type==='entry')for(const field of t.referenceFields(o)??[]){
      const value=o.data.values?.[field]
      if(Array.isArray(value))ids.push(...value)
      else if(value)ids.push(value)
    }
    return ids.filter(id=>typeof id==='string')
  }
  function replaceLinks(id,refs){
    for(const source of sources.get(id)??[]){
      const linked=users.get(source)
      if(linked){linked.delete(id);if(!linked.size)users.delete(source)}
    }
    if(!refs.length){sources.delete(id);return}
    sources.set(id,refs)
    for(const source of refs){
      if(!users.has(source))users.set(source,new Set())
      users.get(source).add(id)
    }
  }
  function allLinks(t){
    const list=[]
    for(const o of t.list()){
      const ids=dependencies(t,o)
      if(ids.length)list.push([o.id,ids])
    }
    return list
  }
  async function open(){
    await tx(t=>{
      enabled=permitted(t)
      const can=reader(t,'background'),restored=[],queued=[],linked=enabled?allLinks(t):[]
      for(const [k,raw] of t.entries('vector/')){
        const id=k.slice(7),o=t.get(id)
        const doc=enabled&&eligible(o,can)&&restore(raw,o)
        if(doc){
          restored.push([id,doc])
        }else t.drop(k)
      }
      if(enabled)for(const type of kinds)for(const o of t.list(type)){
        if(!eligible(o,can))continue
        queued.push(o)
      }
      // All historical permission checks completed. The loaded entries can
      // now be used for scoring without another copy or disk rewrite.
      for(const [id,doc] of restored)publish(id,doc)
      for(const [id,refs] of linked)replaceLinks(id,refs)
      for(const o of queued)if(!index.has(o.id))pending.set(o.id,o.v)
    })
    ready=true
    wake()
  }
  // Called inside the owner transaction. Revoked, stale and deleted vectors
  // disappear in the same commit as the source. Publish only after COMMIT.
  function prepare(t){
    if(!embed||!ready)return
    const roots=new Set()
    let historicalSchema=false
    for(const [key,value] of t.changed){
      if(key.startsWith('reject/'))for(const id of JSON.parse(key.slice(7)))roots.add(id)
      if(key.startsWith('rev/')&&value.v<t.base.heads.get(value.id)?.v&&!internal(value)){
        roots.add(value.id)
        if(value.type==='schema')historicalSchema=true
      }
    }
    for(const key of t.removed)if(key.startsWith('reject/'))for(const id of JSON.parse(key.slice(7)))roots.add(id)
    if(!t.heads.size&&!roots.size)return
    const permit=permitted(t)
    if(!permit&&!enabled)return
    let full=enabled!==permit||historicalSchema,relink=full
    for(const [id,o] of t.heads){
      if(internal(o))continue
      roots.add(id)
      if(['policy','collection','schema'].includes(o.type))full=true
      if(o.type==='schema')relink=true
    }
    if(!roots.size&&!full)return
    const ids=new Set()
    const linked=!permit?[]:relink?allLinks(t):Array.from(t.heads,([id,o])=>[id,dependencies(t,o)])
    if(full){
      if(permit)for(const type of kinds)for(const o of t.list(type))ids.add(o.id)
      for(const id of index.keys())ids.add(id)
      for(const id of pending.keys())ids.add(id)
    }else for(const id of roots){
      for(const other of users.get(id)??[])roots.add(other)
      if(kinds.has(t.get(id,true)?.type)||index.has(id)||pending.has(id))ids.add(id)
    }
    const changes=[],can=reader(t,'background')
    for(const id of ids){
      const o=t.get(id)
      const next=permit&&eligible(o,can)
      if(next&&!t.heads.has(id)&&(index.get(id)?.v===o.v||pending.get(id)===o.v))continue
      if(index.has(id))t.drop(key(id))
      changes.push({id,version:next?o.v:null,
        fresh:next&&t.heads.has(id)&&t.heads.size<=16})
    }
    return ()=>{
      enabled=permit
      if(relink){users.clear();sources.clear()}
      if(!enabled){failures=0;sleepUntil=0}
      for(const [id,refs] of linked)replaceLinks(id,refs)
      for(const {id,version,fresh} of changes){
        remove(id)
        if(version)pending.set(id,version)
        if(fresh)recent.add(id)
      }
      wake()
    }
  }
  async function build(){
    if(stopped||!pending.size||!embed)return false
    // Let a new note participate in today's exploration even during a long
    // backfill. Every fourth slot advances the oldest outstanding document.
    const front=recent.size&&foregroundStreak<3
    const id=(front?recent:pending).keys().next().value,v=pending.get(id)
    foregroundStreak=front?foregroundStreak+1:0
    const valid=t=>{
      const o=t.get(id)
      return o?.v===v&&pending.get(id)===v&&allowed(t,o,'background')&&o
    }
    const source=await tx(t=>{
      const o=valid(t)
      if(o)return fields(o)
    })
    if(!source){if(pending.get(id)===v)remove(id);return false}
    const sig=signature(source),{parts,partial}=await indexPieces(source,cancel.signal)
    const saved=[]
    for(const part of parts){
      if(stopped)return false
      const result=await schedule(()=>tx(t=>valid(t)&&[part.text]))
      if(!result?.[0]){
        // One bad input must not starve all newer documents.
        if(pending.get(id)===v){pending.delete(id);pending.set(id,v);recent.delete(id)}
        return false
      }
      saved.push({start:part.start,end:part.end,vector:result[0]})
    }
    if(!saved.length){remove(id);return false}
    return tx(t=>{
      const o=valid(t)
      if(!o||signature(fields(o))!==sig||stopped)return false
      const doc=new VectorEntry(v,sig,saved,partial)
      t.set(key(id),doc)
      t.onCommit(()=>publish(id,doc))
      return true
    })
  }
  function wake(){
    if(!ready||stopped||!embed||pumping||timer||!pending.size)return
    timer=setTimeout(()=>{
      timer=null
      pumping=build().catch(()=>{sleepUntil=Date.now()+retryMs;failures++})
        .finally(()=>{pumping=null;wake()})
    },Math.max(paceMs,sleepUntil-Date.now()))
    timer.unref()
  }
  function status(){
    const total=index.size+pending.size
    return {state:!enabled?'disabled':failures?'unavailable':pending.size?'indexing':partial?'partial':'ready',
      ready:index.size,total,partial}
  }
  async function query(text,authorize,signal,select){
    if(!embed||!index.size||typeof text!=='string'||!text.trim())return
    const input=queryText(text.trim().replaceAll('\0',' ').toWellFormed())
    const vectors=await schedule(async()=>{
      if(!await authorize())return
      return [input]
    },true,signal)
    if(!vectors?.[0])return
    if(!select||index.size<512)return objects=>match(index,vectors,objects)
    // Both text features and dot products run outside the serial writer.
    // Reuse a prepared result only when the final authorization pass sees
    // exactly the same immutable revisions. Includes same-v redactions.
    const scope=await tx(select),scan=nearest(index,vectors),lexical=lexicalScan(text)
    const generation=invalidation
    let yieldAt=performance.now()+5
    for(let i=0;i<scope.length;i++){
      const o=scope[i]
      scan.add(o)
      lexical.add(o)
      if((i&255)===255&&performance.now()>=yieldAt){
        await yieldCpu()
        if(stopped||signal?.aborted)return
        yieldAt=performance.now()+5
      }
    }
    const hits=scan.finish(),words=lexical.finish()
    const same=objects=>!stopped&&scope.length===objects.length&&scope.every((o,i)=>o===objects[i])
    const result=objects=>generation===invalidation&&same(objects)?hits:match(index,vectors,objects)
    result.lexical=(objects,q)=>q===text&&same(objects)?words:null
    return result
  }
  function similar(source,records){
    const doc=index.get(source.id)
    if(!doc||doc.v!==source.v)return []
    return match(index,doc.parts.slice(0,3).map(p=>p.vector),records,true)
  }
  async function settle(ms=120000){
    const until=Date.now()+ms
    while(pending.size&&!failures&&!stopped&&Date.now()<until)
      await new Promise(resolve=>setTimeout(resolve,20))
    return status()
  }
  async function close(){
    stopped=true
    clearTimeout(timer)
    for(const item of priority.splice(0))item.finish()
    // E1 terminates its process on a broken pipe. Gracefully drain the
    // in-flight segment during normal restarts instead of killing the sidecar.
    const timeout=setTimeout(()=>cancel.abort(),8000)
    try{await activeRequest;await pumping}finally{clearTimeout(timeout)}
    pending.clear();recent.clear();index.clear();users.clear();sources.clear()
  }
  return {open,prepare,query,similar,status,settle,close}
}
