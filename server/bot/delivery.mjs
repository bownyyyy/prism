import {active} from '../app/extensions.js'
import {ref} from '../app/domain.js'
import {committed} from './receipts.mjs'
import {isQuietBotResult} from './orca.mjs'

// Recognize explicit delivery requests only. The model cannot lower a stored
// requirement, and quoted instructions are never a source of requirements.
const request=/(?:请|为我|给我|替我|帮我|我要|需要|麻烦|能否|可以|还要|^|\s)(?:你|给我|帮我|替我|真正|先|直接|再)?(?:新建|创建|建立|建好|生成|提交|交付|撰写|整理成|整理一|输出|保存|写出?|做出?|制作|起草|修改|更新|导出|拟定|列出|给出?|提供|编辑|补全|完成|改成|安排|试排)|(?:把|将).{1,80}?(?:整理|改|写|做|保存|汇总|生成|输出)成|(?:给我|我想要|我需要|来|我要)(?:一|个|份)|\b(?:create|write|draft|make|produce|deliver|generate|save|update|submit)\b/iu
const skip=/不要|不必|不用|无需|不需要|先别|别再|别写|别做|禁止|假如|例如|举例|能做什么|是什么意思|是否可以|为什么|(?:do not|don't|how (?:do|can|to)|what is|example|without)\b/iu
const noteRequest=/(?:记成|存为|存成|写成|记入|记到|存入|保存为|整理成|整理为|提炼为|提炼成)(?:我(?:的)?|个人|一(?:篇|条|份|则))*(?:笔记|手记)|把刚才.*?记下来|\b(?:save(?:\s+(?:it|this|that|the conversation))?\s+as|turn(?:\s+(?:it|this|that|the conversation))?\s+into)\s+(?:a\s+)?note\b/iu
const formats=[
  ['note_proposal',noteRequest],
  ['document',/文档|文稿|报告|草稿|草案|文件|(?:^|\b)(?:document|report|file)\b/iu],
  ['plan',/试排|排期|日程草案|时间表|排班表|日程表|安排草案|计划表|(?:^|\b)(?:schedule|timetable)\b/iu],
  ['view',/视图|看板|关系图|图谱|\b(?:view|dashboard)\b/iu],
  ['compare',/对照表|对比表|\bcomparison table\b/iu],
  ['timeline',/时间线|时间轴|\btimeline\b/iu],
  ['wiki',/wiki|知识页/iu],
  ['collection',/集合|\bcollection\b/iu],
  ['tool',/计算工具|自定义工具|纯函数工具/iu],
  ['plugin',/插件|\bplugin\b/iu],
  ['skill',/技能|\bskill\b/iu]
]
const reply=/回复(?:我)?|答复|告诉我|发给我|\breply\b|\brespond\b/iu
const noReply=/(?:不用|无需|不必|不要|别|免于)(?:再)?(?:回复|答复)|\bno reply\b/iu
export function deliveryFor(kind,source,previous){
  if(['look','tidy'].includes(kind))return {kind:'maintenance'}
  const d=source?.data??{}
  const text=String(d.text??'').trim().slice(0,12000)
    .replace(/“[^”]*”|「[^」]*」|"[^"]*"|\x60[^\x60]*\x60|^>.*$/gmu,'')
  const base=kind==='automation'&&!d.conversationId?'maintenance':'result'
  if(d.quote||d.source||d.imported||d.originalAuthor&&d.originalAuthor!=='user')return {kind:base}
  const explicit=d.delivery
  const kinds=new Set(formats.map(([k])=>k).filter(k=>Array.isArray(explicit?.kinds)&&explicit.kinds.includes(k)))
  let fresh=explicit?.fresh===true
  for(const part of text.split(/[，,。；;！？!?\n]/u)){
    const position=part.search(request),question=part.search(/如何|怎样|怎么/)
    if(skip.test(part))continue
    const note=part.search(noteRequest)
    if(note>=0){
      if(question>=0&&question<=note||/别|不想|不许|不能|能不能不|无需|取消|\b(?:never|don't|do not)\b/iu.test(part.slice(0,note)))continue
      // A draft or report mentioned as the source is not another delivery.
      kinds.add('note_proposal')
      if(/新建|全新|\bnew\b/iu.test(part))fresh=true
      continue
    }
    if(position<0||question>=0&&question<=position)continue
    if(part.trim()==='试排')continue
    // A "日程草案" is a single plan. Do not demand a second document for it.
    const normalized=part.slice(position).replace(/(日程|安排|排期)(?:草案|草稿)/gu,'日程表')
    for(const [name,re] of formats)if(re.test(normalized))kinds.add(name)
    if(/(?<!更)新(?:建|的|文|草|视|页|报|版)|全新|\bnew\b/iu.test(part))fresh=true
  }
  const explicitReply=explicit?.reply===true||reply.test(text)&&!noReply.test(text)
  let value={kind:explicitReply?'reply':base}
  if(kinds.size)value={kind:[...kinds][0],kinds:[...kinds],reply:explicitReply,fresh}
  else if(previous&&['amend','reply'].includes(d.mode)&&previous.kinds?.length&&
    !/不用|不要|不必|无需|取消|算了|只(?:要|用|需)?回复|改为只|先别|停止|cancel|never mind/iu.test(text)){
    value={...previous,fresh:d.mode==='reply'&&previous.fresh,reply:explicitReply||!noReply.test(text)&&previous.reply}
  }
  if(d.mode==='reply'&&previous&&!kinds.size&&value.kinds)return value
  return {...value,requestId:source?.id}
}

function validArtifact(t,target,can){
  const d=target.data,kind=d.kind??'document'
  if(kind==='note_proposal')return d.status==='draft'&&typeof d.text==='string'&&!!d.text.trim()
  if(kind==='plan')return !!d.slots?.length&&d.slots.every(s=>s.title?.trim()&&Date.parse(s.start)<Date.parse(s.end))
  if(kind==='view'){
    const view=t.get(d.viewId)
    return view?.type==='view'&&active(view)&&can(view)
  }
  return !!d.text?.trim()
}

function matchingWrites(t,w,run,ids){
  const need=w.data.delivery
  return ids.map(id=>committed(t,w.id,id)).filter(item=>item&&item.entry?.outcome!=='quarantined'&&
    (item.event.runId===run.id||need?.requestId&&item.entry?.requestId===need.requestId))
}

export function mayUpdate(t,w,run,args,ids){
  if(!args.id||!w.data.delivery?.fresh)return true
  const kind=args.type==='artifact'?(args.data?.kind??t.get(args.id)?.data.kind??'document'):args.type
  if(!w.data.delivery.kinds?.includes(kind))return true
  return matchingWrites(t,w,run,ids).some(item=>item.event.operation==='create'&&item.target.id===args.id)
}

export function evaluate(t,w,run,ids,text,can){
  const d=w.data,need=d.delivery,artifacts=[],delivered=new Set()
  const reply=!!(d.conversationId&&typeof text==='string'&&text.trim()&&!isQuietBotResult(text))
  let result=false
  const writes=matchingWrites(t,w,run,ids)
  const created=new Set(writes.filter(x=>x.event.operation==='create'&&x.target.v===1).map(x=>x.target.id))
  for(const {target,event} of writes){
    const id=event.operationId
    const current=t.get(target.id)
    const resolvedProposal=target.type==='artifact'&&['note_proposal','plan'].includes(target.data.kind)&&
      current&&!current.deleted&&current.author==='user'&&current.v===target.v+1&&
      current.data.kind===target.data.kind&&current.data.workId===w.id&&current.data.conversationId===d.conversationId&&
      (current.data.status==='adopted'&&can(current)&&
          (target.data.kind!=='note_proposal'||
            current.data.text===target.data.text&&current.data.title===target.data.title&&
            current.data.occurred===target.data.occurred)||
        target.data.kind==='note_proposal'&&current.data.status==='dismissed'&&
          current.data.text===target.data.text&&current.data.title===target.data.title&&
          current.data.occurred===target.data.occurred&&
          (target.refs??target.data.refs??[]).every(r=>{const s=t.get(r.id);return !!s&&(!r.v||s.v===r.v)&&can(s)}))
    if(!resolvedProposal&&(current?.v!==target.v||!can(target))||need.fresh&&!created.has(target.id))continue
    if(target.type==='artifact'){
      if(target.data.workId!==w.id||target.data.conversationId!==d.conversationId||
        !validArtifact(t,target,can))continue
      const kind=target.data.kind??'document'
      delivered.add(kind)
      if(!resolvedProposal||can(current))artifacts.push({...ref(resolvedProposal?current:target),kind,operationId:id})
      result=true
    }else if(['view','wiki','collection','skill','tool','plugin'].includes(target.type)&&
      (active(target)||target.type==='skill'&&target.author==='bot'&&target.data.status==='disabled')){
      delivered.add(target.type)
      artifacts.push({...ref(target),kind:target.type,operationId:id})
      result=true
    }else if(['action','direction','entry','schema'].includes(target.type))result=true
  }
  const missing=(need.kinds??[]).filter(kind=>!delivered.has(kind))
  if(need.kind==='reply'||need.reply)if(!reply)missing.push('reply')
  if(need.kind==='result'&&!reply&&!result)missing.push('result')
  const names={note_proposal:'笔记提案',document:'文档',plan:'排期草案',view:'视图',compare:'对照表',timeline:'时间线',wiki:'知识页',
    collection:'集合',skill:'技能',tool:'工具',plugin:'插件',reply:'回复',result:'回复或有效成果'}
  return {reply,artifacts,missing,reason:missing.length?'尚未收到可核验的'+missing.map(k=>names[k]).join('、'):null}
}
