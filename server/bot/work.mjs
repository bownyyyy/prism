import {randomUUID} from 'node:crypto'
import {check,active,isId} from '../app/extensions.js'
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
const plain=value=>value!==null&&typeof value==='object'&&[Object.prototype,null].includes(Object.getPrototypeOf(value))
const fits=(value,max)=>typeof value==='string'&&value.length<=2*max&&Array.from(value).length<=max
const RESERVED_FORM_KEYS=new Set(['draft','drafts','local','type'])

export function sanitizeForm(form){
  function valid(ok,field,hint){
    check(ok,'请核对追问表单','invalid',{reason:'invalid_form',field,hint,retryable:true})
  }
  function label(value,max,field){
    valid(shortText(value)&&fits(value.trim(),max),field,'请填写 1 到 '+max+' 个字')
    return value.trim()
  }
  function optional(value,max,field){
    valid(fits(value,max),field,'请传不超过 '+max+' 个字的文本')
    return value.trim()
  }
  function flag(value,fallback,field){
    valid(value===undefined||typeof value==='boolean',field,'请传 true 或 false')
    return value??fallback
  }
  valid(plain(form)&&Array.isArray(form.fields)&&form.fields.length>=1&&form.fields.length<=6,
    'form.fields','请提供 1 到 6 个字段')
  const ids=new Set()
  const fields=form.fields.map((f,i)=>{
    const path='form.fields['+i+'].'
    valid(plain(f)&&typeof f.id==='string'&&/^[a-zA-Z0-9_.-]{1,40}$/.test(f.id)&&!ids.has(f.id),
      path+'id','字段编号须唯一，限 1 到 40 个英文字母、数字、下划线、点或短横线')
    check(!RESERVED_FORM_KEYS.has(f.id),'表单字段编号已保留','invalid',
      {field:'form',reason:'reserved_field_id',hint:'字段 id 不能使用保留名 draft/drafts/local/type',retryable:true})
    ids.add(f.id)
    const {id,kind,default:initial}=f
    valid(['single','multi','toggle','text'].includes(kind),path+'kind','请选择 single、multi、toggle 或 text')
    const field={id,label:label(f.label,40,path+'label'),kind,required:flag(f.required,true,path+'required')}
    if(f.placeholder!==undefined)field.placeholder=optional(f.placeholder,80,path+'placeholder')
    const custom=flag(f.allowCustom,false,path+'allowCustom')
    const values=new Set()
    if(kind==='single'||kind==='multi'){
      valid(Array.isArray(f.options)&&f.options.length>=1&&f.options.length<=12,path+'options','请选择 1 到 12 项')
      field.allowCustom=custom
      field.options=f.options.map((item,j)=>{
        const key=path+'options['+j+']'
        const option=typeof item==='string'?{value:item}:item
        valid(plain(option),key,'请传字符串或含 value 的对象')
        const value=label(option.value,64,key+'.value')
        valid(!values.has(value),key+'.value','同一字段的选项值不能重复')
        values.add(value)
        const out={value,label:label(option.label===undefined?value:option.label,40,key+'.label')}
        if(option.description!==undefined)out.description=optional(option.description,80,key+'.description')
        return out
      })
    }
    if(initial!=null){
      const key=path+'default'
      if(kind==='single')valid(shortText(initial)&&(custom||values.has(initial)),key,'请传一个选项值或允许自定义')
      if(kind==='multi'){
        valid(Array.isArray(initial)&&initial.every(shortText)&&new Set(initial).size===initial.length,
          key,'请传不重复的非空字符串数组')
        valid(custom||initial.every(v=>values.has(v)),key,'默认值须来自选项，或将 allowCustom 设为 true')
      }
      if(kind==='toggle')valid(typeof initial==='boolean',key,'请传 true 或 false')
      if(kind==='text')valid(fits(initial,240),key,'请传不超过 240 个字的文本')
    }
    if(initial!==undefined)field.default=initial
    return field
  })
  const out={fields,allowDefaultSubmit:flag(form.allowDefaultSubmit,true,'form.allowDefaultSubmit')}
  if(form.submitLabel!==undefined)out.submitLabel=optional(form.submitLabel,24,'form.submitLabel')
  return out
}

export function sanitizeAnswers(answers){
  const validValue=v=>v===null||typeof v==='boolean'||Number.isFinite(v)||fits(v,2048)||
    Array.isArray(v)&&v.length<=64&&v.every(x=>fits(x,2048))
  check(plain(answers)&&Object.keys(answers).length<=64&&
    Object.entries(answers).every(([k,v])=>shortText(k)&&fits(k,80)&&!RESERVED_FORM_KEYS.has(k)&&validValue(v))&&
    Buffer.byteLength(JSON.stringify(answers))<=8192,'请核对回答内容','invalid',
    {reason:'invalid_answers',field:'answers',hint:'请发送 8 KiB 以内的对象，值限文本、文本数组、布尔值、数字或 null',retryable:true})
  return answers
}

function answerText(answers,form){
  return Object.entries(answers).map(([key,value])=>{
    const field=form?.fields.find(f=>f.id===key)
    const display=v=>field?.options?.find(o=>o.value===v)?.label??
      (v===true?'是':v===false?'否':v==null?'未填写':String(v))
    const text=Array.isArray(value)?value.map(display).join('、'):display(value)
    return (field?field.label+'：':key+': ')+(text||'未填写')
  }).join('\n')
}

export function update(t,w,patch){
  let data={...w.data,...patch}
  if(w.data.status==='running'&&data.status!=='running')data=retire(t,w,data)
  // Only an explicitly bound question may be settled by adopting a plan.
  if(data.status!=='waiting'||!data.question)data.waitPlanTargets=null
  else data.waitPlanTargets??=null
  return t.put('work',data,w.id,{expected:w.v,author:'system',workId:w.id,runId:data.runId,trigger:data.kind,refs:w.refs})
}
function create(t,data){
  const id=randomUUID()
  return t.put('work',{status:'queued',...data},id,{author:'system',workId:id,trigger:data.kind})
}
function nextTurn(t,w,message,now) {
  const {question,form,wakeAt,eventId,goal}=w.data
  return update(t,w,{status:'queued',messageId:message.id,originMessageId:w.data.originMessageId??w.data.messageId,
    queuedAt:iso(now),delivery:deliveryFor('chat',message,w.data.delivery),
    priorIds:[...w.data.priorIds??[],w.data.messageId].filter(Boolean).slice(-12),
    refs:dedupe([...(w.data.refs??[]),ref(message),...(message.data.refs??[])]),
    resumeFrom:{question,form,answers:message.data.answers,wakeAt,eventId,goal,priorMessageId:w.data.messageId},
    reason:null,runId:null,question:null,form:null,wakeAt:null,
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
  }else if(d.action==='cancel') Object.assign(patch,{status:'cancelled',form:null})
  else if((d.action==='reply'&&s==='waiting'&&w.data.question || d.action==='amend'&&['running','queued','waiting'].includes(s))&&w.data.conversationId){
    const answers=d.answers===undefined?undefined:sanitizeAnswers(d.answers)
    const text=shortText(d.text)?d.text:answers&&answerText(answers,w.data.form)
    check((d.text==null||typeof d.text==='string')&&shortText(text),'请先写下补充内容')
    check(!w.data.expiresAt||Date.parse(w.data.expiresAt)>now,'这次等待已经结束','expired')
    const source=t.get(w.data.messageId)
    const msg=t.put('message',{conversationId:w.data.conversationId,role:'user',text,replyTo:source?.id,zone:source?.data.zone,
      mode:d.action,delivery:d.delivery,...(answers?{answers,answerSummary:true}:{})},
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
  const {question,wakeAt,eventId,expiresAt,goal,confirmArtifactId,confirmArtifactVersion}=args
  let plan
  if(confirmArtifactId!==undefined||confirmArtifactVersion!=null){
    check(shortText(question),'确认草案需要提问','invalid',{reason:'confirmation_requires_question',
      field:'confirmArtifactId',hint:'草案确认只能与 question 一起使用，定时或事件等待请省略确认参数',retryable:true})
    check(isId(confirmArtifactId),'请提供要确认的草案编号','invalid',{reason:'confirmation_id_required',
      field:'confirmArtifactId',hint:'请传 confirmArtifactId，独立问题请省略两个确认参数',retryable:true})
    plan=t.get(confirmArtifactId)
    check(plan?.type==='artifact'&&plan.data.kind==='plan'&&plan.data.status==='draft'&&
      plan.data.conversationId===run.conversationId&&visible(t,plan,run.purpose),
      '找不到可确认的日程草案','invalid',{reason:'invalid_confirmation_target',field:'confirmArtifactId',
        hint:'请核对本次对话中 activeDrafts 或 propose_schedule 返回的日程草案编号',retryable:true})
    if(confirmArtifactVersion!=null){
      check(Number.isSafeInteger(confirmArtifactVersion)&&confirmArtifactVersion>0,'请核对草案版本','invalid',
        {reason:'invalid_version',field:'confirmArtifactVersion',hint:'请传草案的正整数版本 v',retryable:true})
      check(plan.v===confirmArtifactVersion,'草案版本已变化','conflict',{reason:'version_mismatch',
        field:'confirmArtifactVersion',hint:'请核对最新草案，当前版本为 v'+plan.v,retryable:true})
    }
  }
  check(args.form===undefined||shortText(question),'表单需要一个问题','invalid',
    {reason:'form_requires_question',field:'form',hint:'form 只能与 question 一起使用',retryable:true})
  check([question,wakeAt,eventId].filter(x=>x!=null).length===1&&[question,wakeAt,eventId].some(shortText),
    '只接受一种等待条件','invalid',{reason:'invalid_wait_condition',hint:'只传 question、wakeAt、eventId 之一',retryable:true})
  if(question) check(run.conversationId&&shortText(question),'需要可回答的话题')
  const form=args.form===undefined?null:sanitizeForm(args.form)
  const future=s=>typeof s==='string'&&/(Z|[+-]\d\d:\d\d)$/.test(s)&&Date.parse(s)>now
  if(wakeAt)check(future(wakeAt),'请给出将来时刻')
  if(expiresAt)check(future(expiresAt)&&(!wakeAt||Date.parse(wakeAt)<Date.parse(expiresAt)),'请核对截止时间')
  const event=eventId&&t.get(eventId)
  if(eventId)check(visible(t,event,run.purpose),'等待对象不可用','denied')
  return {question,...(form?{form}:{}),...(plan?{waitPlanTargets:[ref(plan)]}:{}),
    wakeAt,eventId,eventVersion:event?.v,expiresAt,goal:shortText(goal)?goal.slice(0,320):undefined}
}
export function schedule(t,{visible,now,tidy=true}){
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
        update(t,w,{form:null,...lease.wait,status:'waiting',refs:lease.refs??d.refs})
      }else{
        const safe=!!lease&&(!lease.workId||lease.workId===w.id)&&!lease.effects&&!lease.receipts?.length&&d.attempts<3
        update(t,w,{status:safe?'queued':'paused',form:null,reason:safe?'执行已恢复':'需要核对先前的执行结果'})
      }
      t.log({operation:'codex.recover',workId:w.id,runId:d.runId,result:t.get(w.id).data.status,
        usage:{measurement:'unknown'}})
    }else if(d.status==='waiting'){
      if(d.expiresAt&&Date.parse(d.expiresAt)<=now){
        update(t,w,{status:'cancelled',form:null,reason:'等待已到期'})
        continue
      }
      const event=d.eventId&&t.get(d.eventId)
      const purpose=d.kind==='chat'?'chat':'background'
      if(d.eventId&&(!event||!visible(t,event,purpose))){
        update(t,w,{status:'paused',form:null,reason:'等待的资料已删除或不再允许访问'})
        continue
      }
      if((d.refs??[]).some(r=>r.id!==d.eventId&&(!visible(t,t.get(r.id),purpose)||r.v&&t.get(r.id)?.v!==r.v))){
        update(t,w,{status:'paused',form:null,reason:'等待依据或访问权限已变化'})
        continue
      }
      if(d.wakeAt&&Date.parse(d.wakeAt)<=now||event&&event.v!==d.eventVersion){
        update(t,w,{status:'queued',runId:null,attempts:0,queuedAt:iso(now),resumeFrom:{eventId:d.eventId,wakeAt:d.wakeAt,goal:d.goal},
          refs:event?dedupe([...(d.refs??[]),ref(event)]):d.refs,eventId:null,eventVersion:null,wakeAt:null,form:null,expiresAt:null})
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
  if(tidy&&new Date(now).getUTCHours()===3&&!issued('tidy',date)&&!t.get('policy')?.data.disabledTools?.includes('apply_change')){
    const can=reader(t,'background',visible)
    const hasMemory=t.list('memory').some(o=>o.author==='bot'&&can(o))
    if(hasMemory||hasReflection(t,can,now))create(t,{kind:'tidy',occurrence:date,refs:[]})
  }
}


