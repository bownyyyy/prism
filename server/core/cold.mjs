// Transaction-local reads. Only the locked SQL driver is awaited, never a
// model or another service. No interleaving writer can change this snapshot.
// A request for a missing page abandons the unpublished overlay and runs
// the synchronous domain callback again. External effects belong in the
// beforeCommit or onCommit hooks, never in a replayable callback.
import {check} from '../app/extensions.js'
import {references} from '../app/domain.js'
import {cold} from './storage.mjs'
import {unpack,mediaIds,materialize} from './media.mjs'
const dormant=k=>k.startsWith('rev/')||cold(k)
const decode=r=>r.key.startsWith('rev/')?unpack(r.value):r.value

// Only keep the two facts needed by authorization. Use the immutable current
// object as the cache key so an edit or a redaction cannot reuse old facts.
// The first miss batches other live references before replaying the read.
export function historyFacts(driver){
  const inherited=new WeakMap(),fields=new WeakMap()
  const prior=o=>'rev/'+o.id+'/'+(o.v-1)
  const schema=o=>'rev/'+o.data.schemaId+'/'+o.data.schemaVersion
  const same=(o,old)=>old?.author==='bot'&&old.data.text===o.data.text
  const referencesOf=s=>s?.type==='schema'&&!s.deleted&&Array.isArray(s.data.fields)?
    s.data.fields.filter(f=>f.type==='ref').map(f=>f.id):null
  async function fill(objects,cache,project){
    // Discard JSON immediately after projection, including old document bodies.
    const ids=[...objects.keys()]
    for(let i=0;i<ids.length;i+=64){
      const part=ids.slice(i,i+64)
      const found=new Map((await driver.get(part)).map(row=>[row.key,decode(row)]))
      for(const k of part)for(const o of objects.get(k))cache.set(o,project(o,found.get(k)))
    }
  }
  return (t,requestRows)=>{
    const stable=(o,k)=>!t.heads.has(o.id)&&o===t.base.heads.get(o.id)&&
      !t.changed.has(k)&&!t.removed.has(k)&&!t.base.rows.has(k)
    t.inheritsBotText=o=>{
      const k=prior(o)
      if(!stable(o,k))return same(o,t.read(k))
      if(!inherited.has(o))requestRows(async()=>{
        const todo=new Map([[k,[o]]])
        for(const kind of ['claim','wiki','memory'])for(const item of t.list(kind)){
          if(item.author!=='bot')continue
          for(const r of item.data.refs??item.refs??[]){
            const source=t.get(r.id)
            if(source?.v>1&&source.v===r.v&&source.author==='user'&&!inherited.has(source)&&stable(source,prior(source)))
              todo.set(prior(source),[source])
          }
        }
        await fill(todo,inherited,same)
      })
      return inherited.get(o)
    }
    t.referenceFields=o=>{
      const k=schema(o)
      if(!stable(o,k))return referencesOf(t.read(k))
      if(!fields.has(o))requestRows(async()=>{
        const todo=new Map()
        for(const entry of t.list('entry')){
          const key=schema(entry)
          if(fields.has(entry)||!stable(entry,key))continue
          if(!todo.has(key))todo.set(key,[])
          todo.get(key).push(entry)
        }
        await fill(todo,fields,(_,s)=>referencesOf(s))
      })
      return fields.get(o)
    }
  }
}

export function readPlan(driver,attachFacts){
  const keys=new Map(),groups=new Map(),blobs=new Map()
  let request
  function requestRows(load){
    request??=load
    throw request
  }
  function group(name,load){
    if(!groups.has(name))requestRows(async()=>{
      const rows=await load(),entries=new Map()
      for(const r of rows){
        const o=decode(r)
        keys.set(r.key,o)
        entries.set(r.key,o)
      }
      groups.set(name,entries)
    })
    return groups.get(name)
  }
  function attach(t){
    const read=t.read.bind(t),entries=t.entries.bind(t)
    attachFacts?.(t,requestRows)
    t.preload=ids=>{
      const missing=[...new Set(ids.filter(k=>dormant(k)&&!t.base.rows.has(k)&&!t.changed.has(k)&&!t.removed.has(k)&&!keys.has(k)))]
      if(missing.length)requestRows(async()=>{
        for(const id of missing)keys.set(id,undefined)
        for(const row of await driver.get(missing))keys.set(row.key,decode(row))
      })
    }
    t.read=k=>{
      if(!dormant(k)||t.changed.has(k)||t.removed.has(k)||t.base.rows.has(k))return read(k)
      t.preload([k])
      return keys.get(k)
    }
    t.original=o=>{
      const missing=mediaIds(o).filter(id=>!blobs.has(id))
      if(missing.length)requestRows(async()=>{
        const fetched=await driver.blobs([...new Set(missing)])
        for(const id of missing){
          check(fetched.get(id),'附件找不到了','storage')
          blobs.set(id,fetched.get(id))
        }
      })
      return materialize(o,blobs)
    }
    let graph
    let preloaded
    t.primeErasures=ids=>{
      if(ids.length)preloaded=group('erasure-set',()=>driver.graph(ids))
    }
    t.purgePrivate=()=>{
      const active=t.list('botstate')
      if(!active.length)return
      // Recovery only. Query keys once, without loading the bodies of
      // thousands of historical leases or scanning all events per lease.
      const removed=group('private',()=>driver.internalKeys(active.map(o=>o.id)))
      for(const k of removed.keys())t.drop(k)
      for(const o of active){
        const stamp=new Date().toISOString()
        const tomb={id:o.id,type:'botstate',v:o.v+1,deleted:true,purged:true,data:{},updated:stamp,created:stamp,author:'user'}
        t.ingest(tomb)
        t.set('purge/'+o.id,tomb)
      }
    }
    function* overlay(prefix,stored){
      for(const [k,v] of stored)if(k.startsWith(prefix)&&!t.removed.has(k)&&!t.changed.has(k))yield [k,v]
      for(const [k,v] of t.changed)if(k.startsWith(prefix))yield [k,v]
    }
    t.entries=function*(prefix){
      if(!dormant(prefix))return yield* entries(prefix)
      const stored=graph??group('prefix:'+prefix,()=>driver.prefix(prefix))
      yield* overlay(prefix,stored)
    }
    t.workLog=id=>{
      const stored=group('logs:'+id,()=>driver.logs(id))
      return Array.from(overlay('log/',stored),([,e])=>e).filter(e=>e.workId===id)
    }
    // Erasure visits the connected dependency component, including all
    // revisions of its members. A shared attachment may also be referenced
    // from a second conversation: include its other owners in the decision.
    function scope(id,fn){
      if(graph)return fn()
      graph=preloaded??group('graph:'+id,()=>driver.graph([id]))
      try{
        const root=t.get(id,true)
        if(root?.type==='message'||root?.type==='conversation'){
          const linked=new Set()
          for(const [k,o] of graph)if(k.startsWith('rev/')&&o.type==='message'&&!o.deleted&&
             (o.id===id||o.data.conversationId===id))
            for(const r of references(o))if(t.get(r.id)?.type==='attachment')linked.add(r.id)
          if(linked.size){
            graph=new Map(graph)
            for(const [k,o] of group('attachment:'+id,()=>driver.graph([...linked])))graph.set(k,o)
          }
        }
        return fn()
      }finally{graph=null}
    }
    const cascade=t.cascade.bind(t),purge=t.purge.bind(t)
    t.cascade=id=>scope(id,()=>cascade(id))
    t.purge=(id,...rest)=>scope(id,()=>purge(id,...rest))
  }
  return {attach,async retry(error){
    if(!request||error!==request)throw error
    const load=request
    request=null
    await load()
  },verify(){if(request)throw request}}
}
