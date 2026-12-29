import {store} from './store.js'
import {textRange,literalPassage} from './domain.js'
import {microphone,stopVoice} from './voice.js'
import {ui,narrow,zone,dateText,pad,cn,when,dateKey,iso,localTime,el,div,para,note,flex,stack,icon,by,act,ib,main,soft,dialog,menu,editForm,choose,confirm,area,input,field,selected,check,select,types,titleOf,summary,ref,refs,resolve,excerpt,sources,matches,photo,picture,pickPhoto,pickFile,attachments,related,update,textVersions,drop,toast,fail} from './ui.js'

function media(data){
  return [...[data.photo,...(data.photos||[])].filter(Boolean).map(picture),...attachments(data)].filter(Boolean)
}
function savedDraft(key,object){
  const draft=store.draft(key)
  if(draft && object && draft.version!==object.v){
    toast('这篇手记在别处改过。先核对旧草稿，原文还在。')
  }
  return draft
}
export function capture(o,options={}){
  const already=document.querySelector('dialog.writer[open]')
  if(already){already.querySelector('textarea')?.focus();return}
  // Drafts started from a topic or collection belong to that page. Never
  // silently publish a draft that the user started in the quick writer.
  const parent=options.parent
  const key=parent?'record:in:'+parent.id:'record:'+(o?.id||'new')+(options.local?':local':'')
  const draft=savedDraft(key,o), a={...(draft?.data||o?.data)}
  const local=!!(o?.local||parent?.local||options.local)
  const d=dialog('','writer')
  d.setAttribute('aria-label',o?'编辑手记':'记一句')
  const text=area('手记正文',a.text,{class:'writing',spellcheck:false})
  const bar=div('wbar')
  const album=div('album')
  const photos=[a.photo,...(a.photos||[])].filter(Boolean)
  const files=[...(a.files||[])]
  let just=!!a.just, saved=false, timer, composing=false
  const origin=ib('book','摘录与补记',()=>{
    const occurred=input('发生时间',localTime(a.occurred?.start||a.occurred),'datetime-local')
    const quote=check('这是一段摘录',a.quote)
    const source=input('出自哪里？',a.source)
    editForm('摘录与补记',[quote,field('出处',source),field('发生时间',occurred),
      note('注明出处、标为摘录或补记发生时间，文中的约定就不会自动排进日程。')],async()=>{
      a.quote=selected(quote)
      a.source=source.value.trim()||undefined
      if(occurred.value!==localTime(a.occurred?.start||a.occurred))a.occurred=iso(occurred.value)
      changed()
      await persist()
    },'确定')
  },'icon-btn origin-choice')
  const heading=act('首行作题',(_,b)=>{
    b.setAttribute('aria-pressed',String(b.getAttribute('aria-pressed')!=='true'))
    changed()
    text.focus()
  },'btn plain heading-choice',{'aria-pressed':String(!!a.firstLineTitle)})
  const data=()=>{
    const firstLineTitle=!heading.hidden&&heading.getAttribute('aria-pressed')==='true'
    return {...a,firstLineTitle,title:firstLineTitle?text.value.split('\n')[0].trim():a.firstLineTitle?undefined:a.title,
      text:text.value,zone:a.zone||zone,just,photo:photos[0],photos:photos.slice(1),files}
  }
  async function persist(){
    clearTimeout(timer)
    if(!saved)await store.setDraft(key,text.value||photos.length||files.length?{version:draft?.version??o?.v,data:data()}:null)
  }
  function changed(){
    syncHeading()
    clearTimeout(timer)
    timer=setTimeout(()=>persist().catch(fail),260)
  }
  function display(){
    album.replaceChildren()
    photos.forEach((url,i)=>album.append(act([photo(url),icon('x')],()=>{photos.splice(i,1);display();changed()},'remove-photo',{'aria-label':'移开第 '+(i+1)+' 张照片'})))
    files.forEach((f,i)=>album.append(act([f.name,icon('x')],()=>{files.splice(i,1);display();changed()},'btn soft')))
    album.hidden=!album.childElementCount
  }
  const quietHelp=local?'只留在本机，不自动排日程。':'不分析，不排日程，配对后仍会同步。'
  const privacy=el('p',{class:'note writer-privacy',role:'status',hidden:!just},quietHelp)
  const toggle=act('只记着',(_,b)=>{
    just=!just
    b.setAttribute('aria-pressed',String(just))
    changed()
    privacy.hidden=!just
  },'btn plain just',{'aria-pressed':String(just),title:quietHelp})
  const add=ib('image','照片',()=>pickPhoto(url=>{photos.push(url);display();changed()}))
  const mic=microphone(text)
  d.addEventListener('close',stopVoice)
  const attachment=ib('clip','附上文件',()=>pickFile((url,name)=>{files.push({url,name});display();changed()}))
  bar.append(add,attachment)
  bar.append(mic)
  function syncHeading(){
    const lines=text.value.split('\n')
    origin.setAttribute('aria-pressed',String(!!(a.quote||a.source||a.occurred)))
    heading.hidden=!!a.quote||!!(a.title&&!a.firstLineTitle)||!lines[0].trim()||!lines.slice(1).join('').trim()
  }
  syncHeading()
  bar.append(toggle)
  async function save(){
    if(composing || saved)return
    if(!text.value.trim()&&!photos.length&&!files.length){text.focus();return}
    clearTimeout(timer)
    if(o && draft && draft.version!==o.v){
      const existing=store.get(o.id)
      const dialogCompare=dialog('保留旧草稿','broad')
      dialogCompare.append(div('pair',para(existing?.data.text),para(text.value)),main('另存为手记',async()=>{
        const result=await store.save('record',{...data(), just:true},undefined,{local})
        saved=true
        await store.setDraft(key,null)
        dialogCompare.close();d.close();ui.go('notes',{id:result.id})
      }))
      return
    }
    try{
      let result
      if(parent){
        const current=store.get(parent.id)
        if(!current||current.v!==parent.v)throw Error('这页在别处改过，请收起后重新打开草稿。')
        const id=crypto.randomUUID()
        const records=await store.batch([
          {id,type:'record',data:data(),local},
          {id:parent.id,type:parent.type,expected:parent.v,local,refs:parent.refs,
            data:{...parent.data,members:[...parent.data.members||[],id]}}
        ],{consumeDraft:key})
        result=records[0]
      }else [result]=await store.batch([{type:'record',data:data(),id:o?.id,expected:o?.v,local,refs:o?.refs}],{consumeDraft:key})
      saved=true
      d.close()
      if(ui.page==='notes')ui.go('notes',{id:result.id})
      else if(!document.querySelector('.chat,.panel'))ui.render()
    }catch(err){
      if(saved)throw err
      changed()
      throw Error('文字还在这里。'+err.message)
    }
  }
  const leave=main('留下',save)
  leave.title=narrow.matches?'留下':'留下（Ctrl + Enter）'
  leave.setAttribute('aria-keyshortcuts','Control+Enter')
  const close=ib('x','收起',async()=>{await persist();d.close()})
  text.oninput=changed
  text.oncompositionstart=()=>{composing=true}
  text.oncompositionend=()=>{composing=false;changed()}
  text.onkeydown=e=>{
    if(e.key==='Enter'&&(e.ctrlKey||e.metaKey)&&!e.isComposing){e.preventDefault();leave.click()}
  }
  d.flush=persist
  const flush=()=>persist().catch(fail)
  document.addEventListener('visibilitychange',flush)
  window.addEventListener('pagehide',flush)
  d.cleanup=()=>{
    document.removeEventListener('visibilitychange',flush)
    window.removeEventListener('pagehide',flush)
    if(!saved)persist().then(()=>{
      if((parent&&ui.args.id===parent.id)||(ui.page==='notes'&&!store.list('record').length))ui.render()
    }).catch(fail)
  }
  d.append(div('tools split',flex(close,origin),local&&note('仅本机'),heading,leave))
  if(parent)d.append(para('放进'+types[parent.type]+'　'+summary(parent),'note writer-origin line-clamp'))
  d.append(text,album,privacy,bar)
  display()
  text.focus()
  text.setSelectionRange(text.value.length,text.value.length)
}

export function editKnowledge(type,o,extras={},after){
  const {local,...initial}=extras
  const a=o?.data||initial
  const topic=type==='topic'
  const title=input('题目',a.title,'text',{placeholder:topic?'主题名':'题目（可不填）'})
  const text=area('正文',a.text,{required:!topic,placeholder:topic?'主题简介（可选）':'正文'})
  const selectedRecord=topic&&!o&&a.members?.length===1&&store.get(a.members[0])
  const fields=[selectedRecord&&note('选中的手记　'+summary(selectedRecord)),field(topic?'主题名':'题目',title),field(topic?'关于这个主题':'正文',text)]
  const exception=area('也有例外',a.exception)
  if(['claim','wiki'].includes(type))fields.push(field('也有例外',exception))
  editForm(types[type],fields,async()=>{
    if(topic&&!title.value.trim()&&!o)throw Error('主题名还没写。')
    if(!topic&&!text.value.trim())throw Error('正文还没写。')
    if(!title.value.trim()&&!text.value.trim())throw Error('还没有写内容。')
    const data={...a,title:title.value.trim(),text:text.value}
    if(['claim','wiki'].includes(type))data.exception=exception.value
    const saved=await store.save(type,data,o?.id,{expected:o?.v,local:o?.local??local,refs:o?.refs})
    after?.(saved)
  })
  if(topic)title.focus()
  else text.focus()
}
function editMetadata(o){
  const title=input('题目',o.data.title)
  const first=check('首行作题',o.data.firstLineTitle)
  const canName=o.data.text?.includes('\n')&&o.data.text.split('\n')[0].trim()
  title.disabled=!!o.data.firstLineTitle
  first.onchange=()=>{title.disabled=selected(first);title.value=selected(first)?o.data.text.split('\n')[0].trim():o.data.firstLineTitle?'':o.data.title||''}
  const occurred=input('发生时间',localTime(o.data.occurred?.start||o.data.occurred),'datetime-local')
  const quote=check('这是一段摘录',o.data.quote)
  const source=input('出自哪里？',o.data.source)
  editForm('手记的来处',[field('题目',title),canName&&first,field('发生时间',occurred),quote,field('出处',source)],()=>update(o,{title:title.value,firstLineTitle:!!canName&&selected(first),occurred:iso(occurred.value),quote:selected(quote),source:source.value}))
}
function link(o){
  const kinds={related_to:'放在一起看',references:'引用',answers:'回答',supports:'支持',contradicts:'相反',inspired_by:'受到启发',part_of:'属于',continues:'接着上次',supersedes:'改了主意',contributes_to:'有所帮助'}
  const list=store.list().filter(x=>x.id!==o.id&&['record','direction','question','topic','action','method','experience','understanding','entry'].includes(x.type)&&!!x.local===!!o.local)
  choose('与哪一页有关？',list,target=>{
    const selectKind=select('联系',kinds,'related_to')
    const reason=input('为什么放在一起？')
    editForm('联系',[note(summary(o)),field('联系',selectKind),note(summary(target)),field('缘由',reason)],()=>store.save('relation',{kind:selectKind.value,from:o.id,to:target.id,status:'accepted',reason:reason.value,refs:[ref(o),ref(target)]},undefined,{local:o.local}))
  })
}
function addTo(o,type){
  const list=store.list(type).filter(x=>!!x.local===!!o.local && (!x.data.status||x.data.status==='active'))
  const entries=list.map(x=>{
    const members=x.data.members||[]
    const member=members.includes(o.id)
    return [(member?'移出　':'放进　')+summary(x),()=>update(x,{members:member?members.filter(id=>id!==o.id):[...members,o.id]})]
  })
  entries.unshift(['新的'+types[type],()=>{
    const title=input('叫什么？','','text',{required:true})
    editForm('新的'+types[type],[field('名字',title)],()=>store.save(type,{title:title.value.trim(),members:[o.id]},undefined,{local:o.local}))
  }])
  menu(types[type],entries)
}
function actions(o){
  const entries=[
    ['题目、日期和出处',()=>editMetadata(o)],
    ['放进主题',()=>addTo(o,'topic')],
    ['放进集合',()=>addTo(o,'collection')],
    ['与另一页联系',()=>link(o)],
    ['查看联系',()=>connections(o)],
    !o.local&&['写下疑问或理解',()=>menu('写下',['question','experience','method','understanding'].map(type=>[types[type],()=>editKnowledge(type,null,{refs:[ref(o)]})]))],
    ['历次修改',()=>textVersions(o)],
    ['查看活动',()=>ui.go('activity',{id:o.id})],
    !o.local&&['Prism 使用范围',()=>ui.rule(o)],
    ['移到回收站',()=>drop(o,()=>ui.go('notes'))],
    ['彻底删除',()=>confirm('彻底删除这篇手记？','历次正文和附件会一起清除，不能撤销。其他设备连上后才会清除，已有的备份或外发内容需要另行处理。','彻底删除',async()=>{await store.purge(o.id);ui.go('notes') }),'danger']
  ]
  menu('手记',entries)
}
function pair(o,r){
  const id=r.data.from===o.id?r.data.to:r.data.from
  const pointer=refs(r).find(x=>x.id===id)||{id}
  const other=resolve(pointer)
  if(!other)return
  return {other,pointer}
}
export function connections(o){
  const d=dialog('联系')
  const links=related(o)
  for(const r of links){
    const p=pair(o,r)
    if(p)d.append(act([note(dateText(p.other.created)),para(excerpt(p.pointer),'quote'),note(r.data.reason)],()=>{d.close();compare(o,p.other,r)},'src'))
  }
  if(!d.querySelector('.src'))d.append(note('暂无联系。'))
  d.append(soft('与另一页联系',()=>{d.close();link(o)}))
}
export function compare(left,right,r){
  const d=dialog('放在一起看','broad')
  d.append(div('pair compare',...[left,right].map(o=>stack(note(dateText(o.created)),media(o.data),para(o.data.text||summary(o)),act('打开原件',()=>{d.close();ui.open(o)})))))
  if(r){
    d.append(note(r.data.reason),flex(r.data.status==='candidate'&&soft('保留这条联系',async()=>{await update(r,{status:'accepted'});d.close()}),
      act('写下回答',()=>editKnowledge('answer',null,{refs:[ref(left),ref(right)]},d.closePanel)),
      act('这两页无关',async()=>{await update(r,{status:'rejected'});d.close()})))
  }
}
function echo(o){
  const r=related(o,'related_to').find(x=>refs(x).every(p=>!p.v||store.get(p.id)?.v===p.v)&&pair(o,x))
  if(!r)return
  const {other,pointer}=pair(o,r)
  const quote=excerpt(pointer)
  return el('section','echo',by(dateText(other.created)+(other.type==='question'?'，你问过自己':'，你写过')),
    act(para(Array.from(quote).length>200?Array.from(quote).slice(0,200).join('')+'…':quote,'quote'),()=>ui.open(other),'cite'),
    r.data.reason&&note(r.data.reason),div('acts',act('放在一起看',()=>compare(o,other,r)),act('这两页无关',()=>update(r,{status:'rejected'}))))
}
// DOM selections are UTF-16 offsets. Anchors use raw Unicode code points of a specific revision.
function anchor(o,p,prefix){
  const selection=getSelection()
  if(selection?.rangeCount&&!selection.isCollapsed&&p.contains(selection.anchorNode)&&p.contains(selection.focusNode)){
    const span=selection.getRangeAt(0), before=span.cloneRange()
    before.selectNodeContents(p)
    before.setEnd(span.startContainer,span.startOffset)
    const start=Array.from(prefix+before.toString()).length
    return {...ref(o),start,end:start+Array.from(span.toString()).length}
  }
  return ref(o)
}
function reading(o,passage){
  const data=o.data
  const prefix=data.firstLineTitle&&data.title&&data.text.split('\n')[0].trim()===data.title?data.text.match(/^[^\n]*\n+/)?.[0]||'':''
  const body=para(data.text.slice(prefix.length),data.quote?'quote cite':'own')
  if(passage?.start>120){
    const start=Math.max(textRange(prefix).end,passage.start)
    const part=textRange(data.text,start,passage.end)
    if(part.text&&part.end===passage.end){
      const target=el('mark','recall-hit',part.text)
      body.replaceChildren(data.text.slice(prefix.length,part.from),target,data.text.slice(part.to))
      requestAnimationFrame(()=>{if(target.isConnected)target.scrollIntoView({block:'center',behavior:'instant'})})
    }
  }
  const question=act([icon('prism'),'问 Prism'],()=>ui.ask(o,anchor(o,body,prefix)),'btn plain ask')
  question.onmousedown=e=>e.preventDefault()
  const date=dateText(data.occurred?.start||data.occurred||o.created)
  const head=el('header','',o.author==='bot'||['bot','assistant'].includes(data.originalAuthor)?by('Prism　'+date):note(date+(o.local?'　只在这台设备上':'')),data.title&&el('h1','display',data.title))
  return div('page scroll',
    div('tools',narrow.matches&&ib('back','回到手记',()=>ui.go('notes',{q:ui.args.q,cache:ui.args.cache})),!o.local&&!data.just&&question,ib('pen','修改',()=>capture(o)),ib('more','更多',()=>actions(o))),
    el('article','paper',head,media(data),body,(data.quote||data.source)&&note(data.source||date),sources(o),echo(o)))
}
export function notes(){
  const all=store.list('record').sort((a,b)=>b.created.localeCompare(a.created))
  if(!all.length){
    const draft=store.draft('record:new')
    const write=act([icon('pen'),draft?'接着写':'写一篇手记'],()=>capture(),'btn soft')
    const keys=el('span',{class:'note key-hint','aria-hidden':'true'},el('kbd','','Ctrl'),el('kbd','','N'))
    return div('wide scroll first-journal',el('h1','display','手记'),
      div('first-step',draft&&para('有未完成的草稿。'),
        flex(write,!narrow.matches&&keys)))
  }
  const q=input('查找手记',ui.args.q,'search',{'aria-label':'查找手记',enterkeyhint:'search',autocomplete:'off'})
  const rows=div('')
  const clear=()=>{
    q.value=''
    delete ui.args.id
    search()
    q.focus()
  }
  const reset=ib('x','清除搜索',clear)
  const find=div({class:'find notes-find',role:'search'},icon('search'),q,reset)
  const semantic=div('notes-semantic')
  const list=div('list scroll',find,semantic,rows)
  const pane=div('view',list)
  let serial=0,limit=60
  async function lookup(){
    const request=++serial
    semantic.replaceChildren(note('正在查找'))
    let response
    try{response=await store.recall(q.value.trim())}
    catch(e){if(request===serial&&list.isConnected){search();throw e}return}
    if(request!==serial||!list.isConnected)return
    delete ui.args.id
    search(response)
  }
  function search(response){
    serial++
    reset.hidden=!q.value
    ui.args.q=q.value
    ui.args.cache=response?.cache
    semantic.replaceChildren()
    if(q.value.trim()&&store.get('policy')?.data.disabledTools?.includes('search_memory')){
      semantic.append(note('助手检索已关闭，正在本机查找'))
    }else if(q.value.trim()&&(store.status.connected||response)){
      semantic.append(response?act('本机搜索',()=>search()):soft('按意思查找',lookup))
      if(response)semantic.append(note(response.retrieval==='hybrid'?'按意思和关键词':'仅匹配文字'))
      if(response?.semantic?.state==='indexing')semantic.append(note('索引尚未建完'))
      if(response?.semantic?.partial)semantic.append(note('部分长文只覆盖部分段落'))
      if(response?.stale)semantic.append(note('部分原件已变化，请同步后再查'))
      if(response?.more)semantic.append(note('已显示最相关的 32 条'))
    }
    const results=response?response.items.map(x=>x.item):all.filter(o=>matches(o,q.value))
    const current=results.find(o=>o.id===ui.args.id)||(!narrow.matches&&results[0])
    const grouped=[]
    let month=''
    const shown=results.slice(0,limit)
    const passageFor=o=>response?response.items.find(x=>x.id===o.id)?.passage:literalPassage(o.data.text,q.value)
    let currentPassage
    for(const o of shown){
      const date=new Date(o.created),k=dateKey(date).slice(0,7)
      if(!response&&month!==k){
        month=k
        grouped.push(div('month',(date.getFullYear()!==new Date().getFullYear()?date.getFullYear()+' 年 ':'')+cn(date.getMonth()+1)+'月'))
      }
      const hit=response?.items.find(x=>x.id===o.id)
      const passage=passageFor(o)
      if(current===o)currentPassage=passage
      const excerpt=passage?(passage.text?textRange(passage.text,0,75):textRange(o.data.text,passage.start,Math.min(passage.end,passage.start+75))).text:summary(o)
      const label=hit&&({semantic:'意思相近',hybrid:'文字和语义',lexical:'文字匹配',hint:'已有线索'})[hit.match]
      grouped.push(act([el('span','d num',pad(date.getDate())),div('grow',para(excerpt,''),hit&&note(dateText(o.created)+(label?' · '+label:''))),photo(o.data.photo,'')],()=>{
        if(!response||narrow.matches){ui.go('notes',{id:o.id,q:q.value,cache:response?.cache});return}
        ui.args.id=o.id
        search(response)
      },'item',{'aria-current':String(current?.id===o.id)}))
    }
    if(results.length>shown.length)grouped.push(soft('加载更多手记',()=>{limit+=60;search(response)}))
    rows.replaceChildren(...grouped)
    pane.querySelector('.page')?.remove()
    list.hidden=!!current&&narrow.matches
    if(current)pane.append(reading(current,currentPassage??passageFor(current)))
    if(!results.length){
      const retry=soft('换个词查找',()=>{q.focus();q.select()})
      const empty=div('first-step search-empty',el('p',{role:'status',class:'own'},'没找到相关的手记。'),flex(retry,act('看全部手记',clear)))
      if(narrow.matches)rows.append(empty)
      else pane.append(div('page scroll',empty))
    }
  }
  q.onkeydown=e=>{
    if(e.isComposing||e.keyCode===229)return
    if(e.key==='Escape'&&q.value){e.preventDefault();clear()}
    const first=rows.querySelector('.item')
    if(first&&e.key==='ArrowDown'){e.preventDefault();first.focus()}
    if(first&&e.key==='Enter'){e.preventDefault();first.click()}
  }
  rows.onkeydown=e=>{
    if(!e.target.matches('.item')||!['ArrowDown','ArrowUp'].includes(e.key))return
    e.preventDefault()
    const items=[...rows.querySelectorAll('.item')]
    const next=items.indexOf(e.target)+(e.key==='ArrowDown'?1:-1)
    if(next<0)q.focus()
    else items[next]?.focus()
  }
  q.oninput=()=>{delete ui.args.id;limit=60;search()}
  const cache=ui.args.cache
  const saved=cache&&store.restoreRecall(cache)
  search(saved)
  if(cache&&!saved)semantic.append(note('资料或权限已变化，请重新查找'))
  return pane
}

