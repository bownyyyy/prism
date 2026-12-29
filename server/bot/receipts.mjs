import {ref} from '../app/domain.js'
import {revKey} from '../app/workspace.js'

export function state(t,key){
  if(t.botState)return t.botState(key)
  return t.list('botstate').find(o=>o.data.key===key)
}
export function setState(t,key,data){
  const previous=state(t,key)
  const o=t.put('botstate',{...data,key},previous?.id,{author:'system',expected:previous?.v??0})
  // Heartbeats and model-cache pointers are replaceable private projections.
  // Keep the current version number, domain history and effect ledger intact.
  if(previous&&(key.startsWith('run/')||key.startsWith('thread/')||key==='tidy/reflection_cursor'))t.drop(revKey(previous))
  return o
}
export const union=(...groups)=>[...new Set(groups.flatMap(items=>items??[]))]

// An operation is a fact about a particular revision. A later user edit does
// not erase the receipt, and the old revision cannot satisfy a new delivery.
export function committed(t,workId,operationId,runId){
  const event=t.read('log/'+operationId)
  if(event?.result!=='committed'||event.operationId!==operationId||event.workId!==workId||
    runId&&event.runId!==runId||!['bot','system'].includes(event.author)||!Number.isInteger(event.after))return
  const target=t.read('rev/'+event.targetId+'/'+event.after)
  if(!target||target.deleted||target.author!==event.author||target.type!==event.type||
    target.data.workId&&target.data.workId!==workId&&target.data.status!=='adopted')return
  const entry=state(t,'effect/'+operationId)?.data
  if(entry&&(entry.workId&&entry.workId!==workId||entry.runId&&entry.runId!==event.runId||
    entry.targetId!==target.id||entry.version!==target.v||entry.status&&entry.status!=='committed'))return
  return {event,target,entry}
}

export function results(t,w,ids,can){
  const list=[]
  t.preload?.((ids??[]).map(id=>'log/'+id))
  if(t.preload)t.preload((ids??[]).map(id=>t.read('log/'+id)).filter(e=>e?.targetId&&e.after).map(e=>'rev/'+e.targetId+'/'+e.after))
  for(const operationId of ids??[]){
    const item=committed(t,w.id,operationId)
    if(!item)continue
    const {target,entry}=item,current=t.get(target.id)
    if(!can(current))continue
    const active=current.v===target.v
    list.push({operationId,...ref(target),type:target.type,current:active,
      kind:active?target.data.kind:undefined,outcome:entry?.outcome??'committed'})
  }
  return list
}

// One transaction retires the old execution and projects its confirmed
// effects onto the durable work. Unknown effects are never retried on resume.
export function retire(t,w,data){
  const d=w.data
  const lease=d.runId&&state(t,'run/'+d.runId)?.data
  const owned=lease&&(!lease.workId||lease.workId===w.id)?lease:undefined
  const receipts=union(d.receipts,owned?.receipts,data.receipts)
  const pending=union(d.pending,owned?.pending,data.pending)
  const missingId=!!(d.unidentified||owned?.effects&&!owned.receipts?.length&&!pending.length)
  const refs=owned?.pins??d.pins
  const pinRefs=owned?.refs?.filter(r=>refs?.includes(r.id))??d.pinRefs
  const patch={receipts,pins:refs,pinRefs,untrusted:!!(d.untrusted||owned?.untrusted)}
  if(data.status==='paused'&&owned?.wait)Object.assign(patch,owned.wait,{refs:owned.refs??d.refs})
  if(!pending.length&&!missingId)return {...data,...patch}
  return {...data,...patch,status:'reconciling',pending,unidentified:missingId,
    pendingRun:d.pendingRun??d.runId,stopRequested:!!(d.stopRequested||data.status==='cancelled'),
    reason:'正在核对先前的操作，暂不重复执行'}
}

export function reconcile(t,w){
  const d=w.data,receipts=union(d.receipts),pending=[]
  for(const id of d.pending??[]){
    const item=committed(t,w.id,id,d.pendingRun)
    if(item){
      if(!receipts.includes(id))receipts.push(id)
    }else{
      const entry=state(t,'effect/'+id)?.data
      if(!(entry?.status==='not_executed'&&entry.workId===w.id&&entry.runId===d.pendingRun))pending.push(id)
    }
  }
  if(pending.length||d.unidentified){
    if(pending.length===d.pending?.length)return
    return {pending,receipts}
  }
  return {status:d.stopRequested?'cancelled':'paused',pending:[],receipts,runId:null,
    reason:d.stopRequested?'已停止，先前的操作已核对':'先前的操作已核对，请确认是否继续'}
}
