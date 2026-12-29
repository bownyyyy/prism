import {migration,eventLine,authors,friendly} from './review.js'
import {store} from './store.js'
import {pair,invitation} from './welcome.js'
import {call,native} from './native.js'
import {workPanel} from './chat.js'
import {assistantName,indexState} from './work-ui.js'
import {ui,zone,dateKey,dateText,time,when,iso,localTime,types,titleOf,summary,extensionTypes,enabled,description,el,div,para,note,icon,act,soft,ib,dialog,menu,field,input,area,select,choices,editForm,choose,confirm,flex,stack,update,check,selected,textVersions,tabs,download,toast} from './ui.js'

const row=(s,fn,sub)=>act([div('grow',s,sub&&note(sub)),icon('right')],fn,'nav',{'aria-label':s,'aria-description':sub||null})
const page=(title,...nodes)=>div('wide scroll',div('settings',div('head',el('h1','display',title),ib('back','返回',()=>ui.back())),nodes))
const section=(s,...nodes)=>stack(el('h2','sec',s),div('settings-list',nodes))
function appearance(){
  const prefs=store.draft('display')||{}
  const theme=select('配色',{auto:'随系统',light:'白天',dark:'夜里'},prefs.theme)
  const scale=select('字号',{'1':'标准','1.25':'放大','1.5':'大号','2':'两倍'},prefs.scale||1)
  editForm('阅读',[field('配色',theme),field('字号',scale)],async()=>{
    await store.setDraft('display',{theme:theme.value,scale:Number(scale.value)})
    ui.theme();ui.render()
  })
}
async function devices(){
  const items=await store.devices()
  const d=dialog('配对的设备')
  for(const x of items)d.append(flex(x.name,x.id===store.status.deviceId&&note('这台设备'),x.revoked?note('已吊销'):act('吊销',()=>confirm('吊销这台设备？','设备上的副本仍在，服务器会停止向它同步。','吊销',async()=>{await store.revoke(x.id);d.close()}))))
  d.append(soft('配对另一台设备',async()=>{
    await invitation()
  }))
}
function conflict(c){
  const d=dialog('两端都改过','broad')
  const pick=async v=>{await store.resolve(c.id,v);d.close()}
  d.append(note(c.reason),div('pair',stack(para('本机','sec'),description(c.local),soft('用本机这一版',()=>pick('local'))),stack(para('服务器','sec'),c.remote?description(c.remote):note('服务器还没有这一版。'),c.remote?soft('用服务器这一版',()=>pick('remote')):act('放弃本机这次修改',()=>confirm('放弃本机修改？','服务器没有副本，这次修改不能再找回。','放弃',()=>pick('remote'))))))
  if(c.local?.type==='record'&&c.remote&&!c.remote.deleted){
    const text=area('合并原文',c.local.data.text)
    d.append(field('核对后合并',text),soft('保留本机附件并合并',()=>pick({...c.local.data,text:text.value})))
  }
}
function settings(){
  const s=store.status
  return page('设置',
    section('这台设备',row('阅读',appearance),row('使用引导',()=>ui.welcome()),row('只在这台设备记一句',()=>ui.capture(null,{local:true})),
      native==='windows'&&row('桌角小窗',()=>call('corner')),row('时间线',()=>ui.go('timeline'))),
    section('个人服务器',s.paired?[
      s.conflicts.some(c=>c.id==='policy')&&note('两端的使用范围不同。上传已暂停，请先核对使用范围。'),
      row('现在同步',async()=>{await store.sync();ui.render();toast(store.status.pending?'还有待同步的修改。':'已同步。')},s.url+'　'+(s.error||(!s.connected?'没连上服务器':s.pending?'待同步 '+s.pending+' 项':s.bot?'已同步 · Codex 执行器已连接':'已同步 · Codex 未连接'))),
      row('配对的设备',devices),s.error&&row('重新配对',pair),s.conflicts.map(c=>row('核对两端的修改',()=>conflict(c),summary(c.local)))
    ]:row('配对服务器',pair,'内容在这台设备上')),
    section('Prism',row('助手设置',()=>ui.go('memory'),'相处方式、记忆和后台整理'),row('使用范围',()=>ui.go('permissions')),
      row('交办的事',()=>workPanel()),row('扩展与持续委托',()=>ui.go('extensions')),row('活动',()=>ui.go('activity'))),
    section('资料',row('导出本机副本',()=>confirm('导出本机副本？','文件包含原文和修改记录，没有加密。请放在安全的地方。','导出',()=>download('Prism-'+dateKey(new Date())+'.json',store.export()))),
      row('回收站',()=>ui.go('trash'))))
}
function trash(){
  const all=store.activities().filter(a=>a.operation==='remove'&&a.undoable)
  return page('回收站',all.length?all.map(a=>flex(note(when(a.at)),types[a.type],soft('还原',()=>store.undo(a.operationId)),
    act('彻底删除',()=>confirm('彻底删除？','历次原文和附件都将清除，不能撤销。','彻底删除',()=>store.purge(a.targetId))))):note('回收站是空的。'))
}
const modes={read_only:'只读',no_analysis:'不做分析',denied:'不可访问'}
const policy=()=>store.get('policy')
function writePolicy(data,version=policy()?.v||0){
  return store.save('policy',{...policy()?.data,...data},'policy',{expected:version})
}
export function rule(o){
  const mode=select('例外',modes,'denied')
  const type=select('内容',{'':'全部类型',...types})
  const collection=choices('集合',store.list('collection'),undefined,'全部集合')
  const from=input('从','','datetime-local'),to=input('到','','datetime-local')
  const original=policy()
  const rules=original?.data.rules||[]
  editForm('使用范围',[o?note(summary(o)):[field('内容',type),field('集合',collection),div('pair',field('从',from),field('到',to))],field('对 Prism 的限制',mode)],()=>{
    const scope=o?{id:o.id}:{type:type.value||undefined,collectionId:collection.value||undefined,from:iso(from.value),to:iso(to.value)}
    if(scope.from&&scope.to&&scope.from>=scope.to)throw Error('结束要晚于开始。')
    return writePolicy({rules:[...rules,{...scope,mode:mode.value}]},original?.v||0)
  })
}
function permissions(){
  const o=policy(), p=o?.data||{}
  const rules=p.rules||[]
  const tools=()=>{
    const labels={search_memory:'检索资料',read_evidence:'读取原件',follow_links:'查看关联',get_day_context:'读取日程',
      discover:'查找扩展',describe:'读取扩展说明',invoke:'调用扩展',apply_change:'修改资料',record_decision:'根据手记登记事项',
      'prism:decision':'采纳日程','prism:search':'公开搜索','prism:open':'读取网页','prism:read_file':'读取附件',
      request_wait:'等待答复或其他条件',checkpoint:'保存交接'}
    const names=Object.keys(labels)
    const fields=names.map(name=>check(labels[name],!p.disabledTools?.includes(name)))
    editForm('允许的工具',[note('关闭检索资料会清除语义索引。本机文字搜索仍可用。'),...fields],()=>writePolicy({disabledTools:[...(p.disabledTools||[]).filter(x=>!names.includes(x)),...names.filter((_,i)=>!selected(fields[i]))]},o?.v||0))
  }
  return page('使用范围',note('Prism 默认可读写个人空间，已配置的远端模型会收到用到的内容。例外按更严的限制生效。'),
    rules.some(r=>r.recovery)&&note('刚从备份恢复，Prism 暂时不能读取资料。请先核对使用范围，再移除恢复保护。'),
    section('例外',rules.map((r,i)=>row(r.recovery?'恢复保护':modes[r.mode],()=>confirm('取消这条例外？','其余限制仍然有效。','取消例外',()=>writePolicy({rules:rules.filter((_,j)=>j!==i)},o.v)),
      [r.id&&summary(store.get(r.id)),types[r.type],r.collectionId&&summary(store.get(r.collectionId)),when(r.from),when(r.to)].filter(Boolean).join('　')||'个人空间')),
      row('添加例外',()=>rule()),row('为一份资料设例外',()=>choose('选一份资料',store.list().filter(x=>!x.local),rule))),
    section('能力',row('允许的工具',tools),row(p.background===false?'恢复后台整理':'暂停后台整理',()=>writePolicy({background:p.background===false})),o&&row('历次修改',()=>textVersions(o))))
}
function memory(){
  const o=store.get('soul'), permissions=policy(), prefs=permissions?.data||{}
  const {paired,connected,bot}=store.status
  const memories=store.list('memory')
  const last=store.lastModel
  const edit=()=>{
    const identity=input('助手名称',assistantName(store),'text',{maxlength:24})
    const text=area('相处方式',o?.data.text,{rows:6,placeholder:'称呼、语气、回答长度或协作习惯'})
    const insert=phrase=>{
      text.value=[text.value.trimEnd(),phrase].filter(Boolean).join('\n')
      text.focus()
      text.setSelectionRange(text.value.length,text.value.length)
    }
    const name=input('称呼','','text',{maxlength:40,placeholder:'输入称呼'})
    const add=()=>{if(name.value.trim()){insert('请称呼我为「'+name.value.trim()+'」。');name.value=''}}
    editForm('相处方式',[
      field('助手名称',identity),
      field('给 Prism 的指示',text),
      div('bot-name',name,soft('加入称呼',add)),
      flex(...['回答简短，先说结论。','给建议时列出依据。','先问清楚再调整日程。'].map(s=>act(s,()=>insert(s),'btn soft'))),
      note('保存后，这段文字会作为个人偏好提供给模型。权限需在「使用范围」中单独设置。')
    ],()=>{
      add()
      return store.save('soul',{...o?.data,name:identity.value.trim(),text:text.value},'soul',{expected:o?.v||0})
    },'保存')
    text.focus()
  }
  const background=prefs.background!==false
  const state=!paired?'未配对':!connected?'离线':bot?'Codex 已连接':'Codex 未连接'
  return page('助手设置',
    div('bot-identity',icon('prism'),div('grow',el('h2','mark',assistantName(store)),note(state),
      last&&note('最近使用 '+last.usage.model+' · '+when(last.at)),connected&&note(indexState(store.status.semantic))),
      !paired?soft('配对服务器',pair):!connected?soft('重新连接',()=>store.sync()):soft('对话',()=>ui.go('chat'))),
    section('相处方式',row('修改指示',edit,o?.data.text||'未设置个人偏好'),o&&row('历次修改',()=>textVersions(o))),
    section('工作和权限',
      row('使用范围',()=>ui.go('permissions'),(prefs.rules?.length||0)+' 条例外 · '+(prefs.disabledTools?.length||0)+' 个禁用工具'),
      row('交办的事',()=>workPanel()),row('持续委托',()=>ui.go('extensions',{type:'automation'})),
      row(background?'暂停后台整理':'恢复后台整理',()=>writePolicy({background:!background},permissions?.v||0),background?'暂停会清除语义索引':'恢复后会重新建立索引'),
      row('工具与扩展',()=>ui.go('extensions')),row('活动记录',()=>ui.go('activity'))),
    memoryList(memories))
}
function memoryList(items){
  const retired=m=>m.data.enabled===false||!['active','topic',undefined].includes(m.data.status)
  const query=input('搜索记忆',ui.args.memoryQuery??'','search')
  let limit=20
  const list=stack(),modes=flex()
  function draw(){
    const archived=!!ui.args.retired
    modes.replaceChildren(...[false,true].map(off=>act(off?'已停用':'可用',()=>{
      ui.args.retired=off;limit=20;draw()
    },off===archived?'btn soft':'btn plain',{'aria-pressed':String(archived===off)})))
    const filtered=items.filter(o=>retired(o)===archived&&(!query.value||matchesMemory(o,query.value)))
    list.replaceChildren()
    if(!filtered.length)list.append(note(query.value?'没有匹配的记忆':archived?'暂无已停用记忆':'暂无协作记忆'))
    for(const x of filtered.slice(0,limit)){
      const correct=act('纠正',()=>{
        const text=area('怎样更准确？',x.data.text)
        editForm('纠正',[field('正文',text)],()=>update(x,{text:text.value}),'保存')
      })
      const change=act(archived?'恢复记忆':'停用记忆',()=>update(x,archived?{status:'active',enabled:true}:{status:'archived'}))
      list.append(stack(row(summary(x),()=>ui.open(x),x.data.text!==summary(x)?x.data.text?.slice(0,85):null),
        flex(correct,change,act('移开',()=>store.remove(x.id)))))
    }
    if(filtered.length>limit)list.append(soft('显示更多',()=>{limit+=20;draw()}))
  }
  function matchesMemory(o,q){
    return [o.data.title,o.data.text,o.data.topic].some(s=>s?.toLowerCase?.().includes(q.toLowerCase().trim()))
  }
  query.oninput=()=>{ui.args.memoryQuery=query.value;limit=20;draw()}
  draw()
  return section('协作记忆',items.length>5&&query,modes,list)

}
function automation(o){
  const a=o?.data||{}
  const title=input('名字',a.title),text=area('交给 Prism 做什么？',a.text,{required:true})
  const at=input('第一次',localTime(a.at),'datetime-local',{required:true}),end=input('到期',localTime(a.expiresAt),'datetime-local')
  const repeat=select('重复',{once:'只这一次',daily:'每天',weekly:'每周'},a.repeat)
  const enabled=check('启用',a.enabled!==false)
  const event=check('允许每次给下面这件事留一段时间',!!a.slot)
  const subject=input('事项名称',a.slot?.title)
  const delay=input('触发后几分钟',a.slot?.delay??30,'number',{min:5,max:1440})
  const minutes=input('持续几分钟',a.slot?.minutes??30,'number',{min:5,max:480})
  const slot=stack(field('事项名称',subject),div('pair',field('触发后几分钟',delay),field('持续几分钟',minutes)),
    note('每期只登记一次，遇到冲突就跳过。已改过的安排会保留，不另设提醒。'))
  slot.hidden=!selected(event)
  event.onchange=()=>slot.hidden=!selected(event)
  editForm('持续委托',[field('名字',title),field('交代',text),field('第一次',at),field('重复',repeat),field('到期',end),enabled,event,slot],async()=>{
    const data={title:title.value,text:text.value,at:iso(at.value),expiresAt:iso(end.value),repeat:repeat.value,zone,enabled:selected(enabled)}
    data.slot=selected(event)?{title:subject.value.trim(),delay:Number(delay.value),minutes:Number(minutes.value)}:null
    if(a.conversationId && store.get(a.conversationId))return update(o,data)
    const conversationId=crypto.randomUUID()
    const [,saved]=await store.batch([{type:'conversation',id:conversationId,data:{title:data.title||data.text.slice(0,24)}},
      {type:'automation',id:o?.id,expected:o?.v,data:{...a,...data,conversationId}}])
    return saved
  })
}
function definition(type,o){
  if(type==='automation')return automation(o)
  const data=area('定义',JSON.stringify(o?.data||{title:'',...(type==='schema'?{fields:[]}:type==='skill'?{text:''}:{})},null,2),{class:'definition',rows:12})
  editForm(types[type],[field('定义（JSON）',data)],async()=>{
    let parsed
    try{parsed=JSON.parse(data.value)}catch{throw Error('请检查 JSON 格式。')}
    await store.save(type,parsed,o?.id,{expected:o?.v,refs:o?.refs})
  })
}
function compute(o){
  const sample=area('输入',JSON.stringify(o.data.sample,null,2),{rows:6})
  const result=stack()
  const d=dialog(titleOf(o))
  const run=async()=>{
    let args
    try{args=JSON.parse(sample.value)}catch{throw Error('请检查 JSON 格式。')}
    const output=await store.invoke(o.id,args)
    result.replaceChildren(note('计算结果'),el('pre','payload',JSON.stringify(output,null,2)))
  }
  d.append(field('输入（JSON）',sample),soft('计算',run),result)
}
function extensions(){
  const type=ui.args.type||'automation'
  const items=store.list(type)
  return page('扩展与持续委托',tabs(Object.fromEntries(extensionTypes.map(k=>[k,types[k]])),type,t=>ui.go('extensions',{type:t})),
    soft('新的'+types[type],()=>definition(type)),items.map(o=>el('details',{class:'details','data-object':o.id},el('summary','',summary(o)+'　'+(enabled(o)?'':'已停用')),
      description(o),flex(type==='automation'&&store.get(o.data.conversationId)&&act('查看交付',()=>ui.go('chat',{id:o.data.conversationId})),type==='schema'&&enabled(o)&&soft('转换已有资料',()=>migration(o)),['plugin','tool'].includes(type)&&enabled(o)&&soft('运行',()=>compute(o)),act('修改',()=>definition(type,o)),act('历次修改',()=>textVersions(o)),act(enabled(o)?'停用':'启用',()=>update(o,{status:enabled(o)?'disabled':'active'})),
        act('归档',()=>update(o,{status:'archived'})),act('查看经过',()=>ui.go('activity',{id:o.id}))))))
}
function undoGroup(workId){
  return confirm('撤销这次工作的修改？','只还原仍与回执一致的内容，后来手改过的会保留。','撤销',async()=>{
    const {undone,skipped}=await store.undoWork(workId)
    toast('已撤销 '+undone+' 项，保留 '+skipped+' 项。')
  })
}
function activity(){
  const events=store.activities(),a=ui.args
  const filters=()=>{
    const actor=select('谁',{'':'全部',...authors},a.actor),type=select('资料',{'':'全部',...types},a.type)
    const from=input('从',a.from,'date'),to=input('到',a.to,'date')
    const labels=key=>Object.fromEntries([...new Set(events.map(e=>e[key]).filter(Boolean))].map(x=>[x,friendly(x)]))
    const trigger=select('起因',{'':'全部',...labels('trigger')},a.trigger),result=select('结果',{'':'全部',...labels('result')},a.result)
    const id=input('资料编号',a.id),work=input('工作编号',a.workId),version=input('能力版本',a.version)
    editForm('筛选',[field('谁',actor),field('资料',type),div('pair',field('从',from),field('到',to)),field('起因',trigger),field('结果',result),field('资料编号',id),field('工作编号',work),field('能力版本',version)],()=>ui.go('activity',{actor:actor.value,type:type.value,from:from.value,to:to.value,trigger:trigger.value,result:result.value,id:id.value,workId:work.value,version:version.value}),'查看')
  }
  const days=new Map()
  for(const e of events){
    const key=dateKey(e.at)
    if(a.from&&key<a.from||a.to&&key>a.to||a.id&&a.id!==e.targetId||a.actor&&a.actor!==e.author||a.type&&a.type!==e.type||a.trigger&&a.trigger!==e.trigger||a.result&&a.result!==e.result||a.workId&&a.workId!==e.workId||a.version&&a.version!==String(e.version))continue
    if(!days.has(key))days.set(key,new Map())
    const groups=days.get(key),group=e.workId||e.runId||e.id
    if(!groups.has(group))groups.set(group,[])
    groups.get(group).push(e)
  }
  const line=e=>eventLine(e,time)
  return page('活动',flex(soft('筛选',filters),Object.keys(a).length>0&&act('看全部',()=>ui.go('activity'))),
    days.size?[...days.entries()].map(([day,groups])=>section(dateText(day+'T12:00'),[...groups.values()].map(entries=>entries.length===1?line(entries[0]):el('details','details',el('summary','',time(entries[0].at)+'　'+(store.get(entries[0].workId)?.data.goal||'Prism 的工作')),entries[0].workId&&entries.some(e=>e.undoable)&&soft('撤销这次工作的修改',()=>undoGroup(entries[0].workId)),entries.map(line))))):note('这段时间没有活动。'))
}
function timeline(){
  const a=ui.args,dim=select('时间',{created:'记录',updated:'修改',occurred:'发生',expressed:'表达',start:'计划',deadline:'截止',completed:'完成',validFrom:'生效'},a.key)
  const type=select('内容',{'':'全部',...types},a.type),from=input('从',a.from,'date'),to=input('到',a.to,'date')
  const list=store.timeline(dim.value,a.from&&iso(a.from+'T00:00'),a.to&&iso(a.to+'T23:59:59.999'),a.type).reverse()
  return page('时间线',flex(field('时间',dim),field('内容',type),field('从',from),field('到',to),soft('查看',()=>ui.go('timeline',{key:dim.value,type:type.value,from:from.value,to:to.value}))),
    list.length?list.map(({object,at})=>row(summary(object),()=>ui.open(object),dateText(at)+'　'+time(at)+'　'+types[object.type])):note('没有找到。'))
}
export const views={settings,permissions,memory,extensions,activity,timeline,trash}

