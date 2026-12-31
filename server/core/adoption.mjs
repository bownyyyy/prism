import {check} from '../app/extensions.js'

// Build undo targets from committed action heads in batch order. Never
// copy unrelated action data or use plan slot titles to infer identity.
export function adoptionReceipt(actions,movedActions){
  return {actions:actions.map(({id,v})=>{
    const prev=movedActions.get(id)?.previous
    if(!prev)return {id,v}
    const previous={v:prev.v}
    for(const key of ['title','start','end','fixed','zone','sourceId','sourceClause']){
      if(Object.hasOwn(prev.data,key)&&prev.data[key]!==undefined)previous[key]=prev.data[key]
    }
    return {id,v,previous}
  })}
}

// Reconcile only the exact pre-image written by this adoption. An older
// citation must stay stale, and an unversioned edge stays unversioned.
export function reconcileRefs(list,advanced){
  if(!list)return list
  let next
  for(const [i,r] of list.entries()){
    const step=advanced.get(r.id)
    if(!step||r.v!==step.from)continue
    next??=list.slice()
    next[i]={...r,v:step.to}
  }
  return next??list
}

export function checkPlanRefs(t,plan,change,movedActions){
  function validate(list,incoming){
    if(list==null)return
    check(Array.isArray(list),'请核对草案出处')
    for(const r of list){
      const head=t.get(r?.id)
      const move=movedActions.get(r?.id)
      check(head&&(r.v==null||r.v===head.v||incoming&&move&&move.from===head.v&&move.to===r.v),
        '草案引用的资料已经变化，请重新试排','conflict',
        {reason:'stale_draft_refs',field:'refs',hint:'请先核对最新资料再更新草案',retryable:false})
    }
  }
  // A client may send post-move refs. Its patch cannot erase an earlier
  // conflict in the stored draft, even when it replaces both evidence lists.
  validate(plan.refs,false)
  validate(plan.data.refs,false)
  validate(change.refs,true)
  validate(change.data.refs,true)
}

export function reconcilePlan(plan,change,movedActions){
  const refs=reconcileRefs(change.refs??plan.refs,movedActions)
  const sources=reconcileRefs(change.data.refs??plan.data.refs,movedActions)
  return {...change,refs,data:sources?{...change.data,refs:sources}:change.data}
}

// Work IDs survive follow-up turns. Only a question bound to the adopted
// revision is settled. Historical artifact receipts are never rewritten.
// Running works keep their revision stable while streaming so live clients
// do not discard in-flight deltas; runtime.reconcileLive advances their guard.
export function reconcileWorks(t,plans,advanced,{skipRunning=false}={}){
  if(!plans.length)return
  const adopted=new Set(plans.map(o=>o.id))
  const owners=new Set(plans.map(o=>o.data.workId))
  const matches=r=>adopted.has(r.id)&&advanced.get(r.id).from===r.v
  for(const w of t.list('work')){
    const d=w.data
    if(skipRunning&&d.status==='running')continue
    const settle=d.status==='waiting'&&d.question&&Array.isArray(d.waitPlanTargets)&&d.waitPlanTargets.some(matches)
    if(!settle&&!owners.has(w.id)&&!d.refs?.some(matches)&&!w.refs?.some(matches))continue
    const refs=reconcileRefs(w.refs,advanced)
    const sources=reconcileRefs(d.refs,advanced)
    if(!settle&&refs===w.refs&&sources===d.refs)continue
    const data={...d}
    if(sources)data.refs=sources
    if(settle)Object.assign(data,{status:'completed',question:null,form:null,expiresAt:null,waitPlanTargets:null,reason:null,runId:null})
    t.put('work',data,w.id,{expected:w.v,author:'system',workId:w.id,trigger:d.kind,refs})
  }
}

function dedupeEdges(list){
  if(!list)return list
  const seen=new Set(),out=[]
  for(const r of list){
    if(!r?.id)continue
    const key=r.id+'#'+(r.v??'')
    if(seen.has(key))continue
    seen.add(key)
    out.push(r)
  }
  return out
}

export function reconcileNoteProposals(t,resolvedNotes){
  if(!resolvedNotes?.length)return
  const byId=new Map(resolvedNotes.map(item=>[item.current.id,item]))
  const rewrite=list=>{
    if(!list)return list
    let changed=false
    const next=[]
    for(const r of list){
      const hit=byId.get(r.id)
      if(!hit||r.v!==hit.previous.v){next.push(r);continue}
      changed=true
      if(hit.current.data.status==='adopted')next.push({...r,v:hit.current.v})
      else next.push(...(hit.previous.refs??hit.previous.data.refs??[]))
    }
    return changed?dedupeEdges(next):list
  }
  for(const w of t.list('work')){
    const d=w.data
    if(d.status==='running')continue
    const refs=rewrite(w.refs),sources=rewrite(d.refs)
    if(refs===w.refs&&sources===d.refs)continue
    const data=sources===d.refs?d:{...d,refs:sources}
    t.put('work',data,w.id,{expected:w.v,author:'system',workId:w.id,trigger:d.kind,refs})
  }
}
