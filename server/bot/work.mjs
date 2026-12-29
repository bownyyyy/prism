import {randomUUID} from 'node:crypto'
import {check,active} from '../app/extensions.js'
import {ref,conflicts} from '../app/domain.js'
import {allowed,reader} from '../core/visibility.mjs'
import {hasReflection} from './reflection.mjs'
import {dedupe} from './context.mjs'
import {state,retire,reconcile} from './receipts.mjs'
import {deliveryFor} from './delivery.mjs'
import {latestWindow,windowMs} from './calendar.mjs'
export {occurrence} from './calendar.mjs'
export {state,setState} from './receipts.mjs'

export const terminal = d=>['completed','cancelled'].includes(d.status)
const iso=ms=>new Date(ms).toISOString()
const shortText=value=>typeof value==='string'&&value.trim().length>0
export function update(t,w,patch){
  let data={...w.data,...patch}
  if(w.data.status==='running'&&data.status!=='running')data=retire(t,w,data)
  return t.put('work',data,w.id,{expected:w.v,author:'system',workId:w.id,runId:data.runId,trigger:data.kind})
}
function create(t,data){
  const id=randomUUID()
  return t.put('work',{status:'queued',...data},id,{author:'system',workId:id,trigger:data.kind})
}
function nextTurn(t,w,message,now) {
  const {question,wakeAt,eventId,goal}=w.data
  return update(t,w,{status:'queued',messageId:message.id,originMessageId:w.data.originMessageId??w.data.messageId,
    queuedAt:iso(now),delivery:deliveryFor('chat',message,w.data.delivery),
    priorIds:[...w.data.priorIds??[],w.data.messageId].filter(Boolean).slice(-12),
    refs:dedupe([...(w.data.refs??[]),ref(message),...(message.data.refs??[])]),
    resumeFrom:{question,wakeAt,eventId,goal,priorMessageId:w.data.messageId},reason:null,runId:null,question:null,wakeAt:null,
    eventId:null,eventVersion:null,expiresAt:null,artifacts:[],missing:[],attempts:0})
}

export function control(t,d,now){
  const w=t.get(d.workId)
  check(w?.type==='work'&&w.v===d.expected,'工作已有变化，请刷新后再试','conflict')
  const s=w.data.status
  check(!terminal(w.data),'这项工作已经结束','expired')
  const patch={runId:null}
  if(d.action==='pause'&&['running','queued','waiting'].includes(s)) patch.status='paused'
  else if(d.action==='resume'&&['paused','failed'].includes(s)){
    patch.status=w.data.question||w.data.wakeAt||w.data.eventId?'waiting':'queued'
    patch.queuedAt=iso(now)
    patch.attempts=0
    patch.reason=null
  }else if(d.action==='cancel'&&s==='reconciling'){
    patch.stopRequested=true
    patch.reason='已停止后续工作，仍在核对先前的操作'
  }else if(d.action==='cancel') patch.status='cancelled'
  else if((d.action==='reply'&&s==='waiting'&&w.data.question || d.action==='amend'&&['running','queued','waiting'].includes(s))&&w.data.conversationId){
    check(shortText(d.text),'请先写下补充内容')
    check(!w.data.expiresAt||Date.parse(w.data.expiresAt)>now,'这次等待已经结束','expired')
    const source=t.get(w.data.messageId)
    const msg=t.put('message',{conversationId:w.data.conversationId,role:'user',text:d.text,replyTo:source?.id,zone:source?.data.zone,mode:d.action,delivery:d.delivery},
      undefined,{author:'user',workId:w.id})
    return nextTurn(t,w,msg,now)
  }else check(false,'当前不能这样操作','conflict')
  return update(t,w,patch)
}
export function accept(t,o,{visible,now,lookDelay}){
  if(o.type==='control') return control(t,o.data,now)
  if(o.deleted||o.local||o.author!=='user') return
  if(o.type==='message'&&o.data.role==='user'){
    const conversationId=o.data.conversationId
    const related=()=>t.list('work').filter(w=>w.data.kind==='chat'&&w.data.conversationId===conversationId)
    const prior=t.workForMessage?t.workForMessage(o.id):related().find(w=>w.data.messageId===o.id||w.data.resumeFrom?.priorMessageId===o.id)
    if(prior) return prior
    if(o.data.mode==='amend'){
      const candidates=related().sort((a,b)=>b.data.sequence-a.data.sequence)
      const target=candidates.find(w=>w.data.status==='running')||candidates.find(w=>w.data.status==='queued')
      if(target) return nextTurn(t,target,o,now)
    }
    const last=t.chatTail?t.chatTail(conversationId):related().sort((a,b)=>(b.data.sequence??0)-(a.data.sequence??0))[0]
    return create(t,{kind:'chat',conversationId,messageId:o.id,sequence:(last?.data.sequence??0)+1,queuedAt:iso(now),delivery:deliveryFor('chat',o),
      priorIds:[...last?.data.priorIds??[],last?.data.messageId].filter(Boolean).slice(-12),
      refs:dedupe([ref(o),...o.data.refs??[]])})
  }
  if(o.type==='record'&&!o.data.just&&visible(t,o,'background')){
    for(const w of (t.activeWorks?.()??t.list('work')).filter(w=>w.data.sourceId===o.id&&w.data.status==='queued')){
      if(w.data.refs[0].v===o.v) return w
      update(t,w,{status:'cancelled',reason:'手记已更新'})
    }
    return create(t,{kind:'look',sourceId:o.id,refs:[ref(o)],notBefore:iso(now+lookDelay)})
  }
}

export function waitPatch(t,args,run,visible,now){
  const {question,wakeAt,eventId,expiresAt,goal}=args
  check([question,wakeAt,eventId].filter(Boolean).length===1,'只接受一种等待条件')
  if(question) check(run.conversationId&&shortText(question),'需要可回答的话题')
  const future=s=>typeof s==='string'&&/(Z|[+-]\d\d:\d\d)$/.test(s)&&Date.parse(s)>now
  if(wakeAt)check(future(wakeAt),'请给出将来时刻')
  if(expiresAt)check(future(expiresAt)&&(!wakeAt||Date.parse(wakeAt)<Date.parse(expiresAt)),'请核对截止时间')
  const event=eventId&&t.get(eventId)
  if(eventId)check(visible(t,event,run.purpose),'等待对象不可用','denied')
  return {question,wakeAt,eventId,eventVersion:event?.v,expiresAt,goal:shortText(goal)?goal.slice(0,320):undefined}
}
export function schedule(t,{visible,now}){
  const works=t.activeWorks?.()??t.list('work')
  const issued=(scope,key)=>t.hasOccurrence?.(scope,key)??works.some(w=>(w.data.automationId??w.data.kind)===scope&&w.data.occurrence===key)
  for(const w of works){
    const d=w.data
    if(terminal(d)||d.status==='failed')continue
    if(d.status==='reconciling'){
      const patch=reconcile(t,w)
      if(patch){
        update(t,w,patch)
        t.log({operation:'codex.reconcile',workId:w.id,runId:d.pendingRun,result:patch.status??'reconciling'})
      }
      continue
    }
    if(d.automationId) {
      const a=t.get(d.automationId)
      if(!active(a)||!a.data.enabled||a.v!==d.automationVersion||a.data.expiresAt&&Date.parse(a.data.expiresAt)<=now){
        update(t,w,{status:'cancelled',reason:'委托已结束或变更'})
        continue
      }
      if(d.status==='queued'&&d.windowEnd&&Date.parse(d.windowEnd)<=now&&!d.resumeFrom){
        update(t,w,{status:'cancelled',reason:'已错过委托的执行时间'})
        t.log({operation:'schedule',trigger:'automation',targetId:a.id,workId:w.id,occurrence:d.occurrence,result:'missed'})
        continue
      }
    }
    if(d.status==='running'&&!(Date.parse(state(t,'run/'+d.runId)?.data.leaseUntil)>now)){
      // Lost after a tool committed? Keep receipts, let the owner decide whether another turn is needed.
      const lease=state(t,'run/'+d.runId)?.data
      if(lease?.wait&&(!lease.workId||lease.workId===w.id)){
        update(t,w,{...lease.wait,status:'waiting',refs:lease.refs??d.refs})
      }else{
        const safe=!!lease&&(!lease.workId||lease.workId===w.id)&&!lease.effects&&!lease.receipts?.length&&d.attempts<3
        update(t,w,{status:safe?'queued':'paused',reason:safe?'执行已恢复':'需要核对先前的执行结果'})
      }
      t.log({operation:'codex.recover',workId:w.id,runId:d.runId,result:t.get(w.id).data.status,
        usage:{measurement:'unknown'}})
    }else if(d.status==='waiting'){
      if(d.expiresAt&&Date.parse(d.expiresAt)<=now){
        update(t,w,{status:'cancelled',reason:'等待已到期'})
        continue
      }
      const event=d.eventId&&t.get(d.eventId)
      const purpose=d.kind==='chat'?'chat':'background'
      if(d.eventId&&(!event||!visible(t,event,purpose))){
        update(t,w,{status:'paused',reason:'等待的资料已删除或不再允许访问'})
        continue
      }
      if((d.refs??[]).some(r=>r.id!==d.eventId&&(!visible(t,t.get(r.id),purpose)||r.v&&t.get(r.id)?.v!==r.v))){
        update(t,w,{status:'paused',reason:'等待依据或访问权限已变化'})
        continue
      }
      if(d.wakeAt&&Date.parse(d.wakeAt)<=now||event&&event.v!==d.eventVersion){
        update(t,w,{status:'queued',runId:null,attempts:0,queuedAt:iso(now),resumeFrom:{eventId:d.eventId,wakeAt:d.wakeAt,goal:d.goal},
          refs:event?dedupe([...(d.refs??[]),ref(event)]):d.refs,eventId:null,eventVersion:null,wakeAt:null,expiresAt:null})
      }
    }
  }
  if(t.get('policy')?.data.background===false) return
  for(const a of t.list('automation')){
    if(!active(a)||!visible(t,a,'background'))continue
    const expires=Date.parse(a.data.expiresAt)
    const window=latestWindow(a.data,Math.min(now,Number.isFinite(expires)?expires-1:now))
    if(!window)continue
    const {key,due}=window
    if(t.read('missed/'+a.id)===key||issued(a.id,key))continue
    if(window.reason||now-due>=windowMs||expires<=now){
      t.set('missed/'+a.id,key)
      t.log({operation:'schedule',trigger:'automation',targetId:a.id,occurrence:key,result:'missed',
        reason:window.reason??(expires<=now?'expired':'outside_window')})
      continue
    }
    const w=create(t,{kind:'automation',automationId:a.id,automationVersion:a.v,occurrence:key,windowEnd:iso(due+windowMs),queuedAt:iso(now),
      conversationId:a.data.conversationId,refs:[ref(a),...a.data.refs??[]]})
    const slot=a.data.slot
    if(slot && a.author==='user'){
      const operationId='slot:'+a.id+':'+key
      if(t.read('occurrence/'+operationId))continue
      const at=due+slot.delay*60000
      const data={title:slot.title,start:iso(at),end:iso(at+slot.minutes*60000),fixed:false,zone:a.data.zone,
        delegationId:a.id,occurrence:key,sourceId:a.id}
      const trial={id:randomUUID(),type:'action',created:iso(now),data}
      const collision=t.list('action').some(o=>!o.data.done&&conflicts(o.data,data))
      const ok=at>now && (!a.data.expiresAt||Date.parse(data.end)<=Date.parse(a.data.expiresAt)) &&
        !collision && allowed(t,trial,'background',true)&&allowed(t,a,'background',true)
      if(ok)t.put('action',data,trial.id,{author:'bot',operationId,workId:w.id,trigger:'automation',basis:a.id})
      else t.log({operationId,operation:'schedule',result:collision?'conflict':'denied',workId:w.id,targetId:a.id,trigger:'automation'})
      t.set('occurrence/'+operationId,{committed:ok,workId:w.id})
      update(t,w,{slotResult:{committed:ok,operationId},receipts:ok?[operationId]:[]})
    }
  }
  const date=iso(now).slice(0,10)
  if(new Date(now).getUTCHours()===3&&!issued('tidy',date)&&!t.get('policy')?.data.disabledTools?.includes('apply_change')){
    const can=reader(t,'background',visible)
    const hasMemory=t.list('memory').some(o=>o.author==='bot'&&can(o))
    if(hasMemory||hasReflection(t,can,now))create(t,{kind:'tidy',occurrence:date,refs:[]})
  }
}


