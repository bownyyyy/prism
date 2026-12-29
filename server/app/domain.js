import {check,isId,validateExtension,extensions,matches} from './extensions.js'
export const uuid=()=>crypto.randomUUID()
export const now=()=>new Date().toISOString()
export const zone=()=>Intl.DateTimeFormat().resolvedOptions().timeZone
export const userTypes=['record','action','direction','stage','reminder','topic','relation','claim','memory','experience','answer','question','method','understanding','wiki','entry','artifact','message','conversation','policy','soul','attachment','delegation','preparation',...extensions]
export const protectedTypes=['policy','reminder','message','automation']
export const ref=o=>({id:o.id,v:o.v})
// Read legacy heads without migrating immutable revisions.
export const memoryTier=d=>d.tier??(d.title==='线索'||d.kind==='clue'?'clue':d.status==='topic'?'topic':'core')
export const pairKey=(a,b)=>JSON.stringify([a,b].sort())
export const dateKey=d=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-')
// Built-in catalog tools have no revision timestamps.
export const newest=(a,b)=>(b.updated??'').localeCompare(a.updated??'') || a.id.localeCompare(b.id)
// Wire offsets count Unicode code points. Walk only as far as the requested
// window, without allocating one array element for every character in a book.
export function textRange(text,start=0,end=Infinity){
  text??=''
  let n=0,i=0
  while(i<text.length&&n<start){i+=text.codePointAt(i)>0xffff?2:1;n++}
  const from=i,first=n
  while(i<text.length&&n<end){i+=text.codePointAt(i)>0xffff?2:1;n++}
  return {start:first,end:n,from,to:i,text:text.slice(from,i)}
}
// Search on the original string. Lowercasing or NFKC may change its length,
// so a normalized offset must never become a pointer into the original.
export function literalPassage(text,query){
  const q=typeof query==='string'&&query.trim()
  if(!q||typeof text!=='string'||!text)return
  let pos=text.indexOf(q)
  if(pos<0&&q.length<=1200){
    const literal=q.replace(/[.*+?^$()|[\]{}\\]/g,'\\$&')
    pos=text.search(new RegExp(literal,'iu'))
  }
  if(pos<0)return
  let at=0
  for(let i=0;i<pos;at++)i+=text.codePointAt(i)>0xffff?2:1
  let start=Math.max(0,at-20)
  const lead=textRange(text,start,at).text
  const split=lead.search(/[。！？\n]/u)
  if(start&&split>=0&&split<lead.length-5){
    const trim=/^[。！？\s]+/u.exec(lead.slice(split))[0].length
    start+=Array.from(lead.slice(0,split+trim)).length
  }
  const part=textRange(text,start,start+180)
  return {start,end:part.end,text:part.text}
}
export function fragment(text,{start=0,end}={}) {
  check(Number.isInteger(start) && start>=0 && (end==null || (Number.isInteger(end) && start<end)),'原文的这一段已经变化')
  const part=textRange(text,start,end??Infinity)
  check(part.start===start&&(end==null||part.end===end),'原文的这一段已经变化')
  return part.text
}
export function references(o,{includeMembers=true,includeOrigin=true}={}) {
  const d=o.data
  const refs=[...(o.refs??[]),...(d.refs??[])]
  const extra = [d.from && o.type==='relation'?d.from:null,o.type==='relation'?d.to:null,d.questionId,d.topicId,d.schemaId,d.collectionId,d.viewId,d.directionId,d.preparationFor,d.conversationId,d.replyTo,d.targetId,d.sourceId]
  const known=new Set(refs.map(r=>r.id))
  function add(id){if(id && !known.has(id)){refs.push({id});known.add(id)}}
  for(const id of extra)add(id)
  if(o.type==='conversation')add(d.contextId)
  // Keep the link for erasure, but the owner's saved copy is independent of chat access.
  if(includeOrigin&&o.type==='record')add(d.sourceConversationId)
  if(extensions.includes(o.type)&&Array.isArray(d.dependencies))for(const id of d.dependencies)add(id)
  if(includeMembers)for(const id of d.members??[])add(id)
  return refs
}
export function allowed(t,o,purpose='chat',write=false,seen=new Set()) {
  if (!o || o.deleted || o.local || ['botstate','policy','device','invite','receipt','server'].includes(o.type)) return false
  if (seen.has(o.id)) return true
  seen.add(o.id)
  const policy=t.get('policy')?.data??{}
  if(purpose==='background' && policy.background===false) return false
  if(o.type==='record' && o.data.just) return false
  for (const r of policy.rules??[]) {
    if(r.id && r.id!==o.id || r.type && r.type!==o.type || r.from && o.created<r.from || r.to && o.created>r.to) continue
    if(r.collectionId) {
      const c=t.get(r.collectionId)
      if(c && o.id!==r.collectionId && !matches(o,c)) continue
    }
    if (r.mode!=='read_only'||write) return false
  }
  if(extensions.includes(o.type)&&o.data.dependencies!=null&&
    (!Array.isArray(o.data.dependencies)||!o.data.dependencies.every(isId)))return false
  if(o.type==='entry'){
    const fields=t.referenceFields?t.referenceFields(o):
      t.read('rev/'+o.data.schemaId+'/'+o.data.schemaVersion)?.data.fields?.filter(f=>f.type==='ref').map(f=>f.id)
    if(!fields)return false
    for(const field of fields){
      const ids=[o.data.values?.[field]].flat().filter(Boolean)
      if(ids.some(id=>!allowed(t,t.get(id),purpose,false,seen)))return false
    }
  }
  // The gateway filters each collection member before projection or counting.
  // Explicit provenance still applies even when the source is also a member.
  return references(o,{includeMembers:o.type!=='collection',includeOrigin:false}).every(r=>{
    const source=t.get(r.id)
    return (!r.v || source?.v===r.v) && allowed(t,source,purpose,false,seen)
  })
}
export function validate(t,o,prev,migration=false) {
  const {id,type,data:d}=o
  check(isId(id) && (!prev || prev.type===type),'不能改变资料类型')
  check(d && typeof d==='object' && !Array.isArray(d),'请核对内容')
  check(new TextEncoder().encode(JSON.stringify(d)).length<=12*1024*1024,'单条内容超过 12 MB，请分开保存')
  if(o.deleted) {
    if(extensions.includes(type)) validateExtension(t,{...o,data:prev.data},prev)
    return
  }
  if(type==='policy'||type==='soul') check(id===type,'请使用当前个人空间的设置')
  else check(!['soul','policy'].includes(id),'编号已保留')
  if(type==='soul'&&d.name!=null)check(typeof d.name==='string'&&Array.from(d.name).length<=24&&!/[\r\n\u0000-\u001f]/.test(d.name),'助手名称最多 24 个字，不能换行')
  if(type==='policy') {
    check((d.rules??[]).every(r=>['denied','read_only','no_analysis'].includes(r.mode)) && Array.isArray(d.disabledTools??[]),'请核对访问例外')
  }
  if(type==='record'){
    check(typeof d.text==='string' && (d.text.trim() || d.photo || d.photos?.length || d.files?.length),'还没有写下内容')
    if(d.origin!=null)check(['personal','conversation_distilled','ai_saved','quote'].includes(d.origin),'请核对手记来源')
    if(d.sourceConversationId!=null)check(isId(d.sourceConversationId)&&(!t.get(d.sourceConversationId)||t.get(d.sourceConversationId).type==='conversation'),'请核对来源话题')
    if(d.archived!=null)check(typeof d.archived==='boolean','请核对手记归档状态')
  }
  if(type==='conversation'){
    if(d.status!=null)check(['active','archived'].includes(d.status),'请核对话题状态')
    if(d.pinned!=null)check(typeof d.pinned==='boolean','请核对置顶状态')
    if(d.contextId!=null)check(isId(d.contextId)&&['record','topic'].includes(t.get(d.contextId)?.type),'找不到话题对应的手记或主题')
  }
  if(type==='memory'){
    if(d.tier!==undefined)check(['core','topic','clue'].includes(d.tier),'请核对记忆层级')
    if(d.ownerLocked!==undefined)check(typeof d.ownerLocked==='boolean','请核对记忆锁定状态')
    if(d.topic!=null)check(typeof d.topic==='string','请核对记忆专题')
  }
  if(type==='artifact'&&d.kind==='note_proposal'){
    check(typeof d.text==='string'&&d.text.trim(),'笔记提案需要正文')
    check(['draft','adopted','dismissed'].includes(d.status),'请核对笔记提案状态')
    if(d.origin!=null)check(['conversation_distilled','personal_polish'].includes(d.origin),'请核对笔记提案来源')
    if(d.occurred!=null)check(typeof d.occurred==='string'&&Number.isFinite(Date.parse(d.occurred)),'请核对发生时间')
    check(isId(d.conversationId)&&t.get(d.conversationId)?.type==='conversation'&&isId(d.workId),'请核对笔记提案所属话题和工作')
    check(Array.isArray(d.refs)&&d.refs.every(r=>isId(r?.id)&&Number.isSafeInteger(r.v)&&r.v>0),'请核对笔记提案出处')
  }
  if(type==='conversation' || type==='topic' || type==='direction' || type==='artifact')check(!d.title || typeof d.title==='string','请核对题目')
  if(d.members!=null)check(Array.isArray(d.members)&&d.members.every(isId),'请核对成员')
  if(d.files!=null)check(Array.isArray(d.files)&&d.files.every(f=>typeof f?.url==='string'&&/^data:[a-zA-Z0-9./+_-]*;base64,/.test(f.url)),'请核对附件')
  if(d.text!=null)check(typeof d.text==='string','请核对正文')
  if(d.title!=null)check(typeof d.title==='string','请核对题目')
  if(d.zone!=null)try {new Intl.DateTimeFormat('en',{timeZone:d.zone})} catch {check(false,'请核对时区')}
  check(!d.refs || Array.isArray(d.refs),'请核对出处')
  if(type==='message') {
    check(t.get(d.conversationId)?.type==='conversation','这个话题已不在这里')
    check(['user','assistant'].includes(d.role) && typeof d.text==='string','请核对消息')
  }
  if(type==='action') {
    check(typeof d.title==='string' && d.title.trim(),'请写下事项')
    check(!d.start || Number.isFinite(Date.parse(d.start)),'请核对开始时间')
    check(!d.end || Date.parse(d.start)<Date.parse(d.end),'结束时间需要晚于开始')
    if(d.sourceClause) check(!t.list('action').some(x=>x.id!==id && d.sourceClause===x.data.sourceClause),'这句话已经有安排了','conflict')
  }
  if(type==='relation') {
    check(d.from!==d.to && t.get(d.from) && t.get(d.to) && isId(d.kind),'找不到关联的两页')
    const links=t.list('relation').filter(r=>r.id!==id)
    const key=pairKey(d.from,d.to)
    if(d.kind==='related_to') check(!links.some(r=>r.data.kind===d.kind && pairKey(r.data.from,r.data.to)===key),'这两页已经处理过了','conflict')
    const from=t.get(d.from),to=t.get(d.to)
    const definition=t.get(from.data.schemaId)?.data.relations?.find(r=>r.kind===d.kind)
    if(definition){
      check(!definition.to||to.data.schemaId===definition.to,'关联的类型不匹配')
      if(definition.cardinality==='one')check(!links.some(r=>r.data.status!=='rejected' && r.data.from===d.from && r.data.kind===d.kind),'这一项只能关联一次')
    }
    if(d.kind==='part_of') {
      const reached=new Set([d.to])
      for (const a of reached) {
        check(a!==d.from,'不能循环包含')
        for (const r of links) if(r.data.from===a && r.data.kind==='part_of' && r.data.status!=='rejected') reached.add(r.data.to)
      }
    }
  }
  if(d.refs || o.refs) {
    for(const r of [...(o.refs??[]),...(d.refs??[])]) {
      const s=t.get(r.id)
      check(s && r.id!==id && (!r.v || r.v===s.v),'引用的资料已经变化','conflict')
      if(r.start!=null || r.end!=null) fragment(s.data.text,r)
    }
  }
  validateExtension(t,o,prev,migration)
}
export function timeline(objects,key,from,to,type) {
  const ms=x=>x==null?NaN:Date.parse(x)
  return objects.filter(o=>!type||o.type===type).flatMap(object=>{
    const x=object[key]??object.data[key]
    const at=x?.start??x, end=x?.end??(key==='start'?object.data.end:key==='validFrom'?object.data.validTo:null)??at
    return Number.isFinite(ms(at)) && (!from || ms(end)>=ms(from)) && (!to || ms(at)<ms(to)) ? [{object,at,dimension:key,end}] : []
  }).sort((a,b)=>ms(a.at)-ms(b.at) || a.object.id.localeCompare(b.object.id))
}

// The offline path recognises only explicit instructions. Questions, quotations and wishes stay prose.
function wallClock(instant,tz) {
  const parts=new Intl.DateTimeFormat('sv-SE',{timeZone:tz,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'}).formatToParts(instant)
  const {year,month,day,hour,minute,second}=Object.fromEntries(parts.map(x=>[x.type,x.value]))
  return Date.UTC(+year,+month-1,+day,+hour,+minute,+second)
}
function instantAt(wall,tz) {
  // Resolve the actual offset at the requested wall time, including DST. Skip gaps and overlaps.
  const offsets=new Set([-86400000,0,86400000].map(delta=>wallClock(wall+delta,tz)-wall-delta))
  const valid=[...offsets].map(offset=>wall-offset).filter(ms=>wallClock(ms,tz)===wall)
  return valid.length===1?new Date(valid[0]):null
}
export function explicitSlots(record,clock=new Date()) {
  const d=record.data
  const tz=d.zone??zone()
  if(d.just || d.quote || d.source || d.occurred || d.originalAuthor || d.imported || !d.text) return []
  // A correction elsewhere in the same capture supersedes a seemingly clear first clause.
  if(/取消|算了|撤回|先别|别安排|不要安排|不去了|改天|没定|不确定|开玩笑|举例|例如|假如|待定|不作数|暂不|改期|不开会|不用去|不参加|不见面|更正|说错|作废|先不|打个比方|[“”「」『』]/u.test(d.text))return []
  const slots=[]
  for(const m of d.text.matchAll(/[^。！？!?；;\n]+[。！？!?；;]?/gu)) {
    const s=m[0].trim()
    if(/[“”「」『』'"？?]|不要|不用|可能|如果|也许|想|希望|看看|考虑|或者|打算|据说|听说|取消|算了/.test(s)) continue
    const p=s.match(/^(?:(?:请|帮我|替我|给我|记得|安排|定下|约好|我会|我要|把|在|已约好|定在|留出|登记|加上|日程|[:：，,\s])+)?(今天|明天|后天|下周[一二三四五六日天]|\d{4}-\d\d-\d\d)\s*(早上|上午|下午|晚上|中午)?\s*(\d{1,2}|[一二两三四五六七八九十]{1,3})(?:(?:[:：](\d\d))|[点时](半|一刻|三刻|\d{1,2}分?)?)\s*[，,]?\s*(.+?)[。；;！!]?$/u)
    if(!p || /[吗嘛呢么]|行不行|要不|会不会|可不可以|是不是|不必|不去|不再|不用|别去|别安排|假设|取消|可能|似乎|没定|能否|要不要|似的|改到|改期|提醒我|先别/.test(s)) continue
    const [,day,period,h,minute,cn,title]=p
    if(!title.trim() || /^[不未没否]|不[开做上办走吃来写交还]|是假|可能|大概/.test(title))continue
    if(!/安排|定下|约好|我会|我要|定在|留出|登记|加上|日程|记得/.test(s) && !/^(开会|去|见|上课|出发|参加|面试|交|取|接|还|飞往|给.+打电话)/.test(title))continue
    const digit=c=>'零一二三四五六七八九'.indexOf(c?.replace('两','二'))
    let hour=Number(h)
    if(!Number.isFinite(hour)) hour=h.includes('十')?(h.startsWith('十')?1:digit(h[0]))*10+(h.endsWith('十')?0:digit(h.at(-1))):digit(h)
    const min=Number(minute??({半:30,一刻:15,三刻:45}[cn]??cn?.replace('分','')??0))
    if((period==='中午' && hour>=3 && hour<=10) || (period==='上午' && hour>=12) || (period==='晚上' && hour===12) || h.match(/^[一二两三四五六七八九]{2,}$/))continue
    if(hour>23||hour<0||min>59||(!period&&!minute&&hour<12))continue
    if((['下午','晚上'].includes(period) || period==='中午' && hour<=2) && hour<12) hour+=12
    const date=new Date(wallClock(clock,tz))
    if(day.startsWith('下周')) date.setUTCDate(date.getUTCDate()+7-(date.getUTCDay()+6)%7+'一二三四五六日'.indexOf(day[2].replace('天','日')))
    else if(day.includes('-')) date.setUTCFullYear(+day.slice(0,4),+day.slice(5,7)-1,+day.slice(8))
    else date.setUTCDate(date.getUTCDate()+['今天','明天','后天'].indexOf(day))
    date.setUTCHours(hour,min,0,0)
    const instant=instantAt(+date,tz)
    if(!instant || instant<clock || (day.includes('-') && date.toISOString().slice(0,10)!==day))continue
    const start=Array.from(d.text.slice(0,m.index)).length, end=start+Array.from(m[0]).length
    slots.push({title,start:instant.toISOString(),zone:tz,fixed:true,sourceId:record.id,sourceClause:[record.id,record.v,start,end].join(':')})
  }
  return slots
}
const duration=o=>o.data.end?Date.parse(o.data.end)-Date.parse(o.data.start):30*60000
export function conflicts(a,b) {
  const x=Date.parse(a.start),y=Date.parse(b.start)
  return x < (Date.parse(b.end)||y+60000) && y < (Date.parse(a.end)||x+60000)
}
export function plan(actions,date,clock=new Date()) {
  const begin=new Date(date+'T08:00').getTime()
  let cursor=Math.ceil(Math.max(+clock,begin)/900000)*900000
  const end=new Date(date+'T22:00').getTime()
  const day=actions.filter(o=>!o.data.done && o.data.start && dateKey(new Date(o.data.start))===date)
  const busy=day.filter(o=>o.data.fixed!==false).map(o=>o.data).sort((a,b)=>a.start.localeCompare(b.start))
  const movable=actions.filter(o=>!o.data.done && !o.data.preparationFor && (!o.data.start || day.includes(o) && o.data.fixed===false))
  const result=[]
  for(const a of movable.sort((a,b)=>(a.data.deadline??'z').localeCompare(b.data.deadline??'z'))) {
    let at=cursor
    for (const b of busy) {
      if(at+duration(a)<=Date.parse(b.start))break
      at=Math.max(at,Date.parse(b.end)||Date.parse(b.start)+60000)
    }
    if(at+duration(a)>end || at+duration(a)>Date.parse(a.data.deadline))continue
    cursor=at+duration(a)
    result.push({...ref(a),title:a.data.title,start:new Date(at).toISOString(),end:new Date(cursor).toISOString()})
  }
  return result
}
