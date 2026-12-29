import {ref,uuid,memoryTier,textRange,fragment} from '../app/domain.js'
import {check} from '../app/extensions.js'
import {allowed,independent,original,rejected,externalMaterial} from '../core/visibility.mjs'
import {resurrects,sensitive,transientCore} from '../core/memory.mjs'
import {state,setState} from './receipts.mjs'

const cursorKey='tidy/reflection_cursor'
const stamp=o=>o.id+'/'+o.v
const batchSize=120,nightlyLimit=6
const cursorTime=previous=>{
  const cursor=previous?.reflectionCursor??previous?.cursor
  return typeof cursor==='number'?cursor:Date.parse(cursor)||0
}

// Only first-party text goes into the tool-free pass. Never project media,
// quoted pages, tool output or answers from a tainted run into the corpus.
export function trustedText(t,o){
  if([o.data.title,o.data.text].some(sensitive))return false
  const sources=new Set([o])
  for(const source of sources){
    const d=source.data
    if(d.just||d.archived||externalMaterial(source)||t.get(d.workId)?.data.untrusted)return false
    for(const r of [...d.refs??[],...source.refs??[]]){
      const s=t.get(r.id)
      if(!s)return false
      sources.add(s)
    }
  }
  return true
}

function* sinceCursor(t,can,now,previous){
  const since=cursorTime(previous)
  const seen=new Set(previous?.seen)
  const pool=[...t.list('message'),...t.list('record')].filter(o=>{
    const at=Date.parse(o.updated)
    return at<=now&&(at>since||at===since&&previous?.seen&&!seen.has(stamp(o)))&&
      (o.type==='message'||!o.data.origin||o.data.origin==='personal')&&original(o)&&o.data.text?.trim()
  }).sort((a,b)=>Date.parse(a.updated)-Date.parse(b.updated)||a.id.localeCompare(b.id))
  for(const o of pool)if(can(o)&&trustedText(t,o)&&independent(t,ref(o)))yield o
}

export function hasReflection(t,can,now){
  return !sinceCursor(t,can,now,state(t,cursorKey)?.data).next().done
}

export function reflectionInput(t,can,now,remember){
  const previous=state(t,cursorKey)?.data
  const owners=[]
  for(const o of sinceCursor(t,can,now,previous)){
    owners.push(o)
    if(owners.length===batchSize)break
  }
  const messages=new Map(owners.filter(o=>o.type==='message').map(o=>[o.id,o]))
  const replies=new Map()
  if(messages.size)for(const o of t.list('message')){
    const d=o.data,owner=messages.get(d.replyTo)
    if(!owner||o.author!=='bot'||d.role!=='assistant'||owner.data.conversationId!==d.conversationId||
      !d.text||!can(o)||!trustedText(t,o))continue
    if(!replies.has(owner.id)||o.updated>replies.get(owner.id).updated)replies.set(owner.id,o)
  }
  const corpus=owners.map(o=>{
    const reply=replies.get(o.id)
    return {...ref(remember(o)),type:o.type,role:o.data.role,at:o.updated,title:o.data.title,
      text:textRange(o.data.text,0,4000).text,
      reply:reply&&{...ref(remember(reply)),role:'assistant',contextOnly:true,text:textRange(reply.data.text,0,600).text}}
  })
  // Commit only the snapshot that was actually offered. Tied timestamps may
  // straddle a batch boundary or an arrival while the model is running.
  const boundary=Math.max(cursorTime(previous),owners.length===batchSize?Date.parse(owners.at(-1).updated):now)
  const seen=cursorTime(previous)===boundary?[...previous?.seen??[]]:[]
  for(const o of owners)if(Date.parse(o.updated)===boundary)seen.push(stamp(o))
  return {corpus,reflection:{sources:owners.map(ref),reflectionCursor:new Date(boundary).toISOString(),seen}}
}

function addition(t,item,known,now){
  if(typeof item?.title!=='string'||!item.title.trim()||typeof item.text!=='string'||!item.text.trim()||
    ![undefined,'core','topic'].includes(item.tier)||item.topic!==undefined&&typeof item.topic!=='string'||
    !Array.isArray(item.refs)||!item.refs.length||item.refs.length>128||
    [item.title,item.text,item.topic].some(sensitive)||transientCore(item))return
  const refs=[],basis=new Map(),ownerTexts=[]
  for(const r of item.refs){
    if(!r||!known.has(r.id)||known.get(r.id)!==r.v||!independent(t,r))return
    const o=t.get(r.id)
    if(!allowed(t,o,'background')||!trustedText(t,o))return
    const {id,v,start,end}=r
    refs.push(start==null&&end==null?{id,v}:{id,v,start,end})
    basis.set(id,{id,v,author:o.author,role:o.data.role})
    ownerTexts.push({at:Date.parse(o.updated),text:fragment(o.data.text,r)})
  }
  if(rejected(t,refs)||resurrects(t,item.text,now,ownerTexts))return
  const {title,text,tier='core',topic}=item
  return {title,text,tier,topic,status:'active',refs,evidence:{basis:[...basis.values()],context:[]}}
}

export function applyReflection(t,run,text,now,hash){
  const result=JSON.parse(text)
  const legacy=Array.isArray(result)
  const {additions=[],ops=[]}=legacy?{ops:result}:result??{}
  check(result&&typeof result==='object'&&Array.isArray(additions)&&Array.isArray(ops)&&
    (legacy||Object.keys(result).every(k=>k==='ops'||k==='additions')),'记忆整理格式不符')
  if(run.untrusted||t.get('policy')?.data.disabledTools?.includes('apply_change'))return []
  const {sources,reflectionCursor,seen}=run.input.reflection
  const known=new Map(sources.map(r=>[r.id,r.v]))
  const snapshot=run.refs.map(r=>t.get(r.id)).filter(o=>o.type==='memory'&&o.author==='bot'&&!o.data.ownerLocked)
  const anchors=new Map(snapshot.map(o=>[o.id,o])),receipts=[]
  // A delayed run and tonight's scheduled run share the same write budget.
  const day=new Date(now).toISOString().slice(0,10)
  const previous=state(t,cursorKey)?.data
  let added=previous?.day===day?previous.added??0:0
  const options={author:'bot',workId:run.workId,runId:run.id,trigger:'tidy',at:new Date(now).toISOString()}
  const existing=new Set(t.list('memory').filter(o=>o.data.enabled!==false&&[undefined,'active','topic'].includes(o.data.status))
    .map(o=>o.data.text?.trim()))
  for(const item of additions){
    if(added>=nightlyLimit)break
    const data=addition(t,item,known,now)
    if(!data||existing.has(data.text.trim()))continue
    const id=uuid(),operationId='tidy:'+hash([run.workId,'add',data])
    if(!allowed(t,{id,type:'memory',author:'bot',created:options.at,data},'background',true))continue
    t.put('memory',data,id,{...options,expected:0,operationId,refs:data.refs,basis:'owner'})
    receipts.push(operationId)
    existing.add(data.text.trim())
    added++
  }
  const limit=Math.max(1,Math.floor(snapshot.length*.2))
  let archived=0
  const kept=new Set()
  const current=id=>{
    const o=anchors.get(id)
    return o&&t.get(id)?.v===o.v&&!o.data.ownerLocked&&allowed(t,o,'background',true)&&o
  }
  for(const c of ops){
    const m=current(c?.id)
    if(!m)continue
    const data={...m.data}
    if(c.op==='retire'||c.op==='merge'){
      if(archived>=limit||kept.has(c.id))continue
      if(c.op==='merge'){
        if(c.keep===c.id||!current(c.keep))continue
        kept.add(c.keep)
      }
      data.status='archived'
      archived++
    }else if(c.op==='demote'){
      if(!legacy&&memoryTier(data)!=='core'||typeof c.topic!=='string'||!c.topic.trim()||sensitive(c.topic))continue
      data.status='topic'
      data.tier='topic'
      data.topic=c.topic.slice(0,64)
    }else if(c.op==='promote'&&memoryTier(data)==='topic'){
      data.status='active'
      data.tier='core'
      if(transientCore(data))continue
    }else continue
    const operationId='tidy:'+hash([run.workId,m.id,m.v])
    t.put('memory',data,m.id,{...options,expected:m.v,refs:m.refs,operationId})
    receipts.push(operationId)
  }
  setState(t,cursorKey,{reflectionCursor,seen,day,added})
  return receipts
}
