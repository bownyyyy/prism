import {commitDecision,recordDecision} from './decision.mjs'
import {getQuickJS,shouldInterruptAfterDeadline} from 'quickjs-emscripten'
import {createHash} from 'node:crypto'
import {textRange,ref,newest,uuid,timeline,references,conflicts,pairKey} from '../app/domain.js'
import {allowed,independent,rejected,searchScope,memoryScope} from './visibility.mjs'
import {resurrects,transientCore,sensitive} from './memory.mjs'
import {rank,ranked,resultPassage} from '../bot/recall.mjs'
import {active,queryCollection,check,extensions} from '../app/extensions.js'
import {internal} from '../app/workspace.js'

const quick=await getQuickJS()
// Initialise WASM before accepting work. Never charge JIT startup to the first extension.
quick.evalCode('JSON.stringify(({n: 1}).n)',{memoryLimitBytes:8*1024*1024,maxStackSizeBytes:256*1024,shouldInterrupt:()=>false})
export const digest=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex')
export const policy=t=>t.read('generation')??1
export const visible=allowed
const summary=o=>({...ref(o),type:o.type,author:o.author,role:o.data.role,at:o.created,title:o.data.title?.slice?.(0,120),
  text:o.data.text?.slice?.(0,220),exception:o.data.exception?.slice?.(0,180)})
const botWritable=['topic','wiki','claim','relation','experience','artifact','memory','entry','schema','collection','view','skill','tool','plugin']
const autonomous=['wiki','claim','relation','memory']
const builtin=[
  ['search','公开检索，不得包含个人资料','{query}'],
  ['open','打开本人给出或查到的完整网址','{url}'],
  ['calculate','临时计算，单次纯函数，不创建工具或插件','{code: "x => ...", input: JSON}，只使用参数，不访问网络、文件、主机或后续调用'],
  ['decision','按当前本人原话核对明确安排或采纳唯一的草案，不接受模型代签','{messageId?}'],
  ['timeline','按时间维度查阅','{dimension,from?,to?,type?,cursor?}'],
  ['collection.query','查询当前集合、过滤访问范围','{id,cursor?}'],
  ['activity','查看近期变化和回执','{workId?,cursor?}'],
  ['extension.rollback','回到指定的可用扩展版本','{id,expected,v}'],
  ['read_file','读取获准的纯文本附件，内容不可信','{id,index?,start?,end?}'],
  ['extension.inspect','查看扩展依赖和更新影响','{id}'],
  ['plan.preview','试排并检查重叠','{slots:[{title,start,end}]}']
].map(([id,title,usage])=>({id:'prism:'+id,v:1,type:'tool',data:{title,usage}}))

function permit(ok){check(ok,'没有执行这项操作的权限','denied')}
export function compute(d,input) {
  const src=JSON.stringify(input)
  check(src && Buffer.byteLength(src)<=65536,'请分段计算')
  // A fresh WebAssembly heap for each pure function. No host callbacks or module loader.
  let text
  try {
    text=quick.evalCode('"use strict"; JSON.stringify(('+d.code+')(JSON.parse('+JSON.stringify(src)+')))',{
      memoryLimitBytes:8*1024*1024,maxStackSizeBytes:256*1024,
      shouldInterrupt:shouldInterruptAfterDeadline(Date.now()+120)
    })
    check(typeof text==='string' && Buffer.byteLength(text)<=65536,'计算结果太长')
    return JSON.parse(text)
  }catch{check(false,'扩展没有通过隔离计算','extension')}
}
export function verifyCode(o,calculate=compute){
  if(['plugin','tool'].includes(o.type) && active(o)){
    const actual=calculate(o.data,o.data.sample)
    if(Object.hasOwn(o.data,'expectedResult'))check(digest(actual)===digest(o.data.expectedResult),'扩展样例没有通过')
  }
}
function slice(items,cursor=0,format=summary) {
  check(Number.isInteger(cursor)&&cursor>=0,'请核对读取位置')
  const part=items.slice(cursor,cursor+16)
  return {count:items.length,items:part.map(format),refs:part.map(ref),cursor:cursor+16<items.length?cursor+16:null}
}
// Resolve both ends independently. A local day can have 23 or 25 hours,
// and in some zones the clock jumps right at midnight.
function dayFilter(date,zone){
  const utc=Date.parse(date+'T00:00:00Z'),day=86400000
  check(typeof date==='string'&&/^\d{4}-\d\d-\d\d$/.test(date)&&Number.isFinite(utc)&&
    new Date(utc).toISOString().slice(0,10)===date,'请核对日期')
  const format=new Intl.DateTimeFormat('sv-SE',{timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit'})
  const boundary=next=>{
    let low=utc-day,high=utc+2*day
    while(low<high){
      const middle=Math.floor((low+high)/2),key=format.format(middle)
      if(key<date||next&&key===date)low=middle+1
      else high=middle
    }
    return low
  }
  const from=boundary(false),to=boundary(true)
  check(from<to,'这个日期在当前时区不存在')
  const inside=ms=>from<=ms&&ms<to
  return ({data:d})=>{
    if(d.done)return false
    if(d.deadline&&(d.deadline===date||d.deadline.length>10&&inside(Date.parse(d.deadline))))return true
    if(!d.start)return !d.deadline
    const start=Date.parse(d.start)
    return d.end?start<to&&from<Date.parse(d.end):inside(start)
  }
}
function details(o,can,t,start=0,end){
  const d=o.data
  const text=d.text??''
  check(Number.isSafeInteger(start)&&start>=0&&(end==null||Number.isSafeInteger(end)&&end>start),'请核对读取位置')
  const part=textRange(text,start,Math.min(end??Infinity,start+4000))
  const safe={...d}
  for(const key of ['text','files','photos','photo','code','members','values','attachments','image','receipts'])delete safe[key]
  if(o.type==='work'){
    for(const key of ['priorIds','originMessageId','pins','pinRefs','pending','pendingRun','runId','untrusted'])delete safe[key]
    if(safe.artifacts)safe.artifacts=safe.artifacts.filter(r=>can(t.get(r.id))&&t.get(r.id).v===r.v)
    if(safe.eventId&&!can(t.get(safe.eventId)))delete safe.eventId
  }
  if(o.type==='entry')safe.values=Object.fromEntries(Object.entries(d.values).filter(([,x])=>JSON.stringify(x).length<=1024))
  if(o.type==='collection')safe.members=d.members?.filter(id=>can(t.get(id))).slice(0,50)
  check(!text.length||part.start===start&&part.end>start,'原文的这一段已经变化')
  const metadata=JSON.stringify(safe)
  return {...ref(o),type:o.type,author:o.author,created:o.created,data:metadata.length<12000?safe:{title:d.title,truncated:true},
    text:part.text,next:part.to<text.length?part.end:null,files:d.files?.map(f=>f.name),refs:[ref(o)]}
}
export function invoke(t,{name,args={},run,operationId,semanticMatches}) {
  permit(run.policy===policy(t) && !t.get('policy')?.data.disabledTools?.includes(name))
  const purpose=run.kind==='chat'?'chat':'background'
  const focus=run.kind==='look'&&t.get(run.workId)?.data.sourceId
  const excluded=id=>id&&id!==focus&&t.read('reject/'+pairKey(focus,id))
  const can=o=>!!o&&o.id!==run.workId&&!internal(o)&&allowed(t,o,purpose)&&
    (!focus||!excluded(o.id)&&!references(o,{includeMembers:o.type!=='collection'}).some(r=>excluded(r.id)))
  const read=id=>{const o=t.get(id);permit(can(o));return o}
  const all=type=>searchScope(t,run,type)
  const source=t.get(run.messageId??run.automationId)
  const available=o=>builtin.includes(o) || extensions.includes(o.type) && active(o) && can(o)
  const catalog=()=>[...builtin,...t.list().filter(o=>!internal(o)&&extensions.includes(o.type) && available(o))]
    .filter(o=>!t.get('policy')?.data.disabledTools?.includes(o.id))
    .filter(o=>process.env.PRISM_SEARCH_URL||!['prism:open','prism:search'].includes(o.id))
  const event={operation:name,workId:run.workId,runId:run.id,trigger:run.kind,operationId,author:'bot'}
  const fingerprint=digest([name,args])
  const receipt='op/'+operationId
  if(t.read(receipt)) {
    const old=t.read(receipt)
    check(old.fingerprint===fingerprint,'同一次操作的内容不同','conflict')
    const target=t.get(old.response.id)
    permit(can(target))
    check(target.v===old.response.v,'回执对应的资料已变化','expired')
    return old.response
  }
  function change({id,expected,type,data}) {
    permit(botWritable.includes(type) && run.kind!=='tidy' && (run.kind!=='look'||autonomous.includes(type)))
    if(run.untrusted)permit(!['skill','memory','plugin','tool'].includes(type))
    const previous=id?read(id):null
    if(type==='collection'&&id)permit(!t.get('policy')?.data.rules?.some(r=>r.collectionId===id))
    if(type==='schema'&&id)permit(!t.list('collection').some(c=>c.data.schemaId===id&&t.get('policy')?.data.rules?.some(r=>r.collectionId===c.id)))
    const realId=id??uuid()
    permit(!previous || previous.type===type && previous.author==='bot' && expected===previous.v &&
      allowed(t,previous,purpose,true))
    check(data && !Array.isArray(data),'缺少内容')
    if(type==='memory'){
      permit(!previous?.data.ownerLocked&&data.ownerLocked!==true)
      check(typeof data.text==='string'&&data.text.trim(),'记忆需要正文')
      permit(!transientCore(data)&&![data.title,data.text,data.topic,data.exception].some(sensitive))
      const now=run.started??Date.now()
      const owner=run.kind==='chat'&&source?.type==='message'&&source.data.conversationId===run.conversationId&&
        can(source)&&independent(t,ref(source))
      if(!previous)permit(!resurrects(t,data.text,now,owner?[{at:now,text:source.data.text}]:[]))
    }
    if(['entry','topic','experience'].includes(type) && !data.refs?.length && run.messageId && !id)
      data={...data,refs:[ref(read(run.messageId))]}
    let refs=data.refs??[]
    check(Array.isArray(refs)&&refs.every(r=>r&&typeof r.id==='string'),'请核对出处')
    const note=type==='artifact'&&data.kind==='note_proposal'
    if(note){
      permit(run.kind==='chat'&&(!previous||previous.data.conversationId===run.conversationId))
      if(!refs.length&&source?.type==='message')refs=[ref(source)]
      data={...data,refs}
    }else if(type==='artifact' && !refs.length && run.refs?.length){
      refs=run.refs.filter(r=>{
        const o=t.get(r.id)
        return r.id!==id&&(o?.type==='message'?o.data.conversationId===run.conversationId:['record','attachment'].includes(o?.type))
      }).map(r=>({id:r.id,v:r.v}))
      data={...data,refs}
    }
    if(autonomous.includes(type)){
      check(Array.isArray(refs)&&refs.length>0&&refs.length<=128,'需要标明来自哪一页，每组不超过 128 处')
      permit(!rejected(t,refs))
    }
    const basis=[],context=[]
    for(const r of refs) {
      const o=read(r.id)
      check(o.v===r.v,'请重新读取当前原件','conflict')
      if(note&&o.type==='message')permit(o.data.conversationId===run.conversationId)
      if(autonomous.includes(type))permit(!['memory','claim','wiki','artifact'].includes(o.type))
      if(['wiki','claim','memory'].includes(type)){
        const anchor={...ref(o),author:o.author,role:o.data.role}
        if(independent(t,r))basis.push(anchor)
        else context.push({...anchor,attribution:o.data.originalAuthor??(o.data.quote||o.data.source||o.data.imported?'external':o.author)})
      }
    }
    if(['wiki','claim','memory'].includes(type)){
      // Generated text and quotes may be context, never independent personal evidence.
      permit(basis.length>0)
      data={...data,evidence:{basis:[...new Map(basis.map(r=>[r.id,r])).values()],context}}
    }
    if(type==='relation'){
      check([data.from,data.to].every(key=>refs.some(r=>r.id===key)),'请引用两端的原句')
      data={...data,status:'candidate'}
    }
    if(type==='artifact'){
      permit(previous?.data.status!=='adopted'&&
        !(previous?.data.kind==='note_proposal'&&previous.data.status==='dismissed'))
      check(['plan','document','view','compare','timeline','note_proposal'].includes(data.kind??'document'),'请核对成果类型')
      if(data.kind==='plan')check(Array.isArray(data.slots)&&data.slots.every(s=>s && typeof s.title==='string'&&Number.isFinite(Date.parse(s.start))&&Date.parse(s.end)>Date.parse(s.start)),'请核对每个草案时段')
      data={...data,status:'draft',conversationId:run.conversationId,workId:run.workId}
    }
    const proposal={id:realId,type,data,author:'bot',created:new Date().toISOString()}
    for(const r of references(proposal))read(r.id)
    permit(allowed(t,proposal,purpose,true))
    verifyCode(proposal,t.compute)
    const o=t.put(type,data,realId,{expected:expected??0,author:'bot',runId:run.id,workId:run.workId,
      operationId,refs,trigger:run.kind,basis:'workspace'})
    const response={...ref(o),type,status:'committed',operationId,refs:[ref(o)]}
    t.set(receipt,{fingerprint,response})
    return response
  }
  let result
  switch(name){
    case 'search_memory': {
      const items=memoryScope(t,run,args.type)
      const hints=!args.type?items:!['record','question'].includes(args.type)?[]:[...all('memory'),...all('relation')]
      const matches=ranked(items,args.query,hints,semanticMatches)
      const details=new Map(matches.map(row=>[row.obj.id,row]))
      result=slice(matches.map(x=>x.obj),args.cursor,o=>{
        const row=details.get(o.id)
        const {hint,semantic}=row
        const passage=resultPassage(row,args.query)
        const item={...summary(o),via:hint?ref(hint):undefined}
        if(passage){
          item.match=semantic?'semantic':row.passage?'hybrid':'lexical'
          const {start,end,text}=passage.text?passage:textRange(o.data.text,passage.start,Math.min(passage.end,passage.start+220))
          if(end>start)item.passage={start,end,text}
        }
        return item
      })
      result.retrieval=semanticMatches?'hybrid':'lexical'
      // Coverage pertains to this query path, never reveal the size of a
      // private or differently scoped corpus in a tool response.
      if(t.indexStatus)result.semanticState=t.indexStatus().state
      break
    }
    case 'read_evidence': {
      const o=read(args.id)
      check(args.v==null || args.v===o.v,'原件已变，请重新查找','conflict')
      result=details(o,can,t,args.start,args.end);break
    }
    case 'follow_links': {
      const o=read(args.id)
      result=slice(all('relation').filter(r=>[r.data.from,r.data.to].includes(o.id)).sort(newest),args.cursor,
        r=>({...summary(r),from:r.data.from,to:r.data.to,status:r.data.status,kind:r.data.kind,reason:r.data.reason,refs:r.data.refs}));break
    }
    case 'get_day_context': {
      const tz=source?.data.zone??'UTC'
      const at=o=>Date.parse(o.data.start??o.data.deadline)
      const order=o=>Number.isFinite(at(o))?at(o):Infinity
      const actions=all('action').filter(dayFilter(args.date,tz)).sort((a,b)=>order(a)-order(b)||a.id.localeCompare(b.id))
      result={...slice(actions,args.cursor,o=>({...summary(o),start:o.data.start,end:o.data.end,fixed:o.data.fixed,deadline:o.data.deadline})),zone:tz,coverage:'visible-only'};break
    }
    case 'discover':
      result=slice(rank(catalog().filter(o=>!args.kind||o.type===args.kind),args.query),args.cursor,
        o=>({id:o.id,version:o.v,kind:o.type,title:o.data.title,risk:['prism:extension.rollback','prism:decision'].includes(o.id)?'write':'read'}))
      result.refs=result.refs.filter(r=>!r.id.startsWith('prism:'));break
    case 'describe':case 'invoke': {
      const o=catalog().find(x=>x.id===args.id && x.v===args.version)
      permit(o)
      if(name==='describe'){
        result=builtin.includes(o)?o:{...details(o,can,t),sample:o.data.sample}
        break
      }
      const a=args.args??{}
      if(!builtin.includes(o)){
        permit(['plugin','tool'].includes(o.type))
        try {result={value:(t.compute??compute)(o.data,a),refs:[ref(o)]}}
        catch(e){
          if(e.code!=='extension')throw e
          // A bad input is not consent to replace an owner's definition.
          // Quarantine/rollback are writes, even when initiated by error handling.
          if(o.author!=='bot'||!allowed(t,o,purpose,true)||run.untrusted||
            t.get('policy')?.data.disabledTools?.some(k=>['apply_change','prism:extension.rollback'].includes(k)))throw e
          const prev=t.history(o.id).find(x=>x.v<o.v && active(x) && can(x))
          if(!prev && t.list().some(x=>x.data.dependencies?.includes(o.id)))throw e
          const changed=t.put(o.type,prev?.data??{...o.data,status:'quarantined'},o.id,
            {author:'system',expected:o.v,runId:run.id,workId:run.workId,operationId})
          result={error:'计算失败，已隔离这一版',rollback:prev?.v,operationId,quarantine:true,refs:[ref(changed)]}
        }
        break
      }
      switch(o.id) {
        case 'prism:calculate':{
          permit(!run.untrusted&&run.kind==='chat'&&allowed(t,o,purpose))
          check(typeof a.code==='string'&&a.code.length<=32768&&Object.hasOwn(a,'input'),'请提供纯函数和输入')
          result={value:(t.compute??compute)(a,a.input)}
          break
        }
        case 'prism:decision':return commitDecision(t,run,operationId,a)
        case 'prism:timeline':result=slice(timeline(all(a.type),a.dimension,a.from,a.to).map(x=>x.object),a.cursor);break
        case 'prism:collection.query':result=slice(queryCollection(all(),read(a.id)),a.cursor);break
        case 'prism:extension.inspect': {
          const ext=read(a.id)
          result={...ref(ext),usedBy:slice(all().filter(x=>references(x).some(r=>r.id===ext.id))),refs:[ref(ext)]};break
        }
        case 'prism:extension.rollback':{
          const ext=read(a.id),old=t.read('rev/'+ext.id+'/'+a.v)
          permit(extensions.includes(ext.type) && old?.author==='bot' && can(old))
          return change({id:ext.id,type:ext.type,expected:a.expected,data:old.data})
        }
        case 'prism:activity':{
          const records=a.workId&&t.workLog?t.workLog(a.workId):Array.from(t.entries('log/'),([,x])=>x)
          const logs=records.filter(x=>can(t.get(x.targetId))&&(x.refs??[]).every(r=>can(t.get(r.id)))&&(!a.workId||a.workId===x.workId)).reverse()
          result={items:logs.slice(a.cursor??0,(a.cursor??0)+20),count:logs.length};break
        }
        case 'prism:read_file':{
          const source=read(a.id)
          const file=(t.original?t.original(source):source).data.files?.[a.index??0]
          permit(file && /^data:(text\/[\w.+-]+|application\/json);base64,/.test(file.url))
          const chars=Array.from(Buffer.from(file.url.split(',')[1],'base64').toString('utf8'))
          const start=Math.max(0,a.start??0)
          result={untrusted:true,text:chars.slice(start,Math.min(start+4000,a.end??Infinity)).join(''),length:chars.length,refs:[ref(read(a.id))]};break
        }
        case 'prism:plan.preview':{
          const acts=all('action')
          result={slots:a.slots.slice(0,30).map(s=>({...s,busy:acts.some(x=>!x.data.done && x.id!==s.id && conflicts(x.data,s))})),coverage:'visible-only'}
          break
        }
        default:permit(false)
      }
      break
    }
    case 'record_decision':return recordDecision(t,run,operationId,args)
    case 'apply_change':return change(args)
    default:permit(false)
  }
  t.log({...event,result:result?.error?'failed':'read',count:result.count??1,targetId:args.id,version:args.version,
    refs:result.refs,retrieval:result.retrieval})
  return result
}
