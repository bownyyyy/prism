import {createHash,randomUUID} from 'node:crypto'
import {ref,pairKey,userTypes} from '../app/domain.js'
import {allowed,reader,memoryScope,externalMaterial} from '../core/visibility.mjs'
import {check,isId} from '../app/extensions.js'
import {runnerClient} from './client.mjs'
import {runKeyedSerializedOperation} from './orca.mjs'
import {assemble,dedupe} from './context.mjs'
import {accept,schedule,setState,state,update,waitPatch} from './work.mjs'
import {union,results,committed} from './receipts.mjs'
import {deliveryFor,evaluate,mayUpdate} from './delivery.mjs'
import {advance} from './handoff.mjs'
import {applyReflection} from './reflection.mjs'

const hash=x=>createHash('sha256').update(JSON.stringify(x,(_,v)=>
  v&&typeof v==='object'&&!Array.isArray(v)?Object.fromEntries(Object.entries(v).sort(([a],[b])=>a<b?-1:a>b?1:0)):v
)).digest('hex')
const runKey=id=>'run/'+id
const threadKey=id=>'thread/'+id
const purposeOf=w=>w.data.kind==='chat'?'chat':'background'
const label={chat:'对话',look:'整理手记',tidy:'整理记忆',automation:'委托'}
const maintenance=['relation','claim','memory','wiki']
const isWrite=(name,args)=>['apply_change','record_decision','propose_schedule','commit_schedule'].includes(name)||name==='invoke'&&['prism:extension.rollback','prism:decision'].includes(args?.id)
const policyKeyFor=name=>name==='propose_schedule'?'apply_change':name==='commit_schedule'?'prism:decision':name
const errorTarget=(name,args)=>{
  const id=['propose_schedule','commit_schedule'].includes(name)?
    args?.artifactId??args?.slots?.[0]?.id??args?.messageId:args?.id
  return isId(id)?id:undefined
}
const argKeys=(args,tool)=>args&&typeof args==='object'&&!Array.isArray(args)?
  Object.keys(args).filter(key=>Object.hasOwn(tool?.inputSchema.properties??{},key)).sort().slice(0,12):[]
const nowIso=ms=>new Date(ms).toISOString()
// A missing session followed by compaction during its very first handoff
// has no reliable history. Normal compaction can resync in the live thread.
const needsRebuild=(run,result,status)=>status==='paused'||!!(run.rebuilt&&result.compacted)
const validRef=(t,r,purpose,visible)=>{const o=t.get(r.id);return !!o&&(!r.v||o.v===r.v)&&visible(t,o,purpose)}
function resultRefs(value,refs=[]){
  if(Array.isArray(value)) for(const item of value)resultRefs(item,refs)
  else if(value&&typeof value==='object'){
    if(typeof value.id==='string'&&Number.isInteger(value.v))refs.push(ref(value))
    for(const key of ['refs','via','items','object','objects','results','records','sources','rows','targets','links','data']) {
      if(value[key]&&typeof value[key]==='object')resultRefs(value[key],refs)
    }
  }
  return refs
}

async function bounded(promise,ms){
  let timer
  try{
    return await Promise.race([promise,new Promise((_,reject)=>{
      timer=setTimeout(()=>reject(new Error('timeout')),ms)
    })])
  }finally{clearTimeout(timer)}
}
async function cancellable(task,signal){
  signal.throwIfAborted()
  let cancel
  const interrupted=new Promise((_,reject)=>{
    cancel=()=>reject(signal.reason)
    signal.addEventListener('abort',cancel,{once:true})
  })
  try{return await Promise.race([task(),interrupted])}
  finally{signal.removeEventListener('abort',cancel)}
}
export function createRuntime({
  tx,computeTx=tx,invoke,search,semantic,visible=allowed,policy=t=>t.get('policy')?.v??0,emit=()=>{},
  runner=runnerClient(),clock=Date.now,intervalMs=1200,lookDelay=20000,leaseMs=45000,
  concurrency=2,backgroundMs=600000,stallMs=180000,cleanupMs=2000,rotateAfter=24,tidy=true,
  report=code=>console.warn('[prism bot]',code)
}){
  const live=new Map(), sessions=new Map(), queues=new Map(), cleaning=new Map()
  check(Number.isFinite(stallMs)&&stallMs>0,'需要有效的停滞检测时间')
  let timer,stopped=false,ticking,waking,probe,checkedAt=-Infinity
  async function health(){
    if(!runner.enabled)return false
    if(!runner.health)return true
    if(!probe||clock()-checkedAt>=15000){
      checkedAt=clock()
      probe=bounded(Promise.resolve().then(()=>runner.health()),5000).catch(()=>false)
    }
    return probe
  }
  const valid=(t,refs,purpose)=>{
    const can=reader(t,purpose,visible)
    return Array.isArray(refs)&&refs.every(r=>{
      const o=t.get(r.id)
      return !!o&&(!r.v||o.v===r.v)&&can(o)
    })
  }
  const proposalResolution=(t,r,conversationId,can)=>{
    if(!conversationId||r?.v==null)return null
    const curr=t.get(r.id)
    if(!curr||curr.deleted||curr.type!=='artifact'||curr.author!=='user'||curr.v!==r.v+1||
      curr.data.conversationId!==conversationId)return null
    const prev=t.read('rev/'+r.id+'/'+r.v)
    if(!prev||prev.type!=='artifact'||prev.data.conversationId!==conversationId||
      prev.data.kind!==curr.data.kind||prev.data.status!=='draft'||prev.data.workId!==curr.data.workId)return null
    if(curr.data.kind==='note_proposal'&&['adopted','dismissed'].includes(curr.data.status)){
      if(curr.data.text!==prev.data.text||curr.data.title!==prev.data.title||curr.data.occurred!==prev.data.occurred)return null
      const sources=prev.refs??prev.data.refs??[]
      if(!sources.every(s=>{const o=t.get(s.id);return !!o&&(!s.v||o.v===s.v)&&can(o)}))return null
      if(curr.data.status==='adopted')return can(curr)?{ref:ref(curr),sources}:null
      return {drop:true,sources}
    }
    if(curr.data.kind==='plan'&&curr.data.status==='adopted'&&can(curr)){
      const moved=new Map()
      for(const item of curr.data.adoption?.actions??[]){
        if(item?.id&&Number.isInteger(item.v)&&Number.isInteger(item.previous?.v)&&item.v===item.previous.v+1){
          moved.set(item.id,{from:item.previous.v,to:item.v})
        }
      }
      return {ref:ref(curr),moved}
    }
    return null
  }
  // Allow an in-flight turn to survive the owner adopting/dismissing a note
  // proposal or adopting a schedule plan without relaxing source/policy guards.
  function reconcileGuardRefs(t,refs,conversationId,purpose){
    if(!Array.isArray(refs))return {ok:false}
    const can=reader(t,purpose,visible)
    const moved=new Map(),resolved=[],extra=[]
    let changed=false,dropped=false
    const pending=[]
    for(const r of refs){
      const o=t.get(r.id)
      if(o&&(!r.v||o.v===r.v)&&can(o)){resolved.push(r);continue}
      const step=proposalResolution(t,r,conversationId,can)
      if(step){
        changed=true
        if(step.drop)dropped=true
        else resolved.push(step.ref)
        if(step.sources?.length)extra.push(...step.sources)
        if(step.moved)for(const [id,m] of step.moved)moved.set(id,m)
        continue
      }
      pending.push(r)
    }
    for(const r of pending){
      const step=moved.get(r.id)
      const o=step&&r.v===step.from?t.get(r.id):null
      if(o&&o.type==='action'&&o.v===step.to&&can(o)){
        changed=true
        resolved.push(ref(o))
        continue
      }
      return {ok:false}
    }
    return {ok:true,changed,dropped,refs:changed?dedupe([...resolved,...extra]):refs}
  }
  function sameRefs(a,b){
    return a.length===b.length&&a.every((r,i)=>r.id===b[i]?.id&&r.v===b[i]?.v)
  }
  function persistReconciledRun(t,run,nextRefs,dropped=false){
    const lease=state(t,runKey(run.id))?.data
    if(lease&&!sameRefs(lease.refs??[],nextRefs))setState(t,lease.key,{...lease,refs:nextRefs})
    const apply=()=>{
      run.refs=nextRefs
      if(dropped)run.dismissedProposal=true
    }
    if(t.onCommit)t.onCommit(apply)
    else apply()
  }
  // A live turn always pins exact revisions in guard(). Between turns only
  // context projections may advance, and only while still readable. A
  // withdrawal, permission loss or changed evidence forces a cold handoff.
  function threadRefs(t,prior){
    if(!Array.isArray(prior.refs))return
    const context=new Set(prior.contextIds),can=reader(t,'chat',visible),refs=[]
    for(const r of prior.refs){
      const o=t.get(r.id)
      if(!can(o))return
      if(r.v&&r.v!==o.v){
        if(context.has(r.id)){refs.push(ref(o));continue}
        const step=proposalResolution(t,r,o.data?.conversationId,can)
        if(step&&!step.drop){refs.push(step.ref);continue}
        return
      }
      refs.push(r)
    }
    return refs
  }
  function progressed(run,key){
    if(key){
      if(run.seen.has(key))return
      run.seen.add(key)
    }
    run.progress=clock()
    run.firstResultMs??=Math.max(0,run.progress-run.started)
  }
  function metrics(run){
    return {queueMs:run.queueMs,firstResultMs:run.firstResultMs??null,firstDeltaMs:run.firstDeltaMs??null,
      toolCalls:run.toolCalls,denials:run.denials,duplicates:run.duplicates,elapsedMs:Math.max(0,clock()-run.started)}
  }
  function guard(t,run){
    check(!run.signal?.aborted,'工作已停止','expired')
    const w=t.get(run.workId)
    check(w?.data.status==='running'&&w.data.runId===run.id&&w.v===run.version,'工作已经变化','expired')
    check(policy(t)===run.policy&&reconcileGuardRefs(t,run.refs,run.conversationId,run.purpose).ok,'资料权限或内容已变化','denied')
    if(run.kind!=='chat')check(t.get('policy')?.data.background!==false,'已停止后台分析','denied')
    if(run.automationId){
      const a=t.get(run.automationId)
      check(a?.data.enabled&&a.v===w.data.automationVersion&&(!a.data.expiresAt||Date.parse(a.data.expiresAt)>clock()),
        '委托已经到期或变更','expired')
    }
    const receipt=state(t,runKey(run.id))
    check(receipt?.data.workId===w.id&&Date.parse(receipt.data.leaseUntil)>clock(),'执行租约到期','expired')
    check(!receipt.data.pending?.length,'正在核对先前的操作','expired')
    return w
  }
  function claim(t,w){
    const d=w.data,now=clock(),purpose=purposeOf(w)
    const source=t.get(d.messageId??d.sourceId??d.automationId)
    if(d.kind!=='tidy'&&(!source||!visible(t,source,purpose))||
      !valid(t,d.refs,purpose)||purpose==='background'&&t.get('policy')?.data.background===false){
      update(t,w,{status:'paused',reason:'资料或授权已变化'})
      return
    }
    const id=randomUUID(),generation=policy(t)
    const delivery=d.delivery??deliveryFor(d.kind,t.get(d.messageId??d.automationId))
    const work=update(t,w,{status:'running',runId:id,attempts:(d.attempts??0)+1,reason:null,delivery})
    const key=d.kind==='chat'?threadKey(d.conversationId):runKey(id)
    const prior=d.kind==='chat'?state(t,key)?.data:null
    const warm=prior?.sessionId&&prior.policy===generation&&prior.turns<rotateAfter&&
      !(prior.needsRebuild??prior.compacted)&&!prior.inFlight&&!(prior.sequence>d.sequence)&&threadRefs(t,prior)
    const reuse=!!warm
    const input=assemble(t,work,prior,{visible,now,fresh:!reuse})
    const refs=dedupe([...warm||[],...d.refs,...input.refs])
    const run={id,kind:d.kind,workId:w.id,version:work.v,conversationId:d.conversationId,messageId:d.messageId,
      automationId:d.automationId,occurrence:d.occurrence,purpose,policy:generation,refs,untrusted:input.untrusted,delivery,
      sessionId:reuse?prior.sessionId:randomUUID(),reuse,started:now,key,prior,input,
      toolCalls:0,receipts:[],pins:union(prior?.pins,d.pins).slice(-16),read:new Set(),seq:0,
      progress:now,queueMs:Math.max(0,now-Date.parse(d.queuedAt??d.notBefore??w.created)),denials:0,duplicates:0,seen:new Set()}
    if(reuse)setState(t,key,{...prior,inFlight:id})
    setState(t,runKey(id),{workId:w.id,refs,leaseUntil:nowIso(now+leaseMs),effects:false,untrusted:run.untrusted})
    t.log({operation:'codex.start',result:'running',runId:id,workId:w.id,trigger:label[d.kind]})
    return run
  }
  function select(t){
    const now=clock()
    schedule(t,{now,visible,tidy})
    const work=t.activeWorks?.()??t.list('work')
    const busy=new Set(work.filter(w=>w.data.status==='running'&&w.data.conversationId).map(w=>w.data.conversationId))
    for(const {run} of live.values())if(run.conversationId)busy.add(run.conversationId)
    const priority={chat:0,automation:1,look:2,tidy:3}
    const ready=work.filter(w=>w.data.status==='queued'&&(!w.data.notBefore||Date.parse(w.data.notBefore)<=now))
      .sort((a,b)=>priority[a.data.kind]-priority[b.data.kind]||
        (a.data.conversationId&&a.data.conversationId===b.data.conversationId?a.data.sequence-b.data.sequence:0)||
        a.created.localeCompare(b.created))
    const claims=[]
    let background=work.some(w=>w.data.status==='running'&&w.data.kind!=='chat')
    for(const w of ready){
      if(live.size+claims.length>=concurrency)break
      const d=w.data
      if(busy.has(d.conversationId)||d.kind!=='chat'&&background)continue
      const run=claim(t,w)
      if(!run)continue
      claims.push(run)
      if(d.conversationId)busy.add(d.conversationId)
      if(d.kind!=='chat')background=true
    }
    return claims
  }
  function tool(t,run,{name,args,callId},semanticMatches){
    const w=guard(t,run)
    check(!run.wait,'工作已进入等待','expired',{reason:'work_waiting',retryable:false})
    const disabled=t.get('policy')?.data.disabledTools??[]
    const policyKey=policyKeyFor(name)
    check(run.input.tools.some(x=>x.name===name)&&!disabled.includes(name)&&!disabled.includes(policyKey),
      '工具未开放','denied',{reason:'tool_disabled',hint:'请改用已开放的工具或告知用户相关权限已关闭',retryable:false})
    check(args&&typeof args==='object'&&!Array.isArray(args),'请核对工具参数','invalid',{reason:'invalid_args',hint:'args 必须为 JSON 对象',retryable:true})
    const operationId='bot:'+hash([run.workId,run.messageId??'',name,isWrite(name,args)?args:callId])
    const event={operation:name,workId:w.id,runId:run.id,trigger:label[run.kind],operationId}
    let value,wait,pins,untrusted=run.untrusted,refs=reconcileGuardRefs(t,run.refs,run.conversationId,run.purpose).refs,version=run.version
    const existing=isWrite(name,args)&&state(t,'effect/'+operationId)
    const decision=name==='commit_schedule'||name==='invoke'&&args.id==='prism:decision'
    if(existing&&!decision){
      const {targetId,version}=existing.data
      check(committed(t,w.id,operationId)&&valid(t,existing.data.refs,run.purpose),'回执对应的资料已经变化','expired')
      value={status:'committed',committed:true,operationId,id:targetId,v:version,targetId,version,refs:existing.data.refs,duplicate:true}
      if(name==='propose_schedule')value={...value,...invoke(t,{name,args,run,operationId})}
      refs=dedupe([...run.refs,...existing.data.refs])
    }else if(name==='get_work'){
      const receipts=union(w.data.receipts,run.receipts)
      value={...ref(w),status:w.data.status,receipts,goal:w.data.goal,delivery:w.data.delivery,
        results:results(t,w,receipts,o=>o&&visible(t,o,run.purpose))}
    }else if(name==='request_wait'){
      wait=waitPatch(t,args,run,visible,clock())
      if(wait.waitPlanTargets)refs=dedupe([...refs,...wait.waitPlanTargets])
      value={accepted:true,wait}
    }else if(name==='checkpoint'){
      const known=new Set(run.refs.map(r=>r.id))
      check(Array.isArray(args.ids)&&args.ids.every(id=>known.has(id)),'请引用已读取的资料')
      pins=[...new Set([...run.pins,...args.ids])].slice(-16)
      value={accepted:true}
    }else{
      if(name==='apply_change'||name==='propose_schedule'&&args.artifactId){
        const updating=name==='propose_schedule'?{id:args.artifactId,type:'artifact',data:{kind:'plan'}}:args
        check(mayUpdate(t,w,run,updating,union(w.data.receipts,run.receipts)),'这次要求新建，请保留已有成果','denied',
          {reason:'fresh_required',field:name==='propose_schedule'?'artifactId':'id',hint:'请省略已有成果的编号和版本，新建一份成果',retryable:true})
      }
      if(name==='apply_change'){
        const sources=args.data?.refs??[]
        check(Array.isArray(sources)&&sources.length<=128,'请分组提交来源，每组不超过 128 条')
        if(['wiki','claim','memory'].includes(args.type)){
          check(typeof args.data?.text==='string'&&args.data.text.trim()&&typeof args.data.title==='string','需要 title 和 text 字符串')
          check(args.data.exception===undefined||typeof args.data.exception==='string','反例请写进 exception 字符串')
          check(!Object.keys(args.data).some(k=>/^(exceptions|counterexamples|contrasts|exceptionText|counterexample|例外)$/i.test(k)),'反例请写进 exception 字符串')
        }
        if(maintenance.includes(args.type)){
          const ids=new Set(sources.map(r=>r.id))
          check(!t.list('relation').some(o=>o.data.status==='rejected'&&ids.has(o.data.from)&&ids.has(o.data.to)),
            '这两页已经标为无关','denied')
          for(const a of ids)for(const b of ids)if(a<b)check(!t.read('reject/'+pairKey(a,b)),'这两页已经标为无关','denied')
        }
        if(run.kind==='look'){
          check(maintenance.includes(args.type)&&!args.id,'只能提交新的整理候选','denied')
          check(args.data?.refs?.some(r=>r.id===w.data.sourceId),'需包含当前手记来源','denied')
        }
        if(args.type==='relation'&&args.data?.kind==='related_to') {
          check(args.data.status==='candidate'&&args.data.reason?.trim(),'需要候选及理由')
          check([args.data.from,args.data.to].every(id=>run.read.has(id)),'请先分别调用 read_evidence 读取两端原文','denied')
        }
        if(args.type==='artifact') args={...args,data:{...args.data,conversationId:run.conversationId,workId:run.workId}}
        if(untrusted)check(!['skill','memory','tool','plugin','automation'].includes(args.type),'外部材料不能修改此能力','denied')
      }
      value=invoke(t,{name,args,run,operationId,semanticMatches})
      check(!value?.then,'工具网关需要同步事务')
      const refsRead=resultRefs(value).filter(r=>validRef(t,r,run.purpose,visible))
      refs=dedupe([...run.refs,...refsRead])
      // Adoption may advance this same work after a reply, or an earlier
      // question shown in context.open. Keep those writes in the same guard.
      if(decision){
        version=t.get(w.id).v
        refs=refs.map(r=>{
          const changed=t.heads.get(r.id)
          return changed?.type==='work'&&changed.v===r.v+1?ref(changed):r
        })
      }
      untrusted ||= !!value?.untrusted||refsRead.some(r=>externalMaterial(t.get(r.id)))
    }
    const lease=state(t,runKey(run.id)).data
    let receipt
    if(isWrite(name,args)&&value?.status==='unknown'){
      setState(t,lease.key,{...lease,pending:[operationId]})
      update(t,w,{status:'reconciling'})
      t.log({...event,result:'unknown'})
      return {unknown:true,value:{error:'unknown',reason:'pending_receipt',message:'正在核对操作回执',operationId,retryable:false}}
    }
    if(isWrite(name,args)&&!value?.error&&!value?.unchanged||value?.quarantine){
      receipt=value.operationId??operationId
      const item=committed(t,w.id,receipt)
      check(item,'没有找到对应的提交记录','conflict')
      const related=value.refs??[ref(item.target)]
      check(valid(t,related,run.purpose),'回执对应的资料已经变化','expired')
      if(!item.entry)setState(t,'effect/'+receipt,{status:'committed',workId:w.id,runId:item.event.runId,
        targetId:item.target.id,version:item.target.v,refs:related,requestId:run.delivery.requestId,
        outcome:value.quarantine?'quarantined':'committed'})
      if(value.duplicate)run.duplicates++
    }
    const receipts=receipt?union([receipt],Array.from(t.changed.values()).filter(e=>
      e.workId===w.id&&e.runId===run.id&&e.result==='committed'&&e.after&&e.operationId).map(e=>e.operationId)):[]
    if(receipt||wait||pins||untrusted!==lease.untrusted||!sameRefs(refs,run.refs)){
      setState(t,lease.key,{...lease,refs,untrusted,pins:pins??lease.pins,wait:wait??lease.wait,
        effects:lease.effects||!!receipt,receipts:union(lease.receipts,receipts)})
    }
    if(existing||['get_work','checkpoint','request_wait'].includes(name))t.log({...event,result:value?.error?'denied':existing?'duplicate':isWrite(name,args)?'committed':'ok'})
    // Publish the lease and its in-memory guard together, before a queued
    // poll can observe the new revision with the old run.refs.
    const applyRunState=()=>{
      run.version=version
      run.refs=refs
      if(name==='read_evidence'&&!value?.error)run.read.add(args.id)
      run.untrusted=untrusted
      if(wait)run.wait=wait
      if(pins)run.pins=pins
      run.receipts=union(run.receipts,receipts)
    }
    t.onCommit?.(applyRunState)
    return {value,applyRunState:t.onCommit?undefined:applyRunState}
  }
  async function call(run,event){
    if(run.signal?.aborted)return {error:'expired',reason:'run_aborted',message:'工作已停止',retryable:false}
    run.toolCalls++
    return runKeyedSerializedOperation(queues,run.id,async()=>{
      try{
        if(event.name==='invoke'&&['prism:search','prism:open'].includes(event.args?.id)){
          const {id,version}=event.args
          await tx(t=>{
            guard(t,run)
            const disabled=t.get('policy')?.data.disabledTools??[]
            check(search&&version===1&&run.kind==='chat'&&!run.wait&&
              !disabled.includes('invoke')&&!disabled.includes(id),'未启用这个外部入口','denied',{reason:'search_disabled',retryable:false})
          })
          const result=await search({event,run,guard})
          await tx(t=>{
            guard(t,run)
            const lease=state(t,runKey(run.id)).data
            setState(t,lease.key,{...lease,untrusted:true})
            if(t.onCommit)t.onCommit(()=>{run.untrusted=true})
          })
          run.untrusted=true
          progressed(run,hash([event.name,event.args]))
          return result
        }
        // Check both before submitting to the local CPU and again in tool()
        // after it returns. Model latency must not hold the single writer.
        let matches
        if(event.name==='search_memory'&&semantic&&run.input.tools.some(x=>x.name===event.name)){
          matches=await semantic.query(event.args?.query,()=>tx(t=>{
            guard(t,run)
            return !run.wait&&!t.get('policy')?.data.disabledTools?.includes(event.name)
          }),run.signal,t=>{guard(t,run);return memoryScope(t,run,event.args.type)})
        }
        const output=await computeTx(t=>tool(t,run,event,matches))
        output.applyRunState?.()
        if(output.unknown)run.abort.abort('unknown')
        if(output.value?.error)run.denials++
        else if(!output.value?.duplicate&&!output.value?.unchanged)progressed(run,hash([event.name,event.args]))
        return output.value
      }catch(err){
        const known=['denied','expired','invalid','conflict','extension','not_found','precondition_failed'].includes(err.code)
        const code=known?err.code:'unavailable'
        const reason=known?(err.reason??err.code):'unavailable'
        const targetId=errorTarget(event.name,event.args)??run.messageId
        const declaration=run.input.tools.find(x=>x.name===event.name)
        const keys=argKeys(event.args,declaration)
        run.denials++
        await tx(t=>t.log({operation:declaration?.name??'unknown_tool',
          workId:run.workId,runId:run.id,result:code,reason,
          ...(targetId?{targetId}:{}),
          ...(event.name==='apply_change'&&userTypes.includes(event.args?.type)?{type:event.args.type}:{}),
          ...(known&&err.field?{field:err.field}:{}),argKeys:keys}))
        return {error:code,reason,message:known?err.message:'这项操作没有完成',
          ...(known&&err.field?{field:err.field}:{}),hint:known?(err.hint??err.message):'请稍后再试',
          retryable:err.retryable??['invalid','conflict','not_found'].includes(code)}
      }
    })
  }
  function finish(t,run,result){
    const w=guard(t,run)
    const reconciled=reconcileGuardRefs(t,run.refs,run.conversationId,run.purpose)
    if(reconciled.dropped){
      const mark=()=>{run.dismissedProposal=true}
      if(t.onCommit)t.onCommit(mark)
      else mark()
    }
    const refs=reconciled.refs
    const maintenance=run.kind==='tidy'?applyReflection(t,run,result.text,clock(),hash):[]
    const receipts=union(w.data.receipts,state(t,runKey(run.id)).data.receipts,run.receipts,maintenance)
    const outcome=evaluate(t,w,run,receipts,result.text,o=>visible(t,o,run.purpose))
    const status=run.wait?'waiting':outcome.missing.length?'paused':'completed'
    if(run.kind==='chat'){
      const pins=run.pins.filter(id=>refs.some(r=>r.id===id)).slice(-16)
      const anchors=advance(run.input.anchors,w,t.get(run.messageId))
      const {contextKeys,coreRefs}=run.input
      const contextIds=new Set(run.input.contextIds)
      if(run.reuse){
        // Never turn explicit evidence from an earlier turn into an editable
        // projection merely because it also appeared in this turn's prefix.
        const earlier=new Set(run.prior.contextIds)
        for(const r of run.prior.refs)if(!earlier.has(r.id))contextIds.delete(r.id)
      }
      const compactionGeneration=(run.prior?.compactionGeneration??0)+Number(result.compacted===true)
      setState(t,run.key,{sessionId:run.sessionId,refs,anchors,sequence:w.data.sequence,
        contextKeys:result.compacted?{page:contextKeys.page}:contextKeys,compactionGeneration,coreRefs,
        contextIds:[...contextIds].filter(id=>!run.read.has(id)&&!pins.includes(id)),
        turns:run.reuse?run.prior.turns+1:1,policy:run.policy,untrusted:run.untrusted,pins,
        compacted:!!result.compacted,needsRebuild:!!(run.dismissedProposal||reconciled.dropped||needsRebuild(run,result,status))})
    }
    const replyText=status==='waiting'&&run.wait?.question?run.wait.question:outcome.reply?result.text:null
    const dropNotes=new Set(),noteSources=[]
    for(const r of refs){
      const o=t.get(r.id)
      if(o?.type==='artifact'&&o.data.kind==='note_proposal'){
        dropNotes.add(o.id)
        for(const src of o.refs??o.data.refs??[])if(src?.id)noteSources.push(src)
      }
    }
    const waitRefs=dropNotes.size?dedupe([
      ...refs.filter(r=>!dropNotes.has(r.id)),
      ...noteSources.filter(r=>validRef(t,r,run.purpose,visible)),
    ]):refs
    if(status!=='paused'&&replyText&&run.conversationId){
      const citations=refs.filter(r=>run.read.has(r.id)&&['record','wiki','claim','topic','question','answer','experience'].includes(t.get(r.id)?.type))
      // A follow-up may legitimately advance a schedule it replies to, or
      // adopt/dismiss a note proposal. Keep the underlying sources pinned
      // without letting proposal status changes hide the assistant message.
      const mutable=new Set()
      for(const r of refs){
        const o=t.get(r.id)
        if(o?.type!=='artifact'||o.data.kind!=='plan'||o.data.status!=='draft')continue
        mutable.add(o.id)
        if(Array.isArray(o.data.slots))for(const slot of o.data.slots)if(slot?.id&&t.get(slot.id)?.type==='action')mutable.add(slot.id)
      }
      const historyRefs=waitRefs.map(r=>mutable.has(r.id)?{id:r.id}:r)
      t.put('message',{conversationId:run.conversationId,role:'assistant',text:replyText,replyTo:run.messageId,
        runId:run.id,workId:w.id,refs:citations,...(status==='waiting'&&run.wait?.form?{waitForm:run.wait.form}:{})},
        undefined,{author:'bot',workId:w.id,runId:run.id,refs:historyRefs})
    }
    update(t,w,{status,...run.wait,receipts,refs:run.wait?waitRefs:w.data.refs,artifacts:outcome.artifacts,
      missing:run.wait?[]:outcome.missing,reason:run.wait?null:outcome.reason})
    t.log({operation:'codex.finish',result:status,workId:w.id,runId:run.id,trigger:label[run.kind],
      usage:{...result.usage,measurement:result.usage?'reported':'unknown',model:result.model??null,
        ...metrics(run)}})
    return status
  }
  async function forget(id){
    if(!id)return
    sessions.delete(id)
    if(cleaning.has(id))return cleaning.get(id)
    const cleanup=bounded(Promise.resolve().then(()=>runner.forget(id)),cleanupMs)
      .catch(()=>report('session_cleanup_deferred')).finally(()=>cleaning.delete(id))
    cleaning.set(id,cleanup)
    return cleanup
  }
  async function execute(run,abort){
    let timeout,keep=false
    function watch(){
      const remaining=run.progress+stallMs-clock()
      if(remaining<=0)abort.abort('stalled')
      else timeout=setTimeout(watch,remaining)
    }
    if(run.kind==='chat')watch()
    else timeout=setTimeout(()=>abort.abort('timeout'),backgroundMs)
    try{
      if(!run.reuse&&run.prior?.sessionId)await forget(run.prior.sessionId)
      for(;;){
        await tx(t=>guard(t,run))
        const {instructions,tools,text,images}=run.input
        const output=await cancellable(()=>runner.turn({instructions,tools,text,images,runId:run.id,sessionId:run.sessionId,reuse:run.reuse,
          signal:abort.signal,onTool:event=>call(run,event),onDelta:delta=>{
            if(run.kind==='chat'&&typeof delta==='string'&&delta&&!abort.signal.aborted)void tx(t=>{
              guard(t,run)
              if(delta.trim()){
                progressed(run)
                run.firstDeltaMs??=Math.max(0,clock()-run.started)
              }
              return ++run.seq
            }).then(async seq=>{
              if(!abort.signal.aborted)try{
                await emit({type:'delta',seq,runId:run.id,workId:run.workId,conversationId:run.conversationId,text:delta})
              }catch{}
            }).catch(err=>{
              run.abortSource='delta'
              run.abortDetail=err?.reason??err?.code??'error'
              abort.abort('stale')
            })
          }}),abort.signal)
        if(output.missing&&run.reuse){
          run.reuse=false
          run.rebuilt=true
          sessions.delete(run.sessionId)
          run.sessionId=randomUUID()
          run.input=await tx(t=>{
            const input=assemble(t,guard(t,run),run.prior,{visible,now:clock(),fresh:true})
            const lease=state(t,runKey(run.id)).data
            const refs=dedupe([...run.refs,...input.refs])
            setState(t,lease.key,{...lease,refs,untrusted:lease.untrusted||input.untrusted})
            if(t.onCommit)t.onCommit(()=>{run.refs=refs;run.untrusted ||= input.untrusted})
            return {...input,refs}
          })
          run.refs=run.input.refs
          run.untrusted ||= run.input.untrusted
          continue
        }
        check(!output.missing,'会话不可用')
        if(output.text?.trim())progressed(run)
        const status=await tx(t=>finish(t,run,output))
        keep=run.kind==='chat'&&!run.dismissedProposal&&!needsRebuild(run,output,status)
        if(keep)sessions.set(run.sessionId,{key:run.key,policy:run.policy})
        break
      }
    }catch(err){
      await tx(t=>{
        const w=t.get(run.workId)
        if(!w)return
        const current=w.data.runId===run.id&&w.data.status==='running'
        const cause=abort.signal.reason??(['denied','expired'].includes(err?.code)?err.code:current?'disconnected':'stale')
        if(current){
          const lease=state(t,runKey(run.id))?.data
          const receipts=union(w.data.receipts,lease?.receipts,run.receipts)
          const wait=lease?.wait??run.wait,refs=lease?.refs??run.refs
          const stalled=cause!=='disconnected'||receipts.length>0
          const reason=receipts.length?'有些操作已完成，请核对活动':cause==='timeout'?'后台工作超时':
            cause==='stalled'?'执行长时间没有进展，已暂停':stalled?'工作或资料已变化，已暂停':'消息已保存，执行器连接中断'
          const reconciledWait=wait?reconcileGuardRefs(t,refs,run.conversationId,run.purpose):null
          if(wait&&reconciledWait?.ok&&run.policy===policy(t)){
            update(t,w,{status:'waiting',...wait,refs:reconciledWait.refs,receipts})
          }else if(cause==='shutdown'&&!receipts.length){
            update(t,w,{status:'queued',runId:null,reason:'服务恢复后继续'})
          }else update(t,w,{status:stalled?'paused':'failed',reason,receipts})
        }
        t.log({operation:'codex.stop',result:current?t.get(w.id).data.status:'obsolete',reason:cause,workId:w.id,runId:run.id,
          ...(run.abortSource?{abortSource:run.abortSource,abortDetail:run.abortDetail}:{}),
          usage:{measurement:'unknown',...metrics(run)}})
      })
    }finally{
      clearTimeout(timeout)
      if(!keep)await forget(run.sessionId)
      live.delete(run.id)
      if(run.kind==='chat')wake()
    }
  }
  async function poll(){
    if(stopped)return
    const ready=live.size?true:await health()
    const {claims,obsolete}=await tx(t=>{
      const obsolete=[]
      for(const {abort,run} of live.values()){
        try{
          if(run.kind==='chat'&&clock()-run.progress>=stallMs){abort.abort('stalled');continue}
          guard(t,run)
          const reconciled=reconcileGuardRefs(t,run.refs,run.conversationId,run.purpose)
          if(reconciled.changed)persistReconciledRun(t,run,reconciled.refs,reconciled.dropped)
          const row=state(t,runKey(run.id))
          if(Date.parse(row.data.leaseUntil)<clock()+leaseMs/2)setState(t,row.data.key,{...row.data,leaseUntil:nowIso(clock()+leaseMs)})
        }catch(err){
          if(typeof err==='function')throw err
          run.abortSource='poll'
          run.abortDetail=err?.reason??err?.code??'error'
          abort.abort('stale')
        }
      }
      for(const [id,s] of sessions){
        if([...live.values()].some(({run})=>run.sessionId===id))continue
        const prior=state(t,s.key)?.data
        if(prior?.sessionId!==id||policy(t)!==s.policy||!threadRefs(t,prior))obsolete.push(id)
      }
      if(!ready&&!stopped)schedule(t,{now:clock(),visible})
      const claims=ready&&!stopped?select(t):[]
      // A cold replacement already retires its predecessor before opening.
      return {claims,obsolete:obsolete.filter(id=>!claims.some(run=>run.prior?.sessionId===id))}
    })
    await Promise.all(obsolete.map(forget))
    for(const run of claims){
      const abort=new AbortController()
      run.abort=abort
      run.signal=abort.signal
      if(stopped)abort.abort('shutdown')
      const promise=execute(run,abort).catch(()=>report('run_failed'))
      live.set(run.id,{abort,promise,run})
    }
  }
  function tick(){
    if(!ticking)ticking=poll().finally(()=>{ticking=null})
    return ticking
  }
  // A committed chat should not wait for the periodic maintenance interval.
  // If a poll was already in flight it may have missed the commit.
  function wake(){
    if(!timer||stopped||waking)return
    waking=Promise.resolve(ticking).catch(()=>{}).then(()=>{
      waking=null
      if(!stopped)return tick()
    }).catch(()=>report('tick_failed'))
  }
  function start(){
    if(timer)return
    stopped=false
    const cycle=()=>tick().catch(()=>report('tick_failed'))
    timer=setInterval(cycle,intervalMs)
    timer.unref()
    cycle()
  }
  async function idle(){
    if(ticking)await ticking
    await Promise.all([...live.values()].map(a=>a.promise))
  }
  async function stop(){
    stopped=true
    clearInterval(timer)
    timer=null
    if(ticking)await ticking
    for(const e of live.values())e.abort.abort('shutdown')
    await idle()
    await Promise.all([...sessions.keys()].map(forget))
  }
  function reconcileLive(t){
    for(const {run} of live.values()){
      const w=t.get(run.workId)
      if(!w||w.data.status!=='running'||w.data.runId!==run.id||w.v!==run.version||policy(t)!==run.policy)continue
      const reconciled=reconcileGuardRefs(t,run.refs,run.conversationId,run.purpose)
      if(reconciled.ok&&reconciled.changed)persistReconciledRun(t,run,reconciled.refs,reconciled.dropped)
    }
  }
  return {accept:(t,o)=>accept(t,o,{visible,now:clock(),lookDelay}),reconcileLive,start,stop,tick,wake,idle,enabled:!!runner.enabled,
    health}
}



