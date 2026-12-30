import {explicitSlots,conflicts,ref,now,uuid} from '../app/domain.js'
import {allowed,original,externalMaterial} from './visibility.mjs'
import {adoptionReceipt,reconcilePlan,reconcileWorks} from './adoption.mjs'
import {resolveZone} from '../bot/context.mjs'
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

const negative=/引文|转述|不|别|先看看|看看再|看情况|再看|预览|示例|例子|假如|假设|如果|可能|也许|大概|或许|暂时|待定|还没|取消|撤回|算了|再说|只记|计划一下|试排|等我|考虑|改天|改成|换成|能否|是否|吗|呢|[?？“”「」『』"'‘’\x60>]|http|www\.|\b(?:no|not|never|cancel|maybe|perhaps|if|preview|tentative|wait|later|instead|unless|could|would|should)\b/iu
const affirmative=/^(?:(?:好(?:的)?|ok(?:ay)?|yes)[，,、\s]*)?(?:就|请)?(?:帮我|把它)?(?:确认采纳|确认|采纳|好的?|可以|行|没问题|同意|就这么定|这么定|就这样|这样定|就按这个|按这个来|按这个安排|采纳这份安排|确认安排|放进日程|留这一次|ok(?:ay)?|yes|confirm|adopt|sounds\s+good)(?:吧|[，,\s]*(?:谢谢|please|thanks))?[。.!！\s]*$/iu

const adopted={reason:'already_adopted',field:'artifactId',hint:'无需重复采纳，可以直接告知用户已写入日程',retryable:false}
// Distinguish stale evidence from inaccessible drafts without ever returning
// the unpinned projection or using it to authorize a write.
function staleEvidence(t,o){
  const unpin=list=>list?.map(({id})=>({id}))
  return [...o.refs??[],...o.data.refs??[]].some(r=>r.v!=null&&t.get(r.id)?.v!==r.v)&&
    allowed(t,{...o,refs:unpin(o.refs),data:{...o.data,refs:unpin(o.data.refs)}})
}
function selectDraft(t,m,args,run){
  const d=m.data
  const candidates=t.list('artifact').filter(o=>o.data.conversationId===d.conversationId&&o.data.kind==='plan'&&
    o.author==='bot'&&(args.artifactId===undefined||o.id===args.artifactId))
  const plans=candidates.filter(o=>allowed(t,o))
  const eligible=o=>o.data.status==='draft'&&Date.parse(o.created)<=Date.parse(m.created)
  if(!plans.some(eligible))check(!candidates.some(o=>eligible(o)&&staleEvidence(t,o)),
    '草案引用的资料已经变化，请重新试排','conflict',
    {reason:'stale_draft_refs',field:'artifactId',hint:'请先核对最新资料再更新草案',retryable:false})
  let artifact
  if(args.artifactId!==undefined){
    artifact=plans.find(o=>o.id===args.artifactId)
    check(artifact,'找不到指定的日程草案','not_found',{reason:'draft_not_found',field:'artifactId',
      hint:'请核对 activeDrafts 中的草案编号或重新生成草案',retryable:false})
    check(artifact.data.status!=='adopted','这份日程草案已经采纳过了','conflict',adopted)
    check(artifact.data.status==='draft','这份草案已失效','conflict',{reason:'draft_inactive',field:'artifactId',
      hint:'请使用 activeDrafts 中待采纳的日程草案',retryable:false})
  }else{
    const drafts=plans.filter(eligible)
    if(!drafts.length){
      check(!plans.some(o=>o.data.status==='adopted'&&Date.parse(o.updated)>=Date.parse(m.created)-86400000),
        '这份日程草案已经采纳过了','conflict',adopted)
      check(false,'没有待采纳的日程草案','invalid',{reason:'no_active_draft',field:'artifactId',
        hint:'当前对话没有待采纳的日程草案，请先调用 propose_schedule 生成草案',retryable:false})
    }
    check(drafts.length===1,'请先选定要采用的草案','invalid',{reason:'ambiguous_drafts',field:'artifactId',
      hint:'请按本人所指传入 artifactId，无法确定时请本人选择。'+drafts.map(o=>o.id+'（'+(o.data.title||'日程草案').slice(0,60)+'）').join('、'),retryable:true})
    artifact=drafts[0]
  }
  check(args.expectedVersion==null||args.expectedVersion===artifact.v,'草案版本已变化，请先核对最新草案','conflict',
    {reason:'version_mismatch',field:'expectedVersion',hint:'当前最新版本为 v'+artifact.v,retryable:true})
  check(Date.parse(artifact.updated)<=Date.parse(m.created)&&Date.parse(artifact.created)<=Date.parse(m.created),
    '请重新核对修改过的草案','conflict',{reason:'draft_modified_after_confirmation',field:'artifactId',
      hint:'草案在用户确认之后被修改过，请让用户确认最新草案或由用户点采纳按钮',retryable:false})
  const reply=d.replyTo&&t.get(d.replyTo)
  check(!d.replyTo||d.replyTo===artifact.id||reply?.type==='message'&&reply.data.conversationId===d.conversationId&&(
    reply.data.role==='assistant'&&(artifact.data.workId&&reply.data.workId===artifact.data.workId||args.artifactId===artifact.id)||
    ['reply','amend'].includes(d.mode)&&(artifact.data.workId===run.workId||args.artifactId===artifact.id)),
    '回复所指的草案不明确','conflict',{reason:'reply_target_mismatch',field:'artifactId',
      hint:'请核对回复所指的工作及草案编号，无法确定时请本人选择',retryable:true})
  check(allowed(t,artifact,'chat',true),'这份草案为只读','denied',{reason:'draft_read_only',field:'artifactId',
    hint:'请由本人在草案上操作',retryable:false})
  return artifact
}

// Only the authenticated message and referenced draft can supply times and targets.
// No model argument is ever used as a title, a reminder or a new authority.
export function commitDecision(t,run,operationId,args={}){
  const m=t.get(run.messageId)
  const d=m?.data
  check(d?.answers==null&&d?.answerSummary!==true,'结构化表单回复不能直接授权日程变更','denied',
    {reason:'form_reply_cannot_authorize',hint:'请先调用 propose_schedule 展示草案，由用户点击采纳或通过独立文本消息明确确认',retryable:false})
  check(run.kind==='chat'&&!run.untrusted&&m?.type==='message'&&original(m)&&!externalMaterial(m)&&
    m.data.conversationId===run.conversationId&&allowed(t,m),'请使用当前话题里本人的直接交代','denied',
    {reason:'untrusted_input',field:'messageId',hint:'只能按当前本人消息登记，引用或外部内容不能授权',retryable:false})
  check(args.messageId===undefined||args.messageId===m.id,'只能提交当前消息','denied',
    {reason:'message_mismatch',field:'messageId',hint:'省略 messageId 或使用本轮 input.id',retryable:true})
  const key='decision/'+m.id
  const previous=t.read(key)
  if(previous){
    check(!previous.refs.some(r=>t.get(r.id)?.type==='artifact'),'这份日程草案已经采纳过了','conflict',adopted)
    return {...previous,duplicate:true}
  }
  const raw=d.text.trim(),expressed=Date.parse(m.created)
  check(expressed<=Date.now()+30000&&Date.now()-expressed<86400000,'交代的时间已经变化','expired',
    {reason:'confirmation_expired',field:'messageId',hint:'需要本人重新确认',retryable:false})
  check(!d.just&&!negative.test(raw),'请先保留草案','denied',
    {reason:'not_confirmed',field:'messageId',hint:'有否定、疑问、引文或试排意图时不可写入日程',retryable:false})
  const zone=resolveZone(t,m,d.conversationId)
  let slots,artifact
  if(affirmative.test(raw)){
    artifact=selectDraft(t,m,args,run)
    slots=artifact.data.slots
  }else{
    if(args.artifactId===undefined&&args.expectedVersion==null&&/^(请|帮我|给我|替我|安排|登记|加上|记得|约好|我会|我要|日程|定在)/u.test(raw))
      slots=explicitSlots({...m,data:{...d,zone}},new Date(expressed))
    check(slots?.length===1&&raw.split(/[。！？;\n；]/).filter(x=>x.trim()).length===1,'请先核对安排','invalid',
      {reason:'no_explicit_schedule',field:'messageId',hint:'需要本人明确交代一项带具体时间的安排，否则先用 propose_schedule 试排',retryable:false})
  }
  check(Array.isArray(slots)&&slots.length>0&&slots.length<=14&&slots.every(s=>s&&typeof s.title==='string'&&s.title.trim()),
    '请先核对草案','invalid',{reason:'invalid_draft_slots',field:'slots',hint:'请重新试排 1 到 14 个有效时段',retryable:false})
  const busy=t.list('action').filter(o=>!o.data.done&&!slots.some(s=>s.id===o.id))
  const planned=[],movedActions=new Map()
  for(const s of slots){
    const prev=s.id?t.get(s.id):null
    check(s.id===undefined||prev?.type==='action'&&prev.v===s.v&&prev.data.fixed===false&&!prev.data.manual&&
      allowed(t,prev,'chat',true)&&!planned.some(o=>o.id===s.id),'这项安排需要你亲自核对','conflict',
      {reason:'slot_action_locked_or_stale',field:'slots',hint:'请重新读取可移动事项及版本，更新草案后由本人确认',retryable:false})
    const at=Date.parse(s.start)
    check(at>Date.now()&&(!s.end||Date.parse(s.end)>at),'这个时段已经过去或无效','expired',
      {reason:'past_or_invalid_slot',field:'slots',hint:'请用未来的有效时段重新试排',retryable:false})
    const data={...prev?.data,title:s.title,start:new Date(at).toISOString(),end:s.end?new Date(s.end).toISOString():undefined,zone,
      sourceClause:artifact?undefined:s.sourceClause,sourceId:m.id,fixed:!artifact}
    check(!busy.some(o=>conflicts(o.data,data))&&!planned.some(o=>conflicts(o.data,data)),'已有安排或约束需要核对','conflict',
      {reason:'schedule_conflict',field:'slots',hint:'请核对时间重叠，改用 propose_schedule 试排其他时段',retryable:false})
    const proposal={id:s.id??uuid(),type:'action',data,created:now()}
    check(allowed(t,proposal,'chat',true),'日程为只读','denied',
      {reason:'schedule_read_only',field:'slots',hint:'请由本人在日程中操作',retryable:false})
    if(prev)movedActions.set(prev.id,{from:prev.v,to:prev.v+1,previous:prev})
    planned.push({...proposal,expected:prev?.v??0})
  }
  const options={author:'bot',runId:run.id,workId:run.workId,trigger:'chat',basis:m.id}
  const refs=planned.map((o,i)=>ref(t.put('action',o.data,o.id,{...options,operationId:i?operationId+':'+i:operationId,expected:o.expected})))
  if(artifact){
    const adoption=adoptionReceipt(refs,movedActions)
    const change=reconcilePlan(artifact,{data:{...artifact.data,status:'adopted',adoption}},movedActions)
    const plan=t.put('artifact',change.data,artifact.id,{...options,expected:artifact.v,refs:change.refs})
    refs.push(ref(plan))
    const advanced=new Map(refs.map(r=>[r.id,{from:r.v-1,to:r.v}]))
    reconcileWorks(t,[plan],advanced)
  }
  return t.set(key,{...refs[0],refs,operationId,status:'committed'})
}
