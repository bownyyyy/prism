import {Workspace,internal,revKey} from '../app/workspace.js'
import {randomUUID} from 'node:crypto'
import {EventEmitter} from 'node:events'
import {check} from '../app/extensions.js'
import {projections} from './projections.mjs'
import {semanticIndex,loadVector} from './semantic.mjs'
import {openStorage,describe,cold} from './storage.mjs'
import {readPlan,historyFacts} from './cold.mjs'
import {purgeFeed} from './purge-feed.mjs'
import {mediaIds,materialize,unpack,compactMedia} from './media.mjs'

const deliver=(key,value)=>key.startsWith('log/')||key.startsWith('rev/')&&!internal(value)
export async function database({sqlite,url,embedding,beforeIndex}={}) {
  const driver=await openStorage({sqlite,url})
  const loaded=new Map(),events=new EventEmitter()
  const states=new Map()
  try{
    await driver.load(({key,value})=>{
      if(key.startsWith('vector/')){
        // Retain the key even for a corrupt or disabled index. The opening
        // transaction must remove stale entries from SQL before serving.
        loaded.set(key,embedding?.embed?loadVector(value):null)
      }else loaded.set(key,key.startsWith('rev/')?unpack(value):value)
    })
  }catch(e){await driver.close();throw e}
  const db=new Workspace(loaded)
  let purges
  const heads=projections(db)
  let facts=historyFacts(driver)
  const visibleRecords=new Map()
  for(const o of db.heads.values())if(o.type==='botstate'&&!o.deleted)states.set(o.data.key,o.id)
  let tail=Promise.resolve(),cursor=db.rows.get('cursor')??0
  const semantic=semanticIndex({...embedding,tx})
  async function attempt(fn,plan){
    const t=db.begin(),before=[],published=[]
    heads.attach(t)
    plan.attach(t)
    t.similar=semantic.similar
    t.indexStatus=semantic.status
    // This cache belongs to one personal database and one committed view.
    // Never consult it after mutating an overlay, or retain across edits.
    t.recordSnapshot=(purpose,compute)=>{
      if(t.heads.size||t.changed.size||t.removed.size)return compute()
      if(!visibleRecords.has(purpose))visibleRecords.set(purpose,compute())
      return visibleRecords.get(purpose).slice()
    }
    t.onCommit=fn=>published.push(fn)
    t.beforeCommit=fn=>before.push(fn)
    t.botState=key=>{
      for(const o of t.heads.values())if(o.type==='botstate'&&!o.deleted&&o.data.key===key)return o
      const id=states.get(key)
      if(id&&!t.heads.has(id))return t.get(id)
    }
    const result=fn(t)
    check(!result?.then,'请在事务之外等待响应')
    const project=semantic.prepare(t)
    plan.verify()
    if(!t.changed.size&&!t.removed.size)return result
    for(const action of before)action()
    let seq=cursor
    const binaries=new Map(),rows=[]
    for(const [key,value] of t.changed){
      const row=describe(key,value,deliver(key,value)?++seq:null,binaries)
      rows.push(row)
      if(row.head&&t.heads.get(value.id)===value)t.heads.set(value.id,row.head)
    }
    if(seq>cursor){
      t.set('cursor',seq)
      rows.push({key:'cursor',json:String(seq),at:null})
    }
    await driver.commit(rows,[...t.removed],binaries)
    const scopeChanged=k=>k==='generation'||k.startsWith('reject/')||k.startsWith('rev/')
    if(t.heads.size||[...t.removed].some(scopeChanged)||rows.some(r=>scopeChanged(r.key)))visibleRecords.clear()
    if(rows.some(r=>r.head&&!internal(r.head)&&(r.head.purged||r.head.redacted||
        r.head.v<=db.heads.get(r.head.id)?.v)))facts=historyFacts(driver)
    for(const k of t.removed)db.rows.delete(k)
    for(const [k,v] of t.changed)if(!k.startsWith('rev/')&&!cold(k))db.rows.set(k,v)
    for(const [id,o] of t.heads){
      const previous=db.heads.get(id)
      if(previous)db.rows.delete(revKey(previous))
      heads.publish(o,previous)
      db.heads.set(id,o)
      db.rows.set(revKey(o),o)
      if(o.type!=='botstate')continue
      const key=previous?.data.key
      if(states.get(key)===id)states.delete(key)
      if(!o.deleted)states.set(o.data.key,id)
    }
    purges?.publish(t)
    project?.()
    for(const publish of published)publish()
    if(seq>cursor){cursor=seq;events.emit('event',{type:'changed'})}
    return result
  }
  function enqueue(action){
    const op=tail.then(action)
    tail=op.catch(()=>{})
    return op
  }
  function tx(fn){
    return enqueue(async()=>{
      const plan=readPlan(driver,facts)
      for(let i=0;i<1024;i++){
        try{return await attempt(fn,plan)}
        catch(e){await plan.retry(e)}
      }
      throw Error('请分批读取资料')
    })
  }
  if(!db.rows.has('vault'))await tx(t=>t.set('vault',randomUUID()))
  try{
    if(beforeIndex)await tx(beforeIndex)
    purges=purgeFeed(db)
    await semantic.open()
  }catch(e){await driver.close();throw e}
  function checkCursor(after){
    check(Number.isSafeInteger(after)&&after>=0&&after<=cursor,'服务器已恢复，请重新连接资料库','conflict')
  }
  // Authenticate inside the same serial section as the read. A purge between
  // a command and its page can only remove content from the response.
  function page(after,auth,compact=false,recent=false,purgeAfter){
    return enqueue(async()=>{
      if(auth)auth(db.begin())
      checkCursor(after)
      const fences=purges.page(purgeAfter)
      if(fences.morePurges)return {cursor:after,more:true,rows:[],...fences}
      const raw=after<cursor?await driver.page(after,compact,recent):[]
      const rows=raw.map(r=>{
        if(!r.key.startsWith('rev/'))return [r.key,r.value]
        const o=unpack(r.value)
        return [r.key,compact?compactMedia(o):o]
      })
      const ids=new Set()
      for(const [k,o] of rows)if(k.startsWith('rev/'))for(const id of mediaIds(o))ids.add(id)
      if(ids.size){
        const blobs=await driver.blobs([...ids])
        for(const row of rows)if(row[0].startsWith('rev/'))row[1]=materialize(row[1],blobs)
      }
      const at=raw.length?Number(raw.at(-1).cursor):cursor
      return {cursor:at,more:at<cursor,rows,...fences}
    })
  }
  let checking
  function probe(){
    if(!checking)checking=enqueue(()=>driver.probe()).then(()=>true,()=>false).finally(()=>{checking=null})
    return checking
  }
  const residency=()=>({heads:db.heads.size,rows:db.rows.size,
    revisions:[...db.rows.keys()].filter(k=>k.startsWith('rev/')).length,
    logs:[...db.rows.keys()].filter(k=>k.startsWith('log/')).length})
  return {tx,page,checkCursor,probe,events,semantic,residency,
    close:async()=>{await semantic.close();await tail;await driver.close()}}
}
