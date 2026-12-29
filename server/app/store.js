import {migrationPlan,migrationBatch} from './migration.js'
import {native,call} from './native.js'
import {now,uuid,newest,explicitSlots,plan,timeline,conflicts,zone,references,ref,dateKey} from './domain.js'
import {queryCollection,check} from './extensions.js'
import {Workspace,ownerChange,visibleToOwner,canUndo,revKey,MAIN_CHAT} from './workspace.js'
import {recoveryKey,workState} from './work-ui.js'

async function storage(){
  if(native)return {load:()=>call('load'),write:d=>call('commit',d)}
  const db=await new Promise((resolve,reject)=>{
    const req=indexedDB.open('prism-personal-1',1)
    req.onupgradeneeded=()=>req.result.createObjectStore('vault')
    req.onsuccess=()=>resolve(req.result)
    req.onerror=()=>reject(req.error)
  })
  return {
    load:()=>new Promise((resolve,reject)=>{
      const tx=db.transaction('vault'),s=tx.objectStore('vault'),keys=s.getAllKeys(),values=s.getAll()
      tx.oncomplete=()=>resolve(Object.fromEntries(keys.result.map((k,i)=>[k,values.result[i]])))
      tx.onabort=()=>reject(tx.error)
    }),
    write:({put,remove})=>new Promise((resolve,reject)=>{
      const tx=db.transaction('vault','readwrite'),s=tx.objectStore('vault')
      for(const k of remove)s.delete(k)
      for(const [k,v] of Object.entries(put))s.put(v,k)
      tx.oncomplete=resolve
      tx.onabort=()=>reject(tx.error)
    })
  }
}
const clean=x=>JSON.parse(JSON.stringify(x))
const order=([,a],[,b])=>a.order-b.order
function* selectedRows(t,prefix){
  const keys=t.base.fastKeys?.get(prefix)
  if(!keys)return yield* t.entries(prefix)
  for(const k of keys)if(!t.removed.has(k)&&!t.changed.has(k))yield [k,t.base.rows.get(k)]
  for(const [k,v] of t.changed)if(k.startsWith(prefix))yield [k,v]
}
function pending(t){return Array.from(selectedRows(t,'pending/')).sort(order)}
// A newly paired desktop may receive years of deletions in one pass.
// Independent notes can share one history scan. Anything referenced by
// another revision still takes the full dependency-aware cascade.
function installPurges(t,markers){
  const fresh=markers.filter(o=>!t.read('purge/'+o.id))
  const erased=new Set(),simple=new Map()
  if(fresh.length>1){
    for(const o of fresh)if(o.type==='record'&&(t.get(o.id,true)?.type??'record')==='record')simple.set(o.id,[])
    if(simple.size){
      for(const [k,o] of t.entries('rev/')){
        simple.get(o.id)?.push(k)
        if(!o.deleted)for(const r of references(o))simple.delete(r.id)
      }
      for(const [k,e] of t.entries('log/')){
        simple.get(e.targetId)?.push(k)
        for(const r of e.refs??[])simple.get(r.id)?.push(k)
      }
    }
  }
  for(const tomb of fresh){
    if(simple.has(tomb.id))erased.add(tomb.id)
    else for(const id of t.cascade(tomb.id))erased.add(id)
    t.purge(tomb.id,tomb.updated,tomb,simple.get(tomb.id))
  }
  return erased
}
function erasedDraft(k,ids){
  const work=/^work:(.+):\d+:(?:reply|amend)$/.exec(k)
  if(work)return ids.has(work[1])
  if(['record:new','record:new:local','chat:new','chat:'+MAIN_CHAT].includes(k))return false
  for(const chat of [MAIN_CHAT,'new']){
    const prefix='chat:'+chat+':'
    if(k.startsWith(prefix))return ids.has(k.slice(prefix.length))
  }
  for(const prefix of ['work-recovery:','page-chat:','record:in:','record:','chat:']){
    if(!k.startsWith(prefix))continue
    const id=k.slice(prefix.length)
    if(ids.has(id))return true
    if(prefix==='record:'&&id.endsWith(':local')&&ids.has(id.slice(0,-6)))return true
    if(prefix==='chat:')for(let i=id.indexOf(':');i!==-1;i=id.indexOf(':',i+1))
      if(ids.has(id.slice(0,i))||ids.has(id.slice(i+1)))return true
  }
  return false
}
export class Store {
  // A desktop process can supply system services without a browser global.
  #device
  constructor(device=native?call:null){this.#device=device}
  #db=new Workspace()
  #types=new Map()
  #chats=new Map()
  #workLog=new Map()
  #lastModel
  #indexHead(o){
    if(!this.#types.has(o.type))this.#types.set(o.type,new Set())
    const ids=this.#types.get(o.type)
    if(o.deleted)ids.delete(o.id)
    else ids.add(o.id)
    if(o.type==='message'||o.type==='artifact'){
      const chat=o.data.conversationId
      if(!this.#chats.has(chat))this.#chats.set(chat,new Set())
      this.#chats.get(chat).add(o.id)
    }
  }
  #indexRow(k,v){
    for(const [prefix,ids] of this.#db.fastKeys)if(k.startsWith(prefix)){
      if(v)ids.add(k)
      else ids.delete(k)
    }
    if(!k.startsWith('log/'))return
    if(v?.workId){
      if(!this.#workLog.has(v.workId))this.#workLog.set(v.workId,new Set())
      this.#workLog.get(v.workId).add(k)
    }
    if(v?.operation==='codex.finish'&&v.usage?.model&&(!this.#lastModel||v.at>=this.#lastModel.at))this.#lastModel=v
    if(!v&&this.#lastModel&&k==='log/'+this.#lastModel.id)this.#lastModel=null
  }
  get lastModel(){return this.#lastModel}
  #disk
  #lock=Promise.resolve()
  #subscribers=new Set()
  #syncing
  #stream
  #timer
  #streamRuns=new Map()
  #blocked=new Set()
  #blockAll=false
  #error=''
  #stopped=false
  #online=false
  #bot=false
  #semantic
  #searchVersion=0
  #searchResults=new Map()
  streams=Object.create(null)
  get #auth(){return this.#db.rows.get('auth')}
  get status(){
    const t=this.#db.begin()
    return {paired:!!this.#auth,url:this.#auth?.url,connected:this.#online,deviceId:this.#auth?.id??t.read('device'),
      bot:this.#bot,semantic:this.#semantic,error:this.#error,pending:pending(t).length,conflicts:Array.from(selectedRows(t,'conflict/'),([,x])=>x)}
  }
  subscribe(fn){this.#subscribers.add(fn);return ()=>this.#subscribers.delete(fn)}
  #notify(stream){for(const fn of this.#subscribers)try{fn(stream)}catch(e){console.error(e)}}
  async init(disk,{deferReceipts=false}={}){
    this.#disk=disk??await storage()
    const saved=await this.#disk.load()
    this.#db=new Workspace(saved instanceof Map?saved:new Map(Object.entries(saved)))
    this.#searchVersion++;this.#searchResults.clear()
    this.#types.clear();this.#workLog.clear();this.#chats.clear();this.#lastModel=null
    this.#db.fastKeys=new Map([['pending/',new Set()],['conflict/',new Set()],['draft/work:',new Set()]])
    for(const o of this.#db.heads.values())this.#indexHead(o)
    for(const [k,v] of this.#db.rows)this.#indexRow(k,v)
    this.#blocked=new Set(this.pendingControls().keys())
    this.#blockAll=this.nonSyncedPolicy()
    if(!this.#db.rows.has('device'))await this.#write(t=>t.set('device',uuid()))
    if(this.#device) {
      const receipts=this.#receipts().catch(()=>{})
      if(!deferReceipts)await receipts
      this.#widget()
      if(typeof window!=='undefined')window.addEventListener('focus',()=>this.focus())
    }
    if(typeof window!=='undefined')window.addEventListener('online',()=>this.#kick())
    if(this.#auth)this.#start()
    return this
  }
  #write(fn,notify=true){
    const op=this.#lock.then(async()=>{
      const t=this.#db.begin()
      const result=fn(t)
      if(t.changed.size || t.removed.size) {
        await this.#disk.write({put:Object.fromEntries(t.changed),remove:[...t.removed]})
        this.#db.apply(t)
        if(t.changed.has('auth')||[...t.heads.values()].some(o=>o.deleted||o.redacted||
            ['policy','collection','schema','relation','memory'].includes(o.type)||o.type==='record'&&o.v>1)){
          this.#searchVersion++
          this.#searchResults.clear()
        }
        for(const o of t.heads.values())this.#indexHead(o)
        for(const k of t.removed)this.#indexRow(k)
        for(const [k,v] of t.changed)this.#indexRow(k,v)
        if(notify){
          for(const [k,v] of t.changed)if(k.startsWith('pending/')){
            if(v.command.purge||v.command.changes?.some(c=>c.type==='policy'||c.type==='soul'))this.#streamRuns.clear()
            for(const c of v.command.changes??[])if(c.type==='control'){
              for(const [run,p] of this.#streamRuns)if(p.work===c.data.workId)this.#streamRuns.delete(run)
            }
          }
          this.#blocked=new Set(this.pendingControls().keys())
          this.#blockAll=this.nonSyncedPolicy()
          this.#preview()
        }
        if(notify)this.#notify()
        if(this.#device && [...t.heads.values()].some(o=>['action','direction'].includes(o.type)))this.#widget()
      }
      return result
    })
    this.#lock=op.catch(()=>{})
    return op
  }
  get(id){const t=this.#db.begin(),o=t.get(id);if(visibleToOwner(t,o))return o}
  list(type){
    const t=this.#db.begin()
    const items=type?Array.from(this.#types.get(type)??[],id=>t.get(id)):t.list()
    return items.filter(o=>visibleToOwner(t,o)).sort(newest)
  }
  transcript(conversationId){
    const t=this.#db.begin()
    // Preserve insertion order for equal timestamps instead of sorting by a random UUID.
    return Array.from(this.#chats.get(conversationId)??[],id=>t.get(id)).filter(o=>o&&o.data.conversationId===conversationId&&visibleToOwner(t,o))
      .sort((a,b)=>a.created.localeCompare(b.created))
  }
  history(id){return this.#db.begin().history(id).filter(o=>!o.purged)}
  activities(workId){
    const t=this.#db.begin()
    const items=workId?Array.from(this.#workLog.get(workId)??[],k=>t.read(k)).filter(e=>e?.workId===workId):Array.from(t.entries('log/'),([,e])=>e)
    return items.map(a=>({...a,undoable:canUndo(a,t.get)})).sort((a,b)=>b.at.localeCompare(a.at))
  }
  draft(k){return this.#db.rows.get('draft/'+k)}
  olderWorkDrafts(w){
    const prefix='draft/work:'+w.id+':',items=[]
    for(const [key,draft] of selectedRows(this.#db.begin(),'draft/work:')){
      if(!key.startsWith(prefix)||!draft?.text)continue
      const [version,action]=key.slice(prefix.length).split(':')
      if(!['amend','reply'].includes(action)||Number(version)>=w.v)continue
      items.push({key:key.slice(6),v:Number(version),action,text:draft.text})
    }
    return items.sort((a,b)=>b.v-a.v)
  }
  pendingControls(){
    const result=new Map()
    for(const [,q] of pending(this.#db.begin()))for(const c of q.command.changes??[])
      if(c.type==='control')result.set(c.data.workId,c.data.action)
    return result
  }
  setDraft(k,x){return this.#write(t=>{
    if(x==null)return t.drop('draft/'+k)
    const work=/^work:(.+):\d+:(?:reply|amend)$/.exec(k)
    if(work&&t.get(work[1])?.type!=='work')return
    return t.set('draft/'+k,clean(x))
  },false)}
  focus(){if(this.#device){this.#widget();this.#receipts().catch(()=>{})}}
  flush(){return this.#lock}
  export(){return {version:1,created:now(),revisions:Array.from(this.#db.begin().entries('rev/'),([,o])=>o),activities:this.activities()}}
  query(id){return queryCollection(this.list(),this.get(id))}
  timeline(key,from,to,type){return timeline(this.list(type),key,from,to,type)}
  plan(day){return plan(this.list('action'),day)}
  async adopt(slots,artifactId,expectedArtifactVersion) {
    const occupied=this.list('action').filter(o=>!o.data.done && !slots.some(s=>s.id===o.id)).map(o=>o.data)
    const batch=slots.map(s=>{
      const o=this.get(s.id)
      check(!s.id || (o?.type==='action' && s.v===o.v),'日程已经变化，请重新试排')
      check(s.start && !occupied.some(x=>conflicts(s,x)),'时间有重叠，请换个时间')
      occupied.push(s)
      return {type:'action',id:s.id,expected:s.v??0,data:{...o?.data,title:s.title,start:s.start,end:s.end,zone:zone(),fixed:false}}
    })
    if(artifactId) {
      const a=this.get(artifactId)
      check(a?.type==='artifact' && (expectedArtifactVersion==null || a.v===expectedArtifactVersion) && a.data.status!=='adopted','这份草案已处理')
      batch.push({type:'artifact',id:a.id,expected:a.v,data:{...a.data,slots,status:'adopted'}})
    }
    return this.batch(batch,{adopt:true})
  }
  async save(type,data,id,options={}){return (await this.batch([{type,data,id,...options}]))[0]}
  #enqueue(t,command) {
    const order=(t.read('counter')??0)+1
    t.set('counter',order)
    t.set('pending/'+command.id,{order,command})
  }
  async batch(input,flags={}){
    const changes=clean(input)
    const saved=await this.#write(t=>{
      const out=[],remote=[]
      for(const item of changes) {
        const {type,data}=item,id=item.id??uuid(),prev=t.get(id,true)
        const local=prev?.local??item.local??false
        check(!t.read('conflict/'+id) || flags.resolve===id,'请先处理两端不同的内容')
        if(flags.resolve===id)t.drop('conflict/'+id)
        const c={id,type,data,expected:item.expected??prev?.v??0,operationId:uuid(),at:now(),
          local,deleted:!!item.deleted,refs:item.refs,compensates:item.compensates,migration:item.migration}
        if(type==='control'){
          const w=t.get(data.workId)
          check(w?.type==='work'&&w.v===data.expected,'工作已变化，请重新打开')
          check(!this.pendingControls().has(w.id)&&!remote.some(r=>r.type==='control'&&r.data.workId===w.id),'操作正在同步')
          check(workState(w).actions.includes(data.action),'这项操作已不可用')
          if(['reply','amend'].includes(data.action))check(data.text?.trim(),'请先输入内容')
          // Only an explicit dismissal clears an earlier unsent answer.
          if(!t.read('draft/'+recoveryKey(w.id))?.text)t.drop('draft/'+recoveryKey(w.id))
          remote.push(c);out.push(c);continue
        }
        if(type==='record'||type==='message'){data.zone??=zone();data.expressed??=c.at}
        if(type==='action') {
          if(data.done && !data.completed)data.completed=c.at
          if(!data.done)delete data.completed
          if(prev)data.manual=true
        }
        const o=ownerChange(t,c,this.status.deviceId)
        if(!local){
          check(references(o).every(r=>!t.get(r.id,true)?.local),'仅本机的资料不能发送，请先移除引用')
          remote.push(c)
        }
        out.push(o)
        if(type==='record'&&!prev && !item.deleted)for(const slot of explicitSlots(o))changes.push({type:'action',local,data:slot})
      }
      if(remote.length){
        check(remote.length<=128,'这批内容过多，请分批保存')
        const command=clean({id:uuid(),changes:remote,adopt:flags.adopt})
        check(new TextEncoder().encode(JSON.stringify(command)).length<31*1024*1024,'这批内容过大，请分批保存')
        this.#enqueue(t,command)
      }
      if(flags.consumeDraft && out.length)t.drop('draft/'+flags.consumeDraft)
      return out
    })
    this.#kick()
    return saved
  }
  remove(id){
    const o=this.get(id)
    check(o,'这份资料已不在这里')
    return this.batch([{type:o.type,id,data:o.data,deleted:true,expected:o.v}])
  }
  async undo(operationId) {
    const a=this.activities().find(x=>x.operationId===operationId)
    check(a?.undoable,'后来有过修改，原来的内容还在历史里')
    const before=this.#db.rows.get('rev/'+a.targetId+'/'+a.before)
    return this.batch([{type:a.type,id:a.targetId,expected:a.after,deleted:!before||before.deleted,
      data:before?.data??{},refs:before?.refs,compensates:operationId}])
  }
  previewMigration(schemaId,fields,mapping={}){
    const {target,candidates,same,...summary}=migrationPlan(this.#db.begin(),schemaId,fields,mapping)
    return summary
  }
  async migrate(preview) {
    const {items,result}=migrationBatch(this.#db.begin(),preview)
    if(items.length)await this.batch(items)
    return result
  }
  async undoWork(workId) {
    const candidates=this.activities().filter(x=>x.workId===workId && x.author==='bot' && x.targetId && x.after && x.operationId && !['message','work'].includes(x.type))
    const batch=[]
    for(const e of candidates)if(e.undoable){
      const old=this.#db.rows.get('rev/'+e.targetId+'/'+e.before)
      batch.push({type:e.type,id:e.targetId,expected:e.after,data:old?.data??{},deleted:!old||old.deleted,refs:old?.refs,compensates:e.operationId})
    }
    if(batch.length)await this.batch(batch)
    return {undone:batch.length,skipped:candidates.length-batch.length}
  }
  async invoke(id,args) {
    const ext=this.get(id)
    check(ext && ['plugin','tool'].includes(ext.type),'请先选择计算扩展')
    await this.sync()
    check(!this.status.conflicts.some(c=>c.id===id),'计算扩展没有通过服务器检查，请先核对定义')
    const result=await this.#api('compute',{id,version:ext.v,args})
    await this.sync()
    return result.value
  }
  rollback(id,v){
    const old=this.history(id).find(o=>o.v===v&&!o.deleted)
    check(old,'找不到这一版')
    return this.save(old.type,old.data,id,{expected:this.get(id)?.v,refs:old.refs,migration:old.type==='schema'})
  }
  #erase(t,ids){
    for(const [key,{command,order}] of pending(t)) {
      if(!command.changes)continue
      const changes=[]
      let altered=false
      for(const c of command.changes) {
        if(ids.has(c.id)||ids.has(c.data?.workId)){altered=true;continue}
        const rev=t.read('rev/'+c.id+'/'+(c.expected+1))
        if(rev?.redacted || rev?.purged){altered=true;continue}
        if(rev && !rev.deleted && (references(c).some(r=>ids.has(r.id)) || t.changed.has(revKey(rev)))){
          // Preserve the independently authored fields that survive detachment in the same transaction.
          changes.push({...c,data:rev.data,refs:rev.refs})
          altered=true
        }else changes.push(c)
      }
      if(altered){
        t.drop(key)
        if(changes.length){
          const next={...command,id:uuid(),changes}
          t.set('pending/'+next.id,{order,command:next})
        }
      }
    }
    for(const id of ids)if(t.read('conflict/'+id))t.drop('conflict/'+id)
    for(const [k,draft] of t.entries('draft/')) {
      if(erasedDraft(k.slice(6),ids))t.drop(k)
      else if(ids.has(draft?.file?.ref?.id)||ids.has(draft?.replyTo)||ids.has(draft?.source?.id)){
        const next={...draft}
        if(ids.has(next.file?.ref?.id))delete next.file
        if(ids.has(next.replyTo))delete next.replyTo
        if(ids.has(next.source?.id))delete next.source
        t.set(k,next)
      }
    }
  }
  async purge(id){
    await this.#write(t=>{
      const o=t.get(id,true)
      check(o&&!o.purged,'资料已删除')
      const ids=t.cascade(id)
      this.#erase(t,ids)
      if(!o.local)this.#enqueue(t,{id:uuid(),purge:id})
    })
    this.#kick()
  }
  async resolve(id,choice) {
    const c=this.#db.rows.get('conflict/'+id)
    check(c,'内容已经核对过')
    if(choice==='remote'){
      await this.#write(t=>t.drop('conflict/'+id))
      this.#kick()
      return
    }
    const a=c.local
    return this.batch([{type:a.type,id,expected:c.remote?.v??0,data:choice==='local'?a.data:choice,
      deleted:choice==='local'&&a.deleted}],{resolve:id})
  }
  async #api(path,body={},auth=this.#auth,signal=AbortSignal.timeout(30000)){
    check(auth,'还没有连接服务器')
    const res=await fetch(auth.url+'/api/'+path,{method:'POST',redirect:'error',cache:'no-store',signal,
      headers:{'Content-Type':'application/json',...(auth.token?{Authorization:'Bearer '+auth.token}:{})},
      body:JSON.stringify(body)})
    if(path==='events' && res.ok)return res
    const value=await res.json()
    if(!res.ok)throw Object.assign(new Error(value.error??'没连上服务器'),{status:res.status})
    return value
  }
  async pair(url,code,name){
    const u=new URL(url.trim())
    check((u.protocol==='https:' || (u.protocol==='http:' && ['127.0.0.1','localhost'].includes(u.hostname))) &&
      !u.username && !u.password && u.pathname==='/' && !u.search && !u.hash,'请填写服务器的 HTTPS 地址')
    const auth=await this.#api('pair',{code:code.trim(),name,device:this.#db.rows.get('device')},{url:u.origin})
    check(!this.#auth || auth.vault===this.#auth.vault,'这是另一个资料库，已保留当前连接')
    await this.#write(t=>{
      if(this.#auth)t.set('cursor',0)
      if(t.read('purgeAfter'))t.drop('purgeAfter')
      t.set('auth',{...auth,url:u.origin})
    })
    this.#start()
    await this.sync()
  }
  devices(){return this.#api('devices')}
  async recall(query){
    check(this.#auth&&this.#online,'请先连接个人服务器')
    check(!this.nonSyncedPolicy(),'请先同步访问权限')
    check(!this.get('policy')?.data.disabledTools?.includes('search_memory'),'已关闭助手检索，可以在本机查找')
    const auth=this.#auth,version=this.#searchVersion
    const response=await this.#api('recall',{query})
    check(this.#auth===auth&&version===this.#searchVersion&&!this.nonSyncedPolicy(),'资料、权限或连接已变化，请重新查找')
    // Keep only a few lists of revision anchors in this process. Back must
    // never resubmit a personal query or retain a stale copy of the excerpt.
    const cache=uuid()
    this.#searchResults.set(cache,response)
    if(this.#searchResults.size>6)this.#searchResults.delete(this.#searchResults.keys().next().value)
    return this.restoreRecall(cache)
  }
  restoreRecall(cache){
    const response=this.#searchResults.get(cache)
    if(!response||this.nonSyncedPolicy())return
    const items=response.items.flatMap(hit=>{
      const o=this.get(hit.id)
      return o?.type==='record'&&!o.local&&!o.data.just&&o.v===hit.v?[{...hit,item:o}]:[]
    })
    return {...response,items,cache,stale:items.length!==response.items.length}
  }
  nonSyncedPolicy(){
    const t=this.#db.begin()
    return !!t.read('conflict/policy')||pending(t).some(([,q])=>q.command.purge||q.command.changes?.some(c=>c.type==='policy'))
  }
  invite(){return this.#api('invite').then(x=>x.code)}
  revoke(id){return this.#api('revoke',{id})}
  stop(){this.#stopped=true;clearInterval(this.#timer);this.#stream?.abort();this.#streamRuns.clear();this.#preview()}
  #start(){
    this.stop()
    this.#stopped=false
    this.#timer=setInterval(()=>this.#kick(),10000)
    this.#timer.unref?.()
    this.#kick()
  }
  #kick(){if(this.#auth&&!this.#stopped)setTimeout(()=>{if(!this.#stopped)this.sync().catch(()=>{})},25)}
  #preview(){
    const next=Object.create(null)
    if(!this.#blockAll)for(const [id,p] of this.#streamRuns){
      const current=this.get(p.work)
      if(!current||p.gap||this.#blocked.has(p.work))continue
      const d=current.data
      if(d.status==='running'&&d.runId===id&&d.conversationId===p.chat&&this.get(d.messageId))
        next[p.chat]=p.text
    }
    const before=this.streams
    this.streams=next
    for(const id of new Set([...Object.keys(before),...Object.keys(next)]))if(before[id]!==next[id])this.#notify(id)
  }
  async #listen(){
    if(this.#stream||this.#stopped)return
    const ctrl=this.#stream=new AbortController()
    try{
      const res=await this.#api('events',{},this.#auth,ctrl.signal)
      let buf=''
      for await(const chunk of res.body.pipeThrough(new TextDecoderStream())){
        buf+=chunk
        const events=buf.split('\n');buf=events.pop()
        for(const line of events)if(line){
          const e=JSON.parse(line)
          if(e.type==='changed'){this.#kick();continue}
          if(e.type!=='delta'||ctrl.signal.aborted||!e.workId||!e.runId||!e.conversationId||typeof e.text!=='string'||
            !Number.isSafeInteger(e.seq)||this.#blockAll||this.#blocked.has(e.workId))continue
          const preview=this.#streamRuns.get(e.runId)??{work:e.workId,chat:e.conversationId,text:'',seq:0}
          if(preview.gap||e.seq<=preview.seq)continue
          if(e.seq!==preview.seq+1||e.workId!==preview.work||e.conversationId!==preview.chat||preview.text.length+e.text.length>524288){
            preview.gap=true;preview.text=''
          }else{preview.seq=e.seq;preview.text+=e.text}
          this.#streamRuns.set(e.runId,preview)
          if(this.#streamRuns.size>8)this.#streamRuns.delete(this.#streamRuns.keys().next().value)
          this.#preview()
        }
      }
    }catch{}finally{
      if(this.#stream===ctrl){this.#stream=null;this.#streamRuns.clear();this.#preview()}
    }
  }
  async sync(){
    if(!this.#auth)return
    if(this.#syncing)return this.#syncing
    this.#syncing=this.#round().catch(e=>{
      this.#online=false;this.#error=e.status?e.message:'没连上服务器';this.#notify();throw e
    }).finally(()=>{this.#syncing=null})
    return this.#syncing
  }
  async #round(){
    let send=false
    do {
      const t=this.#db.begin()
      const queue=pending(t)
      const purge=queue.find(([,q])=>q.command.purge)
      const policy=queue.find(([,q])=>q.command.changes?.some(c=>c.type==='policy'))
      const next=purge??policy??(t.read('conflict/policy')?null:queue[0])
      const command=send?next?.[1].command:null
      if(send && !command)break
      const request={cursor:t.read('cursor')??0,purgeAfter:t.read('purgeAfter')??'',command}
      let result
      try {result=await this.#api('sync',request)}
      catch(e){
        // Retry a broken keep-alive socket with exactly the same command and cursor.
        if(!(e instanceof TypeError))throw e
        await new Promise(resolve=>setTimeout(resolve,240))
        result=await this.#api('sync',request)
      }
      const statusChanged=!this.#online || this.#bot!==result.bot||JSON.stringify(this.#semantic)!==JSON.stringify(result.semantic)
      this.#semantic=result.semantic
      this.#online=true;this.#error='';this.#bot=result.bot
      const purgeAfter=typeof result.purgeAfter==='string'?result.purgeAfter:''
      if(result.rows.length || command || result.cursor!==t.read('cursor') || purgeAfter!==request.purgeAfter || result.purges.some(p=>!t.read('purge/'+p.id))) {
        await this.#write(tx=>{
          if(command)tx.drop('pending/'+command.id)
          const erased=installPurges(tx,result.purges)
          if(erased.size)this.#erase(tx,erased)
          if(purgeAfter!==request.purgeAfter){
            if(purgeAfter)tx.set('purgeAfter',purgeAfter)
            else tx.drop('purgeAfter')
          }
          if(result.conflict) {
            for(const c of command.changes){
              if(c.type==='control'){
                const target=c.data.workId
                if(!erased.has(target)&&!tx.get(target,true)?.purged){
                  const key='draft/'+recoveryKey(target),old=tx.read(key)
                  if(old?.text&&c.data.text&&old.expected!==c.data.expected)
                    tx.set('draft/work:'+target+':'+old.expected+':'+old.action,{text:old.text})
                  if(!old?.text||c.data.text)tx.set(key,{...c.data,reason:result.reason||'工作已变化，请重新核对'})
                }
                continue
              }
              if(tx.get(c.id,true)?.purged)continue
              const local=tx.get(c.id,true)
              // Do not submit later local versions against the other device's branch.
              for(const [key,q] of pending(tx)){
                if(!q.command.changes?.some(item=>item.id===c.id))continue
                tx.drop(key)
                for(const item of q.command.changes){
                  tx.drop('log/'+item.operationId)
                  if(item.id!==c.id)tx.set('conflict/'+item.id,{id:item.id,local:tx.get(item.id,true),remote:tx.read('rev/'+item.id+'/'+item.expected),reason:'同一批修改有不同版本'})
                }
              }
              const remote=result.conflict.find(x=>x.id===c.id)?.remote
              tx.set('conflict/'+c.id,{id:c.id,local,remote,reason:result.reason})
              for(const [key,o] of tx.entries('rev/'+c.id+'/'))if(o.v>=c.expected+1)tx.drop(key)
              if(remote)tx.ingest(remote)
              tx.heads.set(c.id,remote??{...local,v:0,deleted:true})
              tx.drop('log/'+c.operationId)
            }
            this.#error=result.reason
          }
          const dirty=new Set(pending(tx).flatMap(([,x])=>x.command.changes?.map(c=>c.id)??[]))
          for(const [key,value] of result.rows) {
            if(key.startsWith('rev/')) {
              if(!dirty.has(value.id) || value.v<(tx.get(value.id,true)?.v??0))tx.ingest(value)
              if(value.type==='work'&&!['queued','running'].includes(value.data.status))
                for(const [id,p] of this.#streamRuns)if(p.work===value.id)this.#streamRuns.delete(id)
              if(value.type==='message'&&value.data.role==='assistant')this.#streamRuns.delete(value.data.runId)
            } else if(!tx.get(value.targetId,true)?.purged)tx.set(key,value)
          }
          tx.set('cursor',result.cursor)
        })
      } else if(statusChanged)this.#notify()
      send=!result.more
    }while(true)
    this.#listen()
  }
  async remind(id,at) {
    check(this.#device && this.get(id) && Date.parse(at)>Date.now(),'请在安装的客户端选择以后的时间')
    const data={targetId:id,at,deviceId:this.status.deviceId,status:'pending'}
    const o=await this.save('reminder',data,undefined,{local:this.get(id).local})
    try{await this.#device('schedule',{id:o.id,at:Date.parse(at)})}
    catch(e){await this.save('reminder',{...data,status:'unknown'},o.id);throw e}
    return this.save('reminder',{...data,status:'scheduled'},o.id)
  }
  async cancelReminder(id){
    const o=this.get(id)
    check(o?.data.deviceId===this.status.deviceId,'请回到设提醒的设备取消')
    await this.save('reminder',{...o.data,status:'cancelling'},id)
    await this.#device('cancel',{id})
    return this.save('reminder',{...o.data,status:'cancelled'},id)
  }
  async #receipts(){
    const list=await this.#device('reminders')
    for(const o of this.list('reminder').filter(o=>o.data.deviceId===this.status.deviceId && ['scheduled','unknown','pending','cancelling'].includes(o.data.status))) {
      const status=list.find(x=>x.id===o.id)?.status??'unknown'
      if(status!==o.data.status)await this.save('reminder',{...o.data,status},o.id,{expected:o.v})
    }
  }
  #widget(){
    const items=this.list('action').filter(o=>o.data.widget===true&&!o.data.done&&Date.parse(o.data.start)>Date.now()&&dateKey(new Date(o.data.start))===dateKey(new Date()))
      .sort((a,b)=>a.data.start.localeCompare(b.data.start)).slice(0,2)
      .map(({data:d})=>({time:new Date(d.start).toTimeString().slice(0,5),title:d.title.slice(0,100)}))
    const direction=this.list('direction').find(o=>o.data.widget===true)?.data.title??''
    this.#device('widget',{items,direction}).catch(()=>{})
  }
}
export const store=new Store()
