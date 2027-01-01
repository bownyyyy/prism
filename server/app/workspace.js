import {validate,uuid,now,ref,references,newest,protectedTypes,userTypes,pairKey,memoryTier} from './domain.js'
import {check,isId} from './extensions.js'

export const revKey=o=>'rev/'+o.id+'/'+o.v
export const logKey=e=>'log/'+e.id
// The legacy shared conversation remains a reserved, durable entry point.
export const MAIN_CHAT='prism:main'
export const MAIN_CHAT_TITLE='主对话'
// A user revision can contain both an independently written paragraph and
// unchanged fields inherited from a generated draft. Only keep the former.
function detach(o,missing,inherited) {
  const data={...o.data},next={...o,data}
  if(o.refs)next.refs=o.refs.filter(r=>!missing(r))
  if(data.refs)data.refs=data.refs.filter(r=>!missing(r))
  if(data.members)data.members=data.members.filter(id=>!missing({id}))
  if(missing({id:data.sourceId}))delete data.sourceClause
  for(const k of ['sourceId','sourceConversationId','contextId','topicId','questionId','directionId','preparationFor','replyTo','viewId','targetId']){
    if(missing({id:data[k]}))delete data[k]
  }
  if(inherited)for(const k of ['title','text','exception','reason','slots','photo','photos','files','quote','source']){
    if(data[k]!=null && JSON.stringify(data[k])===JSON.stringify(inherited.data[k]))delete data[k]
  }
  return next
}
export const internal=o=>['botstate','device','invite','server','receipt'].includes(o.type)
export function canUndo(a,get) {
  const o=get(a.targetId,true)
  return !!(a.result==='committed' && o && o.id!==MAIN_CHAT && o.v===a.after && a.operationId && !o.purged && !o.redacted && !a.sourceRemoved &&
    !protectedTypes.includes(o.type) && userTypes.includes(o.type) && !a.compensates)
}

// A transaction overlays immutable rows. The caller durably commits its change set before publishing it.
export class Workspace {
  constructor(rows=new Map()) {
    this.rows=rows
    this.heads=new Map()
    for(const [k,o] of rows) if(k.startsWith('rev/') && (this.heads.get(o.id)?.v??0)<o.v)this.heads.set(o.id,o)
  }
  begin() {return new Transaction(this)}
  apply(tx) {
    for(const k of tx.removed)this.rows.delete(k)
    for(const [k,v] of tx.changed)this.rows.set(k,v)
    for(const [id,o] of tx.heads)this.heads.set(id,o)
  }
}
export class Transaction {
  changed=new Map()
  removed=new Set()
  heads=new Map()
  constructor(base) {this.base=base}
  read(k){return this.removed.has(k)?undefined:this.changed.get(k)??this.base.rows.get(k)}
  set(k,v){this.removed.delete(k);this.changed.set(k,v);return v}
  drop(k){this.changed.delete(k);this.removed.add(k)}
  *entries(prefix) {
    for(const [k,v] of this.base.rows)if(k.startsWith(prefix)&&!this.removed.has(k)&&!this.changed.has(k))yield [k,v]
    for(const [k,v] of this.changed)if(k.startsWith(prefix))yield [k,v]
  }
  get=(id,deleted=false)=>{
    const o=this.heads.get(id)??this.base.heads.get(id)
    if(o && (deleted||!o.deleted))return o
  }
  list=(type)=> {
    const items=[]
    for (const o of this.base.heads.values()) if(!this.heads.has(o.id) && !o.deleted && (!type||type===o.type))items.push(o)
    for (const o of this.heads.values()) if(!o.deleted && (!type||type===o.type))items.push(o)
    return items
  }
  history(id){return Array.from(this.entries('rev/'+id+'/'),([,o])=>o).sort((a,b)=>b.v-a.v)}
  log=(event)=>{
    const e={id:uuid(),at:now(),author:'bot',result:'committed',...event}
    return this.set(logKey(e),e)
  }
  ingest(o) {
    if(this.get(o.id,true)?.purged && !o.purged)return
    this.set(revKey(o),o)
    if((this.get(o.id,true)?.v??0)<=o.v)this.heads.set(o.id,o)
  }
  put=(type,data,id=uuid(),opts={})=>{
    check(id!==MAIN_CHAT,'主对话始终保留，不能改作其他用途','denied')
    const prev=this.get(id,true), v=(prev?.v??0)+1
    check(!prev?.purged,'这份资料已彻底删除','expired')
    check(!prev || prev.type===type,'资料编号已使用','conflict')
    check(opts.expected==null || opts.expected===v-1,'两端都改过这份资料','conflict')
    const at=opts.at??now(), author=opts.author??'system'
    if(type==='memory'&&!opts.deleted&&data&&typeof data==='object'&&!Array.isArray(data)&&data.tier===undefined)
      data={...data,tier:memoryTier(data)}
    const o={id,type,data:opts.deleted?{}:data,v,created:prev?.created??at,updated:at,author,
      ...((opts.local??prev?.local)?{local:true}:{}),...(opts.deleted?{deleted:true}:{}),
      ...(opts.refs?.length && !opts.deleted?{refs:opts.refs}:{})}
    if(userTypes.includes(type))validate(this,o,prev,opts.migration===true&&author==='user')
    if(type==='relation' && !o.deleted && data.kind==='related_to') {
      const pair='reject/'+pairKey(data.from,data.to)
      if(data.status==='rejected')this.set(pair,true)
      else check(!this.read(pair),'这两页已经标为无关','denied')
    }
    this.ingest(o)
    const operationId=opts.operationId??uuid()
    if(!internal(o))this.log({id:operationId,at,author,operationId,
      operation:opts.compensates?'undo':opts.deleted?'remove':prev?'update':'create',
      targetId:id,type,before:v-1,after:v,trigger:opts.trigger??author,
      workId:opts.workId,runId:opts.runId,compensates:opts.compensates,basis:opts.basis})
    return o
  }
  // Keep the non-content fence even when an old client presents an entire pre-deletion revision.
  purge(id,stamp=now(),provided,knownKeys) {
    check(id!==MAIN_CHAT,'主对话始终保留','denied')
    const o=this.get(id,true)
    const tomb=provided??{id,type:o?.type??'record',v:(o?.v??0)+1,deleted:true,purged:true,data:{},updated:stamp,created:stamp,author:'user'}
    if(knownKeys){
      for(const k of knownKeys)this.drop(k)
    }else{
      for(const [k] of this.entries('rev/'+id+'/'))this.drop(k)
      for(const [k,e] of this.entries('log/'))if(e.targetId===id || e.refs?.some(r=>r.id===id))this.drop(k)
    }
    this.heads.set(id,tomb);this.set(revKey(tomb),tomb)
    this.set('purge/'+id,tomb)
    return tomb
  }
  cascade(root) {
    check(root!==MAIN_CHAT,'主对话始终保留','denied')
    const ids=new Set([root]), blocked=new Set(), related=new Map()
    const revs=Array.from(this.entries('rev/'),([,o])=>o).filter(o=>o.id!==root&&!o.deleted)
    const missing=r=>ids.has(r.id)||blocked.has(revKey(r))
    // Track pinned and live references separately. Newer, unrelated revisions
    // must continue to sync even if this client has only seen an older summary.
    for(const o of revs)for(const r of references(o)){
      if(!related.has(r.id))related.set(r.id,[])
      related.get(r.id).push({r,o})
    }
    const queue=[root]
    const removed=this.get(root,true)
    if(removed?.type==='conversation'||removed?.type==='message'){
      const messages=removed.type==='message'?[removed]:revs.filter(o=>o.data.conversationId===root&&o.type==='message')
      for(const o of messages){
        for(const r of references(o))if(this.get(r.id)?.type==='attachment' &&
          (related.get(r.id)??[]).every(({o:x})=>x.data.conversationId===root||x.author!=='user')){
          ids.add(r.id);queue.push(r.id)
          for(const old of this.history(r.id))blocked.add(revKey(old))
        }
      }
    }
    for(const id of queue)for(const {o,r} of related.get(id)??[]){
      if(!missing(r)||blocked.has(revKey(o)))continue
      const derived=o.author!=='user' || ['relation','work','botstate'].includes(o.type) || (o.type==='message' && o.data.conversationId===root) ||
        (o.type==='artifact'&&o.data.kind==='note_proposal'&&o.data.conversationId===root) ||
        (o.type==='action' && o.data.sourceClause && !o.data.manual)
      if(!derived)continue
      blocked.add(revKey(o))
      if(this.get(o.id,true)?.v===o.v)ids.add(o.id)
      queue.push(o.id)
    }
    const inherited=new Map()
    for(const o of revs.sort((a,b)=>a.v-b.v)){
      if(blocked.has(revKey(o))){
        // A non-content marker is delivered under the original revision key.
        // It cannot act as a permanent ID fence against an independent edit.
        this.ingest({id:o.id,type:o.type,v:o.v,created:o.created,updated:o.updated,
          author:o.author,deleted:true,redacted:true,data:{},...(o.local?{local:true}:{})})
        if(o.author==='bot')inherited.set(o.id,o)
        if(o.type==='botstate'&&o.data.key?.startsWith('run/'))this.drop('search/'+o.data.key.slice(4))
      }else if(o.author==='user' && (inherited.has(o.id)||references(o).some(missing))){
        this.ingest(detach(o,missing,inherited.get(o.id)))
      }
    }
    for(const [k,e] of this.entries('log/')){
      if(ids.has(e.targetId)||e.refs?.some(missing)||blocked.has(revKey({id:e.targetId,v:e.after})))this.drop(k)
      else if(blocked.has(revKey({id:e.targetId,v:e.before})))this.set(k,{...e,sourceRemoved:true})
    }
    this.purge(root)
    return ids
  }
}

export function ownerChange(t,c,deviceId,adoption) {
  const {id,type,expected,operationId,compensates}=c
  check(isId(id)&&isId(operationId)&&Number.isInteger(expected)&&expected>=0,'请核对操作编号')
  check(!id.startsWith('prism:skill:'),'内置技能只读，请使用新的个人技能编号','denied')
  const prev=t.get(id,true)
  check(userTypes.includes(type),'这项操作需要服务端处理','denied')
  check(!prev || !!prev.local===!!c.local,'不能更换资料保存位置')
  if(type==='message'){
    check(!prev && c.data.role==='user' && !c.deleted,'不能改写已发出的消息')
    if(c.data.conversationId===MAIN_CHAT && !t.get(MAIN_CHAT,true)){
      // Materialise inside the message transaction, never as a competing
      // create command. The server's first revision supersedes offline shells.
      const at=c.at??now()
      t.ingest({id:MAIN_CHAT,type:'conversation',v:1,author:'system',created:at,updated:at,
        data:{title:MAIN_CHAT_TITLE}})
    }
  }
  if(type==='reminder')check(c.data.deviceId===deviceId && (!prev||prev.data.deviceId===deviceId),'只能由负责提醒的设备修改')
  if(compensates) {
    const original=t.read('log/'+compensates)
    check(original?.targetId===id && canUndo(original,t.get),'原有内容已变化，不能直接撤销','conflict')
  }
  let data=c.data,refs=c.refs
  if(!c.deleted&&type==='memory'&&data&&typeof data==='object'&&!Array.isArray(data)){
    if(prev&&!Object.hasOwn(data,'text'))data={...prev.data,...data}
    if(data.ownerLocked===undefined){
      if(!prev||data.text!==prev.data.text)data={...data,ownerLocked:true}
      else if(prev.data.ownerLocked!==undefined)data={...data,ownerLocked:prev.data.ownerLocked}
    }
  }
  if(!c.deleted&&type==='artifact'&&['note_proposal','plan'].includes(prev?.data.kind)&&data?.status){
    data={...prev.data,...data,kind:prev.data.kind,conversationId:prev.data.conversationId,workId:prev.data.workId}
    if(['plan','note_proposal'].includes(prev.data.kind))refs??=prev.refs
  }
  if(!c.deleted&&type==='artifact'&&data?.kind==='plan'){
    // The service supplies the verified batch separately from the client
    // patch. A later status edit cannot replace a receipt with arbitrary IDs.
    data={...data}
    delete data.adoption
    if(data.status==='adopted'&&prev?.data.kind==='plan'){
      const receipt=prev.data.status==='adopted'?prev.data.adoption:adoption
      if(receipt)data.adoption=receipt
    }
  }
  const o=t.put(type,data,id,{expected,operationId,compensates,deleted:c.deleted,author:'user',local:c.local,
    refs,at:c.at,basis:'owner',migration:c.migration})
  return o
}
export function visibleToOwner(t,o,path=new Set()) {
  if(!o||o.deleted||internal(o))return false
  if(path.has(o.id))return true
  path.add(o.id)
  if(o.type==='relation' && o.data.status==='rejected')return true
  if(o.type==='message' && o.author==='bot')return references(o).every(r=>!!t.get(r.id))
  if(o.author!=='bot' && o.type!=='relation')return true
  return [...(o.refs??[]),...(o.data.refs??[])].every(r=>{
    const s=t.get(r.id)
    return s && (!r.v || r.v===s.v) && visibleToOwner(t,s,path)
  })
}

