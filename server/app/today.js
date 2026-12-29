import {home} from './home.js'
import {store} from './store.js'
import {native} from './native.js'
import {ui,narrow,zone,time,when,pad,dateKey,dateName,dayPlus,localTime,iso,el,div,stack,note,para,icon,act,soft,main,ib,flex,menu,dialog,editForm,input,field,area,check,selected,choices,pickPhoto,photo,update,drop,toast} from './ui.js'

const hour = d => new Date(d).getHours()+new Date(d).getMinutes()/60
const band = h => h<5 ? 'night' : h<9 ? 'dawn' : h<15 ? 'noon' : h<17.5 ? 'gold' : h<19.5 ? 'dusk' : 'night'
const stamp = o => o.data.start||o.data.deadline
const orderedTime = o => stamp(o) ? Date.parse(stamp(o)) : Infinity
const byTime = (a,b) => orderedTime(a)-orderedTime(b)||a.created.localeCompare(b.created)||a.id.localeCompare(b.id)
const inDay = (o,d) => stamp(o) && dateKey(stamp(o))===dateKey(d)
const onDate = (d,h) => {const a=new Date(d);a.setHours(h,0,0,0);return a.toISOString()}

function tick(o){
  const {title,done}=o.data
  return act(icon('check'),()=>update(o,{done:!done,completed:done?null:new Date().toISOString()}),'tick',{role:'checkbox','aria-checked':String(!!done),'aria-label':title+(done?'撤销完成':'完成')})
}
function line(o){
  const t=stamp(o)
  return div('row',tick(o),act([el('b','',o.data.title),t&&note(when(t))],()=>editAction(o),'grow '+(o.data.done?'done':'')))
}

export function editAction(o,defaults={}){
  const a=o?.data||defaults
  const title=input('事项名称',a.title,'text',{required:true})
  const start=input('开始',localTime(a.start),'datetime-local')
  const end=input('结束',localTime(a.end),'datetime-local')
  const deadline=input('截止',localTime(a.deadline),'datetime-local')
  const fixed=check('时间已定，重新排时不动',a.fixed)
  const widget=check('允许在小部件显示标题',a.widget)
  const direction=choices('一直想做',store.list('direction'),a.directionId)
  const preparation=choices('为哪件事准备',store.list('action').filter(x=>x.id!==o?.id),a.preparationFor)
  const children=o?store.list('action').filter(x=>x.data.preparationFor===o.id):[]
  const extra=[]
  if(o){
    const statuses={pending:'正在交给系统',cancelling:'正在取消',scheduled:'系统已预约',posted:'已交给系统发送',expired:'已过时',failed:'没约上',unknown:'待核对',cancelled:'已取消'}
    const reminders=store.list('reminder').filter(x=>x.data.targetId===o.id)
    for(const r of reminders){
      extra.push(flex(note(when(r.data.at)+'　'+(statuses[r.data.status]||'待核对')),r.data.deviceId===store.status.deviceId&&['scheduled','unknown'].includes(r.data.status)&&act('取消提醒',async()=>{await store.cancelReminder(r.id);d.close()})))
    }
    if(native)extra.push(act('约一次提醒',()=>{
      const at=input('提醒时间',localTime(a.start||a.deadline),'datetime-local',{required:true})
      editForm('约一次提醒',[field('由这台设备提醒',at)],async()=>{
        await store.remind(o.id,iso(at.value))
        d.close()
        editAction(store.get(o.id))
      },'交给系统')
    }))
    extra.push(act('加一项准备',()=>{d.close();editAction(null,{preparationFor:o.id})}),act('移到回收站',()=>drop(o,d.closePanel)))
  }
  const d=editForm(o?'修改事项':'加一件事',[
    field('事项',title),div('pair',field('开始',start),field('结束',end)),field('截止',deadline),fixed,widget,
    el('details','details',el('summary','','关联'),field('一直想做',direction),field('为哪件事准备',preparation)),children.map(line),flex(...extra)
  ],async()=>{
    if(!title.value.trim())throw Error('请写下这件事。')
    if(end.value&&(!start.value||end.value<=start.value))throw Error('结束时间要在开始之后。')
    const changes={title:title.value.trim(),start:iso(start.value),end:iso(end.value),deadline:iso(deadline.value),fixed:selected(fixed),widget:selected(widget),directionId:direction.value||undefined,preparationFor:preparation.value||undefined,zone}
    if(o)await update(o,changes)
    else await store.save('action',changes)
  })
  title.focus()
}
export function editDirection(o,dirId){
  const a=o?.data||{}, stage=!!dirId||o?.type==='stage'
  const title=input('名称',a.title,'text',{required:true})
  const text=area('进展（可选）',a.text)
  const widget=check('允许在小部件显示标题',a.widget)
  const start=input('起始',localTime(a.start),'datetime-local')
  const end=input('暂定结束',localTime(a.end),'datetime-local')
  let url=a.photo
  const image=div('preview',photo(url))
  const actions=stage?[]:[act('选照片',()=>pickPhoto(u=>{url=u;image.replaceChildren(photo(u))})),act('移开照片',()=>{url=undefined;image.replaceChildren()})]
  if(o)actions.push(act('移到回收站',()=>drop(o,d.closePanel)))
  const d=editForm(stage?'阶段':'一直想做',[
    field('名字',title),field('进展',text),stage?div('pair',field('起始',start),field('暂定结束',end)):[image,widget],flex(...actions)
  ],async()=>{
    if(!title.value.trim())throw Error('名字还没写。')
    if(stage&&start.value&&end.value&&end.value<start.value)throw Error('结束时间要在开始之后。')
    const data={title:title.value.trim(),text:text.value,...(stage?{directionId:dirId||a.directionId,start:iso(start.value),end:iso(end.value)}:{photo:url,widget:selected(widget)})}
    if(o)await update(o,data)
    else await store.save(stage?'stage':'direction',data)
  })
  title.focus()
}
export function direction(o){
  const d=dialog(o.data.title)
  const open=fn=>()=>{d.close();fn()}
  d.append(div('dir',photo(o.data.photo)),para(o.data.text),flex(act('修改',open(()=>editDirection(o))),act('加一个阶段',open(()=>editDirection(null,o.id))),act('加一件事',open(()=>editAction(null,{directionId:o.id}))),act('问 Prism',open(()=>ui.ask(o)))))
  for(const s of store.list('stage').filter(x=>x.data.directionId===o.id)){
    d.append(act([para(s.data.title,'sec'),note([when(s.data.start),when(s.data.end)].filter(Boolean).join(' 到 ')),para(s.data.text)],open(()=>editDirection(s)),'src'))
  }
  d.append(...store.list('action').filter(x=>x.data.directionId===o.id).map(line))
}
function sections(actions){
  const floating=actions.filter(o=>!stamp(o)).sort((a,b)=>a.created.localeCompare(b.created))
  const dirs=store.list('direction')
  const section=(label,fn,...items)=>div('',div('split',el('h3','',label),ib('plus','添加'+label,fn)),items)
  return el('aside','aside scroll',
    section('没定时间',()=>editAction(),floating.filter(o=>!o.data.done).map(line),
      floating.some(o=>o.data.done)&&el('details','details',el('summary','note','已经做完'),floating.filter(o=>o.data.done).map(line))),
    section('一直想做',()=>editDirection(),dirs.map(o=>act([photo(o.data.photo),para(o.data.title,'title'),note(o.data.text)],()=>direction(o),'dir'))))
}
function timeline(d,evs,active,hadEarlier,newEvent){
  const now=hour(new Date())
  const start=active?Math.floor(now):Math.max(0,Math.min(8,...evs.map(o=>Math.floor(hour(stamp(o))))))
  const stop=Math.min(24,Math.max(start+(narrow.matches?7:8),active?0:19,...evs.map(o=>Math.ceil(hour(o.data.end||stamp(o)))+1)))
  const hours=Array.from({length:stop-start},(_,i)=>i+start)
  const timeButtons=div('hours num',hours.map(h=>{
    const label='在 '+pad(h)+':00 加一件事'
    return act(pad(h)+(narrow.matches?'':':00'),()=>editAction(null,{start:onDate(d,h)}),'',{'aria-label':label,title:label})
  }))
  const light=div('light')
  const pct=h=>((h-start)/(stop-start)*100)+'%'
  light.style.background='linear-gradient('+[[0,'night'],[5,'dawn'],[9,'noon'],[14.5,'noon'],[17,'gold'],[18.5,'dusk'],[20,'night'],[24,'night']].map(([h,c])=>'var(--'+c+') '+pct(h)).join(',')+')'
  const slots=div('slots')
  const day=div('day',timeButtons,light,slots)
  day.style.setProperty('--start',start)
  if(active){
    const mark=div('now num',narrow.matches?'现在':'现在 '+time(new Date()))
    mark.style.setProperty('--at',now)
    slots.append(mark)
  }
  if(!evs.length){
    const empty=div('empty-day',para(active?(hadEarlier?'接下来没有安排':'今天没有安排'):'这天没有安排','title'),
      act([icon('plus'),'添加日程'],newEvent,'btn plain day-add'))
    if(active)empty.style.marginTop='calc('+((now-start).toFixed(3))+' * var(--hour) + var(--s6))'
    // Just before midnight the hint can be taller than the remaining hour.
    // Keep the light strip aligned with the hour markings, not the hint.
    day.style.setProperty('--remaining-hours',hours.length)
    day.classList.add('open-day')
    slots.append(empty)
  }
  for(const o of evs){
    const a=o.data,t=stamp(o),h=hour(t),point=!a.end
    const details=point ? time(t)+(a.start?'':' 前') : time(t)+' 到 '+time(a.end)
    const event=div('ev '+band(h)+(point?' point':''),
      act([el('b','',a.title),!point&&note(details)],()=>editAction(o),'grow '+(a.done?'done':'')),point&&note(details),tick(o))
    event.style.setProperty('--at',Math.max(start,h))
    event.style.setProperty('--len',a.end?Math.max(0,(Date.parse(a.end)-Date.parse(t))/3600000):0)
    slots.append(event)
  }
  // Keep nearby appointments legible even at large text sizes. Never change their recorded time.
  requestAnimationFrame(()=>{
    if(!slots.isConnected||!timeButtons.offsetHeight)return
    const px=timeButtons.offsetHeight/hours.length
    let bottom=active?(now-start)*px+26:0
    for(const row of slots.querySelectorAll('.ev')){
      const at=Number(row.style.getPropertyValue('--at'))
      const top=Math.max(bottom,(at-start)*px-(row.classList.contains('point')?10:0))
      row.style.top=top+'px'
      row.style.transform='none'
      bottom=top+row.offsetHeight+6
    }
    if(bottom>slots.offsetHeight)day.style.marginBottom=(bottom-slots.offsetHeight+20)+'px'
  })
  return day
}
export function today(){
  const date=ui.args.date?new Date(ui.args.date+'T12:00'):new Date()
  const active=dateKey(date)===dateKey(new Date())
  const actions=store.list('action').sort(byTime)
  const today=actions.filter(o=>inDay(o,date))
  const past=today.filter(o=>active&&Date.parse(o.data.end||stamp(o))<Date.now())
  const later=today.filter(o=>!past.includes(o))
  const newEvent=()=>{
    const next=new Date((Math.floor(Date.now()/900000)+1)*900000)
    editAction(null,{start:active?next.toISOString():onDate(date,9)})
  }
  const replan=()=>{
    const slots=store.plan(dateKey(date))
    const d=dialog('从现在重新排','broad')
    if(slots.length)d.append(plan(slots,null,d.closePanel))
    else{
      const pending=actions.some(o=>!o.data.done&&!o.data.preparationFor&&(!o.data.start||o.data.fixed===false&&inDay(o,date)))
      d.append(note(pending?'今天没有可用时间。':'没有可调整的事项。'),
        flex(pending?soft('看看这一周',week):soft('记下要办的事',()=>{d.close();editAction()}),act('先放着',d.closePanel)))
    }
  }
  const week=()=>ui.go('calendar',{date:dateKey(date)})
  const month=()=>ui.go('calendar',{date:dateKey(date),month:true})
  const options=()=>menu('今天',[
    ['加一件事',newEvent],['周',week],['月',month],active&&['从现在重新排',replan],!active&&['回到今天',()=>ui.go('today')],
    ['活动',()=>ui.go('activity')],['设置',()=>ui.go('settings')]
  ])
  const previous=actions.filter(o=>!o.data.done&&stamp(o)&&dateKey(stamp(o))<dateKey(new Date()))
  const head=div('head',
    act([note(date.toLocaleDateString('zh-CN',{weekday:'long'})),el('h1','display num',...dateName(date).split(/(?<=月)/).map(part=>el('span','',part)))],month,'',{'title':'查看月历'}),
    narrow.matches?ib('more','更多',options):div('actions',act('周',week),act('月',month),active?soft('从现在重新排',replan):soft('回到今天',()=>ui.go('today')),ib('plus','加一件事',newEvent)))
  return div('today',div('scroll',head,active&&home(),
    past.length>0&&el('details','earlier',el('summary','','今天早些时候'),past.map(line)),
    timeline(date,later,active,past.length>0,newEvent),
    active&&previous.length>0&&el('details','details previous',el('summary','note','以前留下的事'),previous.map(line))
  ),sections(actions))
}
function monday(date){return dayPlus(date,-((date.getDay()+6)%7))}
export function calendar(){
  const d=new Date(ui.args.date+'T12:00'), month=ui.args.month
  const dir=n=>ui.go('calendar',{date:dateKey(month?new Date(d.getFullYear(),d.getMonth()+n,1,12):dayPlus(d,n*7)),month})
  const first=monday(month?new Date(d.getFullYear(),d.getMonth(),1,12):d)
  const list=store.list('action').sort(byTime)
  const body=div('calendar-grid'+(month?' month-view':''),Array.from('一二三四五六日').map(x=>note(x)))
  for(let i=0;i<(month?42:7);i++){
    const date=dayPlus(first,i)
    body.append(div('date-cell'+(dateKey(date)===dateKey(new Date())?' current':'')+(month&&date.getMonth()!==d.getMonth()?' muted':''),
      act(document.documentElement.dataset.large==='true'?date.toLocaleDateString('zh-CN',{month:'numeric',day:'numeric',weekday:'short'}):date.getDate()===1?date.getMonth()+1+'月':date.getDate(),()=>ui.go('today',{date:dateKey(date)}),'num date'),
      list.filter(o=>inDay(o,date)).map(o=>act(time(stamp(o))+' '+o.data.title,()=>editAction(o),'chip '+band(hour(stamp(o)))))))
  }
  return div('wide scroll',div('head',el('h1','display',d.getFullYear()+' 年 '+(d.getMonth()+1)+' 月'),
    flex(ib('back','上'+(month?'个月':'一周'),()=>dir(-1)),ib('right','下'+(month?'个月':'一周'),()=>dir(1)),act(month?'周':'月',()=>ui.go('calendar',{...ui.args,month:!month})),soft('今天',()=>ui.go('today')))),body)
}

export function plan(source,artifact,done){
  const slots=structuredClone(source)
  const box=div('plan')
  const adopted=artifact?.data.status==='adopted'
  let drag
  const save=async()=>{
    if(artifact)artifact=await update(artifact,{slots})
    draw()
  }
  function edit(slot){
    const start=input('开始',localTime(slot.start),'datetime-local',{required:true})
    const end=input('结束',localTime(slot.end),'datetime-local',{required:true})
    editForm('调整时间',[field('开始',start),field('结束',end)],async()=>{
      if(end.value<=start.value)throw Error('结束时间要在开始之后。')
      slot.start=iso(start.value)
      slot.end=iso(end.value)
      await save()
    })
  }
  function draw(){
    box.replaceChildren()
    const weeks=[...new Set(slots.filter(s=>s.start).map(s=>dateKey(monday(new Date(s.start)))))].sort()
    for(const week of weeks){
      const first=new Date(week+'T12:00')
      const grid=div('week')
      for(let i=0;i<7;i++){
        const d=dayPlus(first,i)
        const day=div('',note('一二三四五六日'[i]),el('span','n num',d.getDate()))
        day.ondragover=e=>{if(drag)e.preventDefault()}
        day.ondrop=async e=>{
          if(!drag)return
          e.preventDefault()
          const duration=Date.parse(drag.end)-Date.parse(drag.start)
          drag.start=iso(dateKey(d)+'T'+time(drag.start))
          drag.end=iso(Date.parse(drag.start)+duration)
          drag=null
          try{await save()}catch(err){toast(err.message)}
        }
        for(const o of store.list('action').filter(o=>inDay(o,d)&&!slots.some(s=>s.id===o.id))){
          day.append(act([time(stamp(o)),el('br'),o.data.title],()=>editAction(o),'chip '+band(hour(stamp(o)))))
        }
        for(const s of slots.filter(s=>dateKey(s.start)===dateKey(d))){
          const chip=act([time(s.start),el('br'),s.title],()=>edit(s),'chip draft')
          if(adopted)day.append(div('chip '+band(hour(s.start)),time(s.start)+' '+s.title))
          else{
            chip.draggable=true
            chip.ondragstart=e=>{drag=s;e.dataTransfer.setData('text/plain','Prism')}
            chip.ondragend=()=>{drag=null}
            day.append(chip)
          }
        }
        grid.append(day)
      }
      box.append(grid)
    }
    if(!adopted)box.append(el('footer','',note('还没放进日程，点一下或拖动来调整'),main('放进日程',async()=>{
      await store.adopt(slots,artifact?.id,artifact?.v)
      done?.()
      ui.render()
    })))
  }
  draw()
  return box
}

