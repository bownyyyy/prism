import {explicitSlots,conflicts,ref,now,uuid} from '../app/domain.js'
import {allowed,original} from './visibility.mjs'
import {check} from '../app/extensions.js'
import {captureClauses} from '../bot/clauses.mjs'

export function recordDecision(t,run,operationId,args){
  const work=t.get(run.workId),source=t.get(work?.data.sourceId)
  const disabled=t.get('policy')?.data.disabledTools??[]
  check(run.kind==='look'&&!run.untrusted && work?.data.runId===run.id && work.data.status==='running' &&
    allowed(t,source,'background',true) && !['record_decision','prism:decision','apply_change'].some(x=>disabled.includes(x)),
    '这次手记不能登记事项','denied')
  const clause=captureClauses(source,Date.now()).find(c=>c.sourceClause===args.sourceClause)
  check(clause,'这句话没有可用的登记依据','denied')
  const {type,title,sourceClause,start,end}=clause
  const key='clause/'+sourceClause
  const known=t.read(key)
  const existing=known?t.get(known):t.list(type).find(o=>o.data.sourceClause===sourceClause)
  if(known||existing||clause.offline){
    check(existing&&allowed(t,existing,'background'),'原安排已经改变，保留本人选择','expired')
    t.log({operation:'record_decision',operationId,workId:run.workId,runId:run.id,trigger:'look',
      targetId:existing.id,version:existing.v,result:'duplicate',refs:[ref(source)]})
    return {...ref(existing),unchanged:true,manual:!!existing.data.manual,refs:[ref(existing)]}
  }
  const id=uuid(),data={title,sourceClause,sourceId:source.id,zone:source.data.zone}
  check(allowed(t,{id,type,data,created:now()},'background',true),'这类资料不可修改','denied')
  const anchor={...ref(source),start,end}
  const o=t.put(type,data,id,{author:'bot',expected:0,operationId,workId:run.workId,runId:run.id,
    trigger:'look',basis:'owner',refs:[anchor]})
  t.set(key,id)
  return {...ref(o),type,status:'committed',operationId,refs:[ref(o)]}
}

// Only the authenticated message and referenced draft can supply times and targets.
// No model argument is ever used as a title, a reminder or a new authority.
export function commitDecision(t,run,operationId,args){
  const m=t.get(run.messageId)
  check(run.kind==='chat'&&!run.untrusted&&m?.type==='message'&&original(m)&&
    m.data.conversationId===run.conversationId&&allowed(t,m)&&(!args.messageId||args.messageId===m.id),
    '请使用当前话题里本人的直接交代','denied')
  const key='decision/'+m.id
  if(t.read(key))return {...t.read(key),duplicate:true}
  const raw=m.data.text.trim(), d=m.data
  const expressed=Date.parse(m.created)
  check(expressed<=Date.now()+30000 && Date.now()-expressed<24*3600000,'交代的时间已经变化','expired')
  check(!d.quote&&!d.source&&!d.files?.length&&!d.just && !/引文|不安排|先看看|预览|不要|不要动|示例|例子|假如|如果|可能|取消|再说|先别|只记|计划一下|试排|等我|[?？“”「」]|https?:/.test(raw),
    '请先保留草案','denied')
  let slots,artifact
  if(/^(?:好[的，, ]*)?(?:就|请)?(?:帮我|把它)?(?:放进日程|留这一次|按这个安排|采纳这份安排|确认安排|这样定)[。吧！!]*$/u.test(raw)){
    const drafts=t.list('artifact').filter(o=>o.data.conversationId===d.conversationId&&o.data.kind==='plan'&&
      o.data.status==='draft'&&o.author==='bot'&&o.created<=m.created&&allowed(t,o))
    check(drafts.length===1,'请先选定要采用的草案')
    artifact=drafts[0]
    check(artifact.updated<=m.created && (!d.replyTo||artifact.id===d.replyTo||t.get(d.replyTo)?.data.workId===artifact.data.workId),
      '草案有变化，请先核对','conflict')
    slots=artifact.data.slots
  }else{
    check(/^(请|帮我|给我|替我|安排|登记|加上|记得|约好|我会|我要|日程|定在)/u.test(raw),'请先试排')
    slots=explicitSlots(m,new Date(expressed))
    check(slots.length===1 && raw.split(/[。！？;\n；]/).filter(x=>x.trim()).length===1,'请先核对安排')
  }
  check(Array.isArray(slots)&&slots.length>0&&slots.length<=14,'请先核对草案')
  const busy=t.list('action').filter(o=>!o.data.done && !slots.some(s=>s.id===o.id))
  const planned=[]
  for(const s of slots){
    const prev=s.id?t.get(s.id):null
    check(!s.id || prev?.type==='action'&&prev.v===s.v&&prev.data.fixed===false&&!prev.data.manual&&allowed(t,prev,'chat',true),'这项安排需要你亲自核对','conflict')
    const at=Date.parse(s.start)
    check(at>Date.now()&&(!s.end||Date.parse(s.end)>at),'这个时段已经过去或无效','expired')
    const data={...prev?.data,title:s.title,start:new Date(at).toISOString(),end:s.end?new Date(s.end).toISOString():undefined,zone:d.zone,
      sourceClause:artifact?undefined:s.sourceClause,sourceId:m.id,fixed:!artifact}
    check(!busy.some(o=>conflicts(o.data,data))&&!planned.some(o=>conflicts(o.data,data)),'已有安排或约束需要核对','conflict')
    const proposal={id:s.id??uuid(),type:'action',data,created:now()}
    check(allowed(t,proposal,'chat',true),'日程为只读','denied')
    planned.push({...proposal,expected:prev?.v??0})
  }
  const options={author:'bot',runId:run.id,workId:run.workId,trigger:'chat',basis:m.id}
  const refs=planned.map((o,i)=>ref(t.put('action',o.data,o.id,{...options,operationId:i?operationId+':'+i:operationId,expected:o.expected})))
  if(artifact)refs.push(ref(t.put('artifact',{...artifact.data,status:'adopted'},artifact.id,{...options,expected:artifact.v})))
  return t.set(key,{...refs[0],refs,operationId,status:'committed'})
}
