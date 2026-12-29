import {ref,fragment,textRange} from '../app/domain.js'
import {original} from '../core/visibility.mjs'
import {results} from './receipts.mjs'

// Private projection. Persist anchors instead of generating another version
// of the owner's words. Classification is a retrieval aid, never authority.
const signals={
  corrections:/更正|改口|改成|改为|改到|换成|换到|说错|撤回|作废|取消|算了|纠正|重新定|\b(?:instead|actually|correction|change to|cancel)\b/iu,
  negatives:/不要|不行|不可|不用|不能|不再|不愿|不去|不想|不接受|不需要|没有同意|先别|禁止|别再|绝不|并非|不是|除外|例外|\b(?:never|don't|no longer|not|avoid|cannot)\b/iu,
  decisions:/我(?:已|已经)?(?:决定|确认|同意|选择|定下|选了)|就这样定|确定用|只用|只接受|按这个安排|\b(?:I (?:decided|chose|confirm)|we agreed)\b/iu,
  goals:/我的目标|我希望|我想要|这次要|请(?:帮我|你|给我|整理|写|生成|做|安排|提交)|目标是|最终要|长期方向|\b(?:my goal|I want|please)\b/iu
}
const max={corrections:6,negatives:6,decisions:5,goals:4}
function anchors(message,work){
  if(!original(message)||message.type!=='message'||message.data.conversationId!==work.data.conversationId)return []
  const text=message.data.text,rows=[]
  for(const [tag,pattern] of Object.entries(signals)){
    const match=pattern.exec(text)
    if(!match&&!(tag==='corrections'&&message.data.mode==='amend'))continue
    const start=Math.max(0,textRange(text.slice(0,match?.index??0)).end-68)
    const {end,text:sample}=textRange(text,start,start+200)
    if(end<=start)continue
    if(tag==='decisions'&&/假如|如果|举例|假设|试写|转述|[“”「」?？]|\b(?:if|suppose|example)\b/iu.test(sample))continue
    rows.push({...ref(message),start,end,tag,workId:work.id,sequence:work.data.sequence})
  }
  return rows
}
function compact(rows){
  const used=new Set(),count={},retained=[]
  for(const r of rows.sort((a,b)=>b.sequence-a.sequence)){
    const k=r.id+'/'+r.tag
    if(used.has(k)||(count[r.tag]??0)>=max[r.tag])continue
    retained.push(r)
    used.add(k)
    count[r.tag]=(count[r.tag]??0)+1
  }
  return retained
}
function messageFor(t,r,conversationId,can){
  const m=t.get(r.id)
  if(m?.type==='message'&&m.v===r.v&&original(m)&&m.data.conversationId===conversationId&&can(m))return m
}

export function previousWork(t,work,openOnly=false){
  const d=work.data
  const works=openOnly&&t.unfinished?t.unfinished():t.list('work')
  return works.filter(w=>w.id!==work.id&&w.data.conversationId===d.conversationId&&
    (!w.data.sequence||!d.sequence||w.data.sequence<d.sequence))
    .sort((a,b)=>(b.data.sequence??0)-(a.data.sequence??0)||b.updated.localeCompare(a.updated)||a.id.localeCompare(b.id))
}

export function indexFor(t,work,prior,earlier,can){
  const previous=prior?.anchors?.filter(r=>messageFor(t,r,work.data.conversationId,can))
  const rows=previous??earlier.flatMap(w=>w.data.kind==='chat'&&can(w)?anchors(t.get(w.data.messageId),w):[])
  const before=work.data.resumeFrom?.priorMessageId
  if(before&&can(t.get(before)))rows.unshift(...anchors(t.get(before),work))
  return compact(rows)
}
export function advance(index,work,message){
  return compact([...anchors(message,work),...index])
}
export function materialize(t,work,index,earlier,can,remember){
  const notes={}
  for(const r of index){
    if(r.id===work.data.messageId||r.sequence>work.data.sequence)continue
    const m=messageFor(t,r,work.data.conversationId,can)
    if(!m)continue
    remember(m)
    const {tag,...anchor}=r
    const group=notes[tag]??=[]
    group.push({...anchor,at:m.created,text:fragment(m.data.text,r)})
  }
  const recent=[]
  for(const w of earlier){
    if(recent.length>=5)break
    if(!w.data.receipts?.length||!can(w))continue
    const items=results(t,w,w.data.receipts.slice(-6),can)
    if(!items.length)continue
    for(const item of items)remember(t.get(item.id))
    recent.push({workId:w.id,status:w.data.status,results:items})
  }
  if(recent.length)notes.receipts=recent
  return Object.keys(notes).length?notes:undefined
}

export function pending(t,earlier,can,remember){
  return earlier.filter(w=>['waiting','paused','failed','reconciling'].includes(w.data.status)&&can(w)).slice(0,8).map(w=>{
    const d=w.data,m=t.get(d.messageId)
    const item={...ref(remember(w)),status:d.status,reason:d.reason,question:d.question?.slice(0,240),
      goal:d.goal,delivery:d.delivery?.kind,missing:d.missing,wakeAt:d.wakeAt,expiresAt:d.expiresAt}
    if(m&&can(m))item.input={...ref(remember(m)),text:m.data.text?.slice(0,180)}
    return item
  })
}
