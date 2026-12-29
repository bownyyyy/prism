import {microphone,stopVoice} from './voice.js'
import {assistantName,actionNames,describeWork,workGroups,workDetail,workState,replyKey,recoveryKey} from './work-ui.js'
import {store} from './store.js'
import {MAIN_CHAT,MAIN_CHAT_TITLE} from './workspace.js'
import {plan} from './today.js'
import {ui,narrow,zone,when,dateKey,dateText,ref,resolve,excerpt,summary,matches,sources,attachments,picture,pickPhoto,pickFile,el,div,para,note,icon,by,act,soft,ib,dialog,menu,field,input,area,editForm,flex,stack,fail,update,textVersions,toast,drop,choose,confirm} from './ui.js'

const primary=()=>store.get(MAIN_CHAT)||{id:MAIN_CHAT,type:'conversation',data:{title:MAIN_CHAT_TITLE}}
const conversation=id=>id===MAIN_CHAT?primary():store.get(id)
function sessions(){
  const recent=new Map()
  for(const x of store.list('message'))if(!recent.has(x.data.conversationId))recent.set(x.data.conversationId,x.created)
  const latest=c=>recent.get(c.id)||c.created
  return store.list('conversation').filter(o=>o.id!==MAIN_CHAT).sort((a,b)=>latest(b).localeCompare(latest(a)))
}
const inFlightDrafts=new Map()
const draftFor=key=>inFlightDrafts.has(key)?inFlightDrafts.get(key):store.draft(key)
async function saveDraft(key,value){
  // Switching panels must see edits immediately, even while native storage is busy.
  inFlightDrafts.set(key,value)
  try{await store.setDraft(key,value)}
  finally{if(inFlightDrafts.get(key)===value)inFlightDrafts.delete(key)}
}
function directory(id,select,mobile=false){
  const list=div('list scroll chat-directory')
  const query=input('查找话题或消息','','search')
  const find=div('find',icon('search'),query)
  const rows=div('chat-topics')
  const home=act([icon('prism'),MAIN_CHAT_TITLE],()=>select(MAIN_CHAT),'item conversation chat-home',{'aria-current':String(id===MAIN_CHAT)})
  list.append(home,find,rows)
  function redraw(){
    const topics=sessions()
    const q=query.value.trim()
    find.hidden=!q&&!topics.length&&!store.get(MAIN_CHAT)
    const hits=new Map()
    if(q)for(const m of store.list('message')){
      const key=m.data.conversationId
      if(!hits.has(key)&&matches(m,q))hits.set(key,m)
    }
    const items=topics.filter(c=>!q||matches(c,q)||hits.has(c.id))
    if(hits.has(MAIN_CHAT))items.unshift(primary())
    rows.replaceChildren()
    if(items.length)rows.append(para(q?'查找结果':'历史话题','note topics-label'))
    for(const c of items){
      const draft=draftFor('chat:'+c.id)
      const hit=hits.get(c.id)
      const preview=hit?.data.text
      rows.append(act([para(summary(c),''),preview?note(preview):draft&&note('草稿')],
        ()=>select(c.id,hit?.id),'item conversation',{'aria-current':String(id===c.id),title:c.data.title,'aria-label':c.id===MAIN_CHAT?'主对话中的消息':summary(c)}))
    }
    if(q&&!items.length)rows.append(para('没有找到相符的话题或消息。','note topics-label'))
  }
  query.oninput=redraw
  list.redraw=redraw
  redraw()
  if(mobile)list.classList.add('phone-topics')
  return list
}
const associated=(type,id)=>store.list(type).filter(o=>o.data.conversationId===id)
const active=w=>!workState(w).ended||store.draft(recoveryKey(w.id))
const sendControl=(work,action,text,consumeDraft)=>store.batch([{type:'control',data:{workId:work.id,expected:work.v,action,text}}],{consumeDraft})
export function openWork(id){
  const work=store.get(id)
  if(!work||work.type!=='work')return toast('任务已移除')
  const w=workDetail(store,work)
  const d=dialog('任务详情')
  let flush
  const redraw=async()=>{await flush?.();if(d.open){d.close();openWork(id)}}
  const status=div('split',el('h3','sec',w.status),act('刷新',redraw))
  const links=(items,label)=>items.map(o=>o.available?act([div('grow',o.title,note(label(o))),icon('right')],()=>{
    const current=store.get(o.id)
    if(!current)return toast('原件不可用')
    for(const panel of document.querySelectorAll('dialog[open]'))panel.close()
    ui.open(current)
  },'nav'):note('原件不可用'))
  const controls=flex()
  const questions=stack()
  const write=action=>{
    if(flush){questions.querySelector('textarea')?.focus();return}
    const key=replyKey(work,action)
    const field=area(action==='reply'?'我的回答':'补充内容',draftFor(key)?.text||'',{required:true,rows:3})
    let timer,submitted=false,dirty=false
    function persist(){
      clearTimeout(timer)
      if(!submitted&&dirty){dirty=false;return saveDraft(key,field.value?{text:field.value}:null).catch(fail)}
    }
    flush=persist
    field.oninput=()=>{dirty=true;clearTimeout(timer);timer=setTimeout(persist,220)}
    d.addEventListener('close',persist,{once:true})
    const send=soft(action==='reply'?'发送回答':'发送补充',async()=>{
      if(!field.value.trim())return field.focus()
      stopVoice()
      clearTimeout(timer)
      field.readOnly=true
      try{await sendControl(work,action,field.value,key);submitted=true;d.close()}
      finally{field.readOnly=false}
    })
    questions.replaceChildren(field,flex(microphone(field),send))
    field.focus()
  }
  for(const action of w.actions){
    if(action==='reply')continue
    const label=action==='cancel'&&w.code==='reconciling'?'停止后续处理':actionNames[action]
    const commit=async()=>{await flush?.();await sendControl(work,action);d.close()}
    controls.append(act(label,()=>action==='amend'?write(action):action==='cancel'?
      confirm('停止后续处理？','已保存的内容会保留。','停止',commit):commit()))
  }
  const condition=w.wakeAt?'继续时间　'+when(w.wakeAt):w.event?'等待资料更新　'+w.event.title:''
  const history=el('details','work-history',el('summary','','执行记录 '+w.total+'　·　提交回执 '+w.receipts))
  let n=0
  function more(){
    const log=workDetail(store,work,n+20)
    for(const e of log.events.slice(n)){
      history.append(para(e.title),note([when(e.at),e.usage?.model,e.usage?.totalTokens&&e.usage.totalTokens+' Token'].filter(Boolean).join(' · ')))
      if(e.undoable)history.append(act('撤销这次修改',async()=>{await store.undo(e.operationId);d.close()}))
    }
    n+=20
    if(n<log.total)history.append(act('更早的记录',(_,b)=>{b.remove();more()}))
  }
  more()
  d.append(stack(status,!store.status.connected&&note('离线，操作将在连接后同步'),w.ask&&el('h3','title',w.question),
    w.reason&&note(w.reason),condition&&note(condition),w.expiresAt&&note('等待截止　'+when(w.expiresAt)),
    w.recovery&&stack(para(w.recovery.text||''),act('已核对，移除提示',async()=>{await store.setDraft(recoveryKey(id),null);d.close();ui.render()})),
    w.older.map(old=>el('details','work-history',el('summary','','旧版未发送草稿 · 版本 '+old.v),
      para(old.text,'own'),act('移除这份草稿',async()=>{await store.setDraft(old.key,null);await redraw()}))),
    questions,controls,w.instructions&&stack(note('我的要求'),para(w.instructions,'own')),
    w.updates.map(x=>stack(note(x.label),para(x.text,'own'))),w.goal&&note('目标　'+w.goal),
    w.expected&&note('完成条件　'+w.expected),w.missing&&note('尚缺　'+w.missing),
    links(w.artifacts,o=>o.verified?'已核对提交 · 版本 '+o.v:o.current?'成果':'版本已变 · 查看最新'),
    links(w.replies,()=>'回复'),links(w.sources,o=>o.current?'依据':'原件已更新'),w.total>0&&history))
  if(w.actions.includes('reply'))write('reply')
  d.cleanup=store.subscribe(stream=>{
    if(stream)return
    const latest=store.get(id)
    if(!latest){d.close();return}
    if(latest.v!==w.v||store.pendingControls().has(id)!==w.pending){
      status.firstChild.textContent='任务已变化，请刷新'
      for(const b of d.querySelectorAll('button'))if(controls.contains(b)||questions.contains(b))b.disabled=true
    }
  })
}
export function workPanel(id){
  const d=dialog('交办的事'),query=input('搜索任务或问题','','search')
  const body=stack(),limits={},open={}
  d.append(query,body)
  function redraw(){
    const groups=workGroups(store,{conversationId:id,q:query.value,limits,open})
    body.replaceChildren()
    for(const g of groups){
      const caption=g.title+'  '+g.total
      const header=query.value.trim()?el('h3','sec',caption):act([div('grow',caption),g.expanded?'收起':'展开'],()=>{
        open[g.id]=!g.expanded;redraw()
      },'nav',{'aria-expanded':String(g.expanded)})
      body.append(header)
      for(const w of g.items)body.append(act([div('grow',w.question||w.title,note(w.status+' · '+when(w.updated))),icon('right')],()=>openWork(w.id),'nav'))
      if(g.expanded&&g.items.length<g.total)body.append(soft('显示更多',()=>{limits[g.id]=g.items.length+10;redraw()}))
    }
    if(!groups.length)body.append(note(query.value?'没有找到相关任务':'暂无任务'))
  }
  query.oninput=redraw
  d.cleanup=store.subscribe(stream=>{if(!stream)redraw()})
  redraw()
}
export function artifact(o){
  const a=o.data
  const edit=()=>{
    const title=input('题目',a.title),text=area('正文',a.text)
    editForm('修改成果',[field('题目',title),field('正文',text)],async()=>{await update(o,{title:title.value,text:text.value})})
  }
  const view=a.viewId&&store.get(a.viewId)
  const heading=a.text?.match(/^#{1,6}\s+([^\n]+)\n+/)
  const body=heading&&heading[1].trim()===a.title?.trim()?a.text.slice(heading[0].length):a.text
  return div('artifact',o.author==='bot'?by('Prism　'+(a.title||'成果')):note(a.title||'成果'),body&&para(body),sources(o),attachments(a),
    a.kind==='plan'&&a.slots?.length>0&&plan(a.slots,o),
    view&&soft('打开'+summary(view),()=>ui.go('collection',{id:view.data.collectionId,viewId:view.id})),
    flex(act('修改',edit),a.text&&act('另存为手记',async()=>{
      const saved=await store.save('record',{text:a.text,title:a.title,just:true,originalAuthor:'bot',source:'Prism　'+when(o.created)})
      ui.go('notes',{id:saved.id})
    }),act('历次修改',()=>textVersions(o))))
}
function message(o,reply,artSources){
  const a=o.data, parent=a.replyTo&&store.get(a.replyTo)
  const isUser=a.role==='user'
  const refs=a.refs||o.refs||[]
  const shown=!isUser&&a.workId&&artSources.get(a.workId)||new Set()
  const cited=refs.filter(r=>!shown.has(r.id)&&resolve(r)?.type!=='attachment')
  const messageSources=sources({...o,refs:cited,data:{...o.data,refs:cited}})
  const media=refs.map(resolve).filter(x=>x?.type==='attachment').map(x=>[picture(x.data.photo),attachments(x.data)])
  const quote=parent&&isUser&&act('回复　'+summary(parent),()=>ui.open(parent),'note line-clamp')
  const actions=()=>menu(when(o.created),[
    ['回复',()=>reply(o)],
    a.workId&&['查看任务',()=>openWork(a.workId)],
    a.text?.trim()&&['另存为手记',async()=>{
      const saved=await store.save('record',{text:a.text,just:true,originalAuthor:a.role,source:isUser?undefined:'Prism　'+when(o.created)})
      ui.go('notes',{id:saved.id})
    }],
    ['查看经过',()=>ui.go('activity',a.workId?{workId:a.workId}:{id:o.id})],
    ['删除这条消息',()=>confirm('彻底删除这条消息？','消息和依赖它的回复与成果将被清除。无法撤销。','彻底删除',()=>store.purge(o.id)),'danger']
  ])
  return div('utterance '+(isUser?'mine':'theirs'),div(isUser?'me':'bot',
    !isUser&&by(assistantName(store)),quote,media,picture(a.photo),attachments(a),para(a.text,'bubble-text'),messageSources),
    ib('more','消息操作',actions,'icon-btn message-more'))
}
function layoutComposer(section,id,source,side=false){
  const key='chat:'+id+(source?':'+source.id:'')
  const legacy='chat:new'+(source?':'+source.id:'')
  const draft=draftFor(key)||{}
  const box=div('talk scroll')
  const areaBox=div('compose-wrap')
  const attached=div('attached')
  const text=area(side?'就此页提问':'给 Prism 发消息',draft.text,{'aria-label':side?'问 Prism':'给 Prism 的话',rows:1})
  const nearEnd=()=>box.scrollHeight-box.clientHeight-box.scrollTop<72
  const jump=ib('up','回到最新',()=>{box.scrollTop=box.scrollHeight;jump.hidden=true},'icon-btn jump-latest')
  jump.hidden=true
  box.onscroll=()=>{jump.hidden=nearEnd()}
  const connection=div({class:'chat-connection',role:'status'})
  let shown=60,target=side?null:ui.args.message
  let replyTo=draft.replyTo, file=draft.file, timer, sending=false, lastRender='', targetWork
  const persist=async()=>{
    clearTimeout(timer)
    if(!sending)await saveDraft(key,text.value||replyTo||file?{text:text.value,replyTo,file}:null)
  }
  function fit(){
    const follow=nearEnd()
    text.style.height='auto'
    text.style.height=Math.min(text.scrollHeight,Math.max(80,innerHeight*.24))+'px'
    submit.disabled=sending||(!text.value.trim()&&!file)
    if(follow)box.scrollTop=box.scrollHeight
  }
  function changed(){
    clearTimeout(timer)
    timer=setTimeout(()=>persist().catch(fail),300)
    fit()
  }
  const running=()=>{
    const work=id?associated('work',id):[]
    return work.find(w=>w.data.status==='running')||work.find(w=>w.data.status==='queued')
  }
  const setReply=o=>{replyTo=o.id;redrawAttachment();changed();text.focus()}
  function redrawAttachment(){
    attached.replaceChildren()
    if(id===MAIN_CHAT&&draftFor(legacy)&&!text.value&&!file&&!replyTo)attached.append(act('恢复旧草稿',async()=>{
      const old=draftFor(legacy)
      if(!old||text.value||file||replyTo)return
      text.value=old.text||''
      replyTo=old.replyTo
      file=old.file
      await persist()
      await saveDraft(legacy,null)
      redrawAttachment()
      fit()
      text.focus()
    }))
    if(source&&source.start!=null)attached.append(note('选段　'+excerpt(source).slice(0,60)))
    if(replyTo&&!store.get(replyTo))replyTo=null
    if(file?.ref&&!resolve(file.ref))file=null
    if(replyTo)attached.append(flex(note('回复　'+summary(store.get(replyTo))),ib('x','取消回复',()=>{replyTo=null;redrawAttachment();changed()})))
    if(file)attached.append(flex(note(file.name),ib('x','移开附件',()=>{file=null;redrawAttachment();changed()})))
    if(targetWork)attached.append(act('补充当前 · 改为排队',()=>{targetWork=null;redrawAttachment()},'btn soft',{'aria-pressed':'true'}))
    else if(running()&&!source&&!file&&!replyTo)attached.append(act('排队发送 · 改为补充当前',()=>{targetWork=running();redrawAttachment()},'btn soft',{'aria-pressed':'false'}))
    attached.hidden=!attached.childElementCount
  }
  const attach=()=>menu('附上材料',[
    ['照片',()=>pickPhoto(url=>{file={name:'照片',url,photo:true};redrawAttachment();changed()})],
    ['文件',()=>pickFile((url,name)=>{file={name,url};redrawAttachment();changed()})],
    ['手记',()=>choose('手记',store.list('record').filter(o=>!o.local&&!o.data.just),o=>{file={name:summary(o),ref:ref(o)};redrawAttachment();changed()})]
  ])
  async function send(){
    if(sending||(!text.value.trim()&&!file))return
    stopVoice()
    sending=true
    submit.disabled=true
    clearTimeout(timer)
    const body=text.value
    text.readOnly=true
    try{
      const changes=[]
      const conversationId=id
      const refs=source?[source]:[]
      if(file?.ref)refs.push(file.ref)
      else if(file){
        const aid=crypto.randomUUID()
        changes.push({id:aid,type:'attachment',data:{title:file.name,...(file.photo?{photo:file.url}:{files:[file]})}})
        refs.push({id:aid,v:1})
      }
      if(targetWork){
        if(source||file||replyTo)throw Error('补充仅支持文字，请改为排队发送或移除引用和附件')
        await sendControl(targetWork,'amend',body,key)
      }else{
        const data={conversationId,role:'user',text:body,refs,zone,mode:'queue',replyTo}
        changes.push({type:'message',data,refs})
        await store.batch(changes,{consumeDraft:key})
      }
      text.value=''
      text.style.height=''
      file=null;replyTo=null;targetWork=null
      if(!section.isConnected)return
      redrawAttachment()
      refresh(true)
      text.focus()
    }finally{
      sending=false
      text.readOnly=false
      if(section.isConnected)fit()
    }
  }
  const submit=ib('up','发送',send,'send')
  const composer=div('composer',ib('clip','附上材料',attach),text,microphone(text),submit)
  text.oninput=changed
  text.onkeydown=e=>{
    if(e.key==='Enter'&&!e.isComposing&&e.keyCode!==229&&!e.shiftKey&&(!narrow.matches||e.ctrlKey||e.metaKey)){e.preventDefault();submit.click()}
  }
  function connectionHint(paired,connected,bot){
    connection.replaceChildren()
    connection.hidden=!!(paired&&connected&&bot)
    if(!paired)connection.append(note('未配对，消息将在配对后发送。'),act('配对服务器',()=>ui.pair?ui.pair():ui.go('settings'),'link-pair'))
    else if(!connected)connection.append(note('离线，消息将在联网后发送。'),act('重新连接',()=>store.sync(),'link-pair'))
    else if(!bot)connection.append(note('Codex 未连接，消息将排队等待。'))
  }
  function refresh(force,prepend=false){
    if(!section.isConnected)return
    const messages=id?store.transcript(id):[]
    const jobs=id?associated('work',id).filter(active):[]
    const stream=store.streams?.[id]||''
    const {paired,connected,bot}=store.status
    const token=JSON.stringify([messages.map(ref),jobs.map(ref),paired,connected,bot,[...store.pendingControls()],assistantName(store)])
    if(force||lastRender!==token){
      const shouldScroll=!prepend&&(force||!lastRender||nearEnd())
      const before=box.scrollTop,oldHeight=box.scrollHeight
      lastRender=token
      const find=target?messages.findIndex(m=>m.id===target):-1
      if(find>=0)shown=Math.max(shown,messages.length-find+2)
      const visible=messages.slice(-shown)

      const artSources=new Map()
      for(const m of visible)if(m.type==='artifact'&&m.data.workId){
        const seen=artSources.get(m.data.workId)||new Set()
        for(const r of m.data.refs??[])seen.add(r.id)
        artSources.set(m.data.workId,seen)
      }
      const nodes=[]
      if(messages.length>shown)nodes.push(act('更早的对话',()=>{shown+=60;refresh(true,true)},'btn plain earlier-messages'))
      if(!messages.length&&!stream&&!jobs.length){
        if(side)nodes.push(note('发送时会引用当前内容。'))
        else if(id===MAIN_CHAT)nodes.push(div('chat-first',icon('prism'),el('h2','mark','Prism'),
          flex(soft('查找手记',()=>ui.go('notes')),soft('查看日程',()=>ui.go('today')),soft('相处方式',()=>ui.go('memory')))))
      }
      let day,found
      for(const m of visible){
        const date=dateKey(m.created)
        if(date!==day){
          nodes.push(para(date===dateKey(Date.now())?'今天':dateText(m.created),'note chat-date num'))
          day=date
        }
        const row=m.type==='message'?message(m,setReply,artSources):artifact(m)
        nodes.push(row)
        if(m.id===target)found=row
      }
      box.replaceChildren(...nodes)
      const live=div('bot streaming',by(assistantName(store)),para(stream,'bubble-text'))
      live.hidden=!stream
      box.append(live)
      const waiting=jobs.find(w=>workState(w).ask)||jobs.find(w=>w.data.status==='running')||jobs[0]
      areaBox.querySelector('.work-peek')?.remove()
      if(waiting){
        const w=describeWork(store,waiting)
        areaBox.prepend(div('work-peek',act([div('grow line-clamp',w.status+'　'+(w.question||w.title)),icon('right')],()=>openWork(w.id),'nav'),
          jobs.length>1&&act('全部 '+jobs.length,()=>workPanel(id))))
      }
      connectionHint(paired,connected,bot)
      redrawAttachment()
      box.scrollTop=shouldScroll?box.scrollHeight:before+(prepend?box.scrollHeight-oldHeight:0)
      if(found){
        found.classList.add('chat-result')
        found.scrollIntoView({block:'center'})
        target=null
      }
      jump.hidden=nearEnd()
    }else{
      const live=box.querySelector('.streaming')
      const follow=box.scrollHeight-box.clientHeight-box.scrollTop<72
      live.hidden=!stream
      live.querySelector('.bubble-text').textContent=stream
      if(follow)box.scrollTop=box.scrollHeight
    }
  }
  areaBox.append(jump,connection,attached,composer)
  section.append(box,areaBox)
  let scheduled=false
  section.stream=conversationId=>{
    if(id!==conversationId||scheduled)return
    scheduled=true
    requestAnimationFrame(()=>{
      scheduled=false
      const live=box.querySelector('.streaming')
      if(!section.isConnected||!live)return
      const follow=nearEnd()
      const stream=store.streams[id]||''
      live.hidden=!stream
      live.querySelector('.bubble-text').textContent=stream
      if(follow)box.scrollTop=box.scrollHeight
    })
  }
  section.refresh=refresh
  section.locate=messageId=>{target=messageId;refresh(true)}
  section.flush=()=>persist().catch(fail)
  requestAnimationFrame(()=>{
    refresh(true)
    fit()
    if(!narrow.matches&&section.isConnected&&!document.querySelector('dialog[open]'))text.focus()
  })
}
function setupPanel(section,source,id){
  if(!id||conversation(id)?.type!=='conversation')id=MAIN_CHAT
  const leave=()=>{
    stopVoice()
    section.flush?.()
    section.remove()
    document.querySelector('.ask')?.focus()
  }
  const object=resolve(source)
  if(!object){leave();return}
  const switchTo=async next=>{
    await section.flush()
    await store.setDraft('page-chat:'+source.id,next||null)
    if(!section.isConnected)return
    section.replaceChildren()
    setupPanel(section,source,next)
  }
  const title=summary(conversation(id))
  const header=el('header','',act([div('panel-context',by('正在看　'+summary(object).slice(0,12)),para(title,'')),icon('right')],()=>menu('当前话题',[
    id&&['在对话里打开',()=>ui.go('chat',{id})],
    id!==MAIN_CHAT&&['接入主对话',()=>switchTo(MAIN_CHAT)],
    sessions().length&&['历史话题',()=>choose('话题',sessions(),c=>switchTo(c.id),[id])]
  ]),'panel-switch',{'aria-label':'当前话题，'+title,'aria-haspopup':'dialog'}),ib('x','收起',leave))
  section.append(header)
  layoutComposer(section,id,source,true)
}
export function ask(o,source=ref(o)){
  if(o.local||o.data.just){toast('这一页没有交给 Prism。');return}
  const host=document.querySelector('.sheet')
  host.querySelector('.panel')?.flush?.()
  host.querySelector('.panel')?.remove()
  const panel=el('aside','panel')
  host.append(panel)
  setupPanel(panel,source,store.draft('page-chat:'+o.id))
  panel.querySelector('textarea')?.focus()
}
export function chat(){
  const section=div('chat')
  const selected=conversation(ui.args.id)
  const current=selected?.type==='conversation'?selected:primary()
  const id=current?.id
  const editable=current&&id!==MAIN_CHAT
  const select=async(next,message)=>{
    collapse()
    if(next===id){
      if(message)section.locate(message)
      else section.querySelector('textarea')?.focus()
      return
    }
    await section.flush()
    if(section.isConnected)ui.go('chat',{id:next,message})
  }
  const pane=div('view')
  let list
  const toggle=ib('grid','历史消息',()=>{
    if(narrow.matches||document.documentElement.dataset.large==='true'){
      const d=dialog('历史消息','topics-popup')
      d.append(directory(id,async(next,message)=>{d.close();await select(next,message)},true))
      return
    }
    if(list){collapse();return}
    list=directory(id,select)
    pane.prepend(list)
    toggle.setAttribute('aria-expanded','true')
    toggle.setAttribute('aria-label','收起历史消息')
    toggle.title='收起历史消息'
    list.querySelector('input:not([hidden])')?.focus()
  })
  toggle.setAttribute('aria-expanded','false')
  function collapse(){
    if(!list)return
    list.remove()
    list=null
    toggle.setAttribute('aria-expanded','false')
    toggle.setAttribute('aria-label','历史消息')
    toggle.title='历史消息'
    toggle.focus()
  }
  pane.onkeydown=e=>{
    if(e.key==='Escape'&&list){e.preventDefault();collapse()}
  }
  const options=()=>menu('对话',[
    ['交办的事',()=>workPanel(current?.id)],
    ['助手设置',()=>ui.go('memory')],
    ['使用范围',()=>ui.go('permissions')],
    ['持续委托',()=>ui.go('extensions',{type:'automation'})],
    editable&&['修改话题名',()=>{
      const title=input('话题名',current.data.title,'text',{required:true})
      editForm('修改话题名',[field('话题名',title)],()=>update(current,{title:title.value}))
    }],
    editable&&['移到回收站',()=>drop(current,()=>ui.go('chat'))]
  ])
  const title=el('h1','chat-name',editable?summary(current):act([icon('prism'),assistantName(store)],()=>ui.go('memory'),'profile-link',{'aria-label':'Prism 设置'}))
  section.append(div('chat-head',toggle,title,editable&&act('返回主对话',()=>select(MAIN_CHAT),'btn plain return-main'),
    act('任务',()=>workPanel(current?.id)),ib('gear','助手设置',()=>ui.go('memory'),'icon-btn settings-link'),ib('more','对话选项',options)))
  layoutComposer(section,id)
  const render=section.refresh
  let snapshot
  section.refresh=()=>{
    if(editable&&!store.get(id)){ui.go('chat');return}
    render()
    if(editable)title.textContent=summary(store.get(id))
    if(list){
      const next=JSON.stringify([!!store.get(MAIN_CHAT),sessions().map(ref)])
      if(snapshot!==next||list.querySelector('input').value)list.redraw()
      snapshot=next
    }
  }
  pane.append(section)
  return pane
}

