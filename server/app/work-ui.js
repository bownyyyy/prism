// Shared by the browser and the native Windows presentation model. Keep
// question, passive wait, pending-device action and durable work distinct.
export const sections=[
  ['reply','等我回答'],['active','正在处理'],['waiting','等待条件'],
  ['paused','暂停与失败'],['background','后台整理'],['history','已结束']
]
export const actionNames={reply:'回答',amend:'补充或改口',pause:'暂停',resume:'继续',cancel:'停止'}
const labels={queued:'排队中',running:'正在处理',waiting:'等待中',failed:'未完成',paused:'已暂停',
  completed:'已完成',cancelled:'已停止',reconciling:'核对操作中'}
const kinds={chat:'对话请求',look:'查找手记关联',tidy:'整理记忆',automation:'定时委托'}
const formats={document:'文档',plan:'排期草案',view:'视图',compare:'对照表',timeline:'时间线',
  wiki:'知识页',collection:'集合',tool:'工具',skill:'技能',plugin:'插件',reply:'回复',result:'回复或有效成果',maintenance:'后台整理'}
const names=xs=>[...new Set(xs)].filter(Boolean).map(x=>formats[x]||x).join('、')
const clip=(s,n=92)=>Array.from(String(s||'').slice(0,2*n).replace(/\s+/g,' ').trim()).slice(0,n).join('')
export const replyKey=(w,action)=>'work:'+w.id+':'+w.v+':'+action
export const recoveryKey=id=>'work-recovery:'+id
export const assistantName=store=>clip(store.get('soul')?.data.name,24)||'Prism'
export function indexState(semantic){
  if(!semantic||semantic.state==='disabled')return '未启用语义检索'
  if(semantic.state==='unavailable')return '语义服务暂不可用，仍可查关键词'
  const progress=semantic.ready+' / '+semantic.total
  if(semantic.state==='indexing')return '正在建立索引　'+progress
  if(semantic.partial)return '已索引 '+progress+'，其中 '+semantic.partial+' 条长文仅覆盖部分内容'
  return '已索引 '+semantic.ready+' 条资料'
}
export function workState(w,now=Date.now()){
  const d=w.data,s=d.status
  const waiting=s==='waiting',ended=s==='completed'||s==='cancelled'
  const expired=!!(waiting&&d.expiresAt&&Date.parse(d.expiresAt)<=now)
  const ask=!!(waiting&&d.question&&d.conversationId&&!expired)
  let status=labels[s]||'未知状态'
  if(ask)status='等我回答'
  else if(expired)status='等待已到期'
  else if(waiting&&d.wakeAt)status='等待时间'
  else if(waiting&&d.eventId)status='等待资料更新'
  else if(s==='reconciling'&&d.stopRequested)status='已停止后续工作，正在核对'
  const group=ended?'history':ask?'reply':waiting?'waiting':['paused','failed'].includes(s)?'paused':'active'
  const actions=[]
  if(ask)actions.push('reply')
  if(!expired&&['queued','running','waiting'].includes(s)){
    if(d.conversationId&&!ask)actions.push('amend')
    actions.push('pause')
  }
  if(['paused','failed'].includes(s))actions.push('resume')
  if(actions.length||s==='reconciling'&&!d.stopRequested)actions.push('cancel')
  const need=d.delivery
  const expected=need?names([...(need.kinds??[need.kind]),need.reply?'reply':null]):''
  return {group,status,ended,ask,actions,expected,missing:names(d.missing??[]),kind:kinds[d.kind]||'工作'}
}
export function describeWork(store,w,pending=store.pendingControls()){
  const d=w.data,state=workState(w)
  const initial=store.get(d.originMessageId||d.resumeFrom?.priorMessageId||d.messageId||d.sourceId||d.automationId)
  const title=clip(d.goal||initial?.data.title||initial?.data.text||state.kind)
  const recovery=store.draft(recoveryKey(w.id))
  const background=['look','tidy'].includes(d.kind)
  if(background&&!state.ended&&state.group==='active'&&d.status!=='reconciling')state.group='background'
  const action=pending.get(w.id)
  if(action){
    state.actions=[]
    state.status=(actionNames[action]||'操作')+'待同步'
    state.ask=false
  }
  if(recovery&&!action){state.group='paused';state.status='上次操作未提交'}
  return {id:w.id,v:w.v,updated:w.updated,title,...state,pending:!!action,
    question:state.ask?d.question:'',reason:recovery?.reason||d.reason,wakeAt:d.wakeAt,expiresAt:d.expiresAt,
    conversationId:d.conversationId,background,code:d.status}
}
export function workGroups(store,{q='',conversationId,limits={},open={}}={}){
  const pending=store.pendingControls(),needle=q.trim().toLowerCase()
  const all=store.list('work').filter(w=>!conversationId||w.data.conversationId===conversationId)
  const groups=new Map(sections.map(([id,title])=>[id,{id,title,
    expanded:!!needle||(open[id]??!['background','history','waiting'].includes(id)),total:0,items:[]}]))
  for(const w of all){
    const row=describeWork(store,w,pending)
    if(needle&&![row.title,row.status,row.reason,row.question,row.kind].some(s=>s?.toLowerCase().includes(needle)))continue
    const group=groups.get(row.group)
    group.total++
    if(group.expanded&&group.items.length<(limits[group.id]??5))group.items.push(row)
  }
  return [...groups.values()].filter(g=>g.total)
}
const operation={create:'新增',update:'修改',remove:'移除',undo:'撤销',search_memory:'查找资料',
  read_evidence:'读取原件',follow_links:'查看联系',get_day_context:'查阅日程',discover:'查找工具',
  describe:'查看工具',invoke:'调用工具',checkpoint:'记录进度',get_work:'核对进度',request_wait:'登记等待',
  apply_change:'保存修改',record_decision:'记录决定','codex.start':'开始处理','codex.finish':'本轮结束',
  'codex.stop':'停止执行','codex.recover':'恢复执行','codex.reconcile':'核对前次结果'}
const result={committed:'已提交',ok:'已记录',read:'已读取',denied:'未获准',failed:'失败',unknown:'结果待核对',
  conflict:'版本冲突',invalid:'无效',obsolete:'已失效',duplicate:'已处理',expired:'已过期',...labels}
export function eventTitle(e){
  const name=operation[e.operation]||e.operation
  return [name,e.retrieval==='hybrid'?'语义与文字':e.retrieval==='lexical'?'文字与线索':'',result[e.result]||e.result].filter(Boolean).join('  ·  ')
}
export function workDetail(store,w,limit=20){
  const row=describeWork(store,w),d=w.data
  const history=store.activities(w.id)
  const events=history.filter(e=>e.type!=='work').map(e=>({...e,title:eventTitle(e)}))
  const request=store.get(d.originMessageId||d.resumeFrom?.priorMessageId||d.messageId||d.sourceId||d.automationId)
  const updates=history.filter(e=>e.author==='user'&&e.type==='message'&&e.targetId!==request?.id)
    .map(e=>store.get(e.targetId)).filter(Boolean).reverse()
    .map(m=>({id:m.id,label:m.data.mode==='reply'?'我的回答':'补充或改口',text:m.data.text}))
  const seen=new Set([request?.id,w.id,d.conversationId])
  const summarize=(x,o)=>({id:x.id,v:x.v,available:!!o,current:!!o&&(!x.v||x.v===o.v),
    title:o?clip(o.data.title||o.data.text||o.data.files?.[0]?.name||formats[x.kind]||'查看原件'):'原件不可用'})
  const artifacts=(d.artifacts??[]).map(x=>{
    seen.add(x.id)
    const verified=history.some(e=>!!x.operationId&&e.operationId===x.operationId&&e.targetId===x.id&&e.after===x.v&&e.result==='committed')
    const value=summarize(x,store.get(x.id))
    return {...value,verified:verified&&value.current}
  })
  const sources=[]
  for(const r of [...(request?.data.refs??[]),...(d.refs??[]),...history.flatMap(e=>e.refs??[])]){
    if(seen.has(r.id))continue
    seen.add(r.id)
    const o=store.get(r.id)
    if(!o||!['record','memory','question','answer','claim','wiki','topic','artifact','attachment','action','experience'].includes(o.type))continue
    sources.push(summarize(r,o))
    if(sources.length>=24)break
  }
  const replies=store.list('message').filter(m=>m.data.workId===w.id&&m.data.role==='assistant').map(m=>summarize(m,m))
  const action=row.ask?'reply':'amend'
  const recovery=store.draft(recoveryKey(w.id))
  const draft=store.draft(replyKey(w,action))
  return {...row,request:request&&summarize(request,request),instructions:request?.data.text||request?.data.title||'',
    goal:d.goal,stopRequested:d.stopRequested,event:d.eventId&&summarize({id:d.eventId,v:d.eventVersion},store.get(d.eventId)),
    attempts:d.attempts??0,receipts:d.receipts?.length??0,artifacts,sources,replies,
    events:events.slice(0,limit),total:events.length,usage:events.find(e=>e.usage)?.usage,updates,
    draft:draft?.text||'',older:store.olderWorkDrafts(w),recovery}
}
