import {stopVoice} from './voice.js'
import {store} from './store.js'
import {createFrame,welcome,pair} from './welcome.js'
import {ui,narrow,when,types,titleOf,note,by,icon,el,div,para,soft,act,stack,dialog,textVersions,description,sources,picture,attachments,enabled,fail} from './ui.js'
import {capture,notes,editKnowledge,connections} from './notes.js'
import {today,calendar,direction,editAction,editDirection} from './today.js'
import {ask,chat,openWork,artifact} from './chat.js'

const root=document.getElementById('app')
const pages={today,notes,calendar,chat}
const labels={today:['sun','今天'],notes:['book','手记'],topic:['layers','主题'],chat:['chat','对话'],activity:['clock','活动'],settings:['gear','设置']}
const main=['today','notes','topic','chat']
const colors=['dawn','noon','gold','dusk','night']
const trace=[]
let revising=false, timer, dirty=false
function nav(id,cls='nav'){
  const [symbol,label]=labels[id]
  const current=ui.page===id||id==='today'&&ui.page==='calendar'||id==='settings'&&['extensions','permissions','memory','timeline'].includes(ui.page)
  return act([icon(symbol),el('span','',label)],()=>go(id),cls,{'aria-current':current?'page':null,'aria-label':label})
}
function side(){
  const collections=store.list('collection').filter(enabled)
  return el('nav',{class:'side scroll','aria-label':'导航'},div('mark','Prism'),
    act([icon('pen'),el('span','','记一句')],()=>capture(),'btn main write',{'aria-label':'记一句'}),main.map(k=>nav(k)),
    collections.length>0&&noteLabel('我的集合'),
    collections.map(o=>act([el('i','swatch '+(colors.includes(o.data.color)?o.data.color:'gold')),el('span','line-clamp',titleOf(o))],()=>go('collection',{id:o.id}),'nav sub',{'aria-current':ui.page==='collection'&&ui.args.id===o.id?'page':null,'aria-label':titleOf(o)})),
    nav('activity','nav end'),nav('settings'))
}
const noteLabel=s=>div('note group',s)
function dock(){
  return el('nav',{class:'dock','aria-label':'导航'},nav('today'),nav('notes'),act(icon('pen'),()=>capture(),'add',{'aria-label':'记一句'}),nav('topic'),nav('chat'))
}
function scrollState(){
  return [...root.querySelectorAll('.scroll')].map(n=>({x:n.scrollLeft,y:n.scrollTop}))
}
function render(scroll=scrollState()){
  if(revising)return
  revising=true
  try{
    const expanded=new Set([...root.querySelectorAll('details[open][data-object]')].map(n=>n.dataset.object))
    const view=pages[ui.page]()
    const shell=narrow.matches
    root.replaceChildren(div('win'+(shell?' mobile':''),!shell&&side(),el('main','sheet',view),shell&&dock()))
    for(const node of root.querySelectorAll('details[data-object]'))if(expanded.has(node.dataset.object))node.open=true
    root.querySelectorAll('.scroll').forEach((n,i)=>{if(scroll[i])n.scrollTo(scroll[i].x,scroll[i].y)})
    dirty=false
  }finally{revising=false}
}
function go(page,args={},back=false){
  if(!pages[page])return
  stopVoice()
  document.querySelectorAll('dialog[open]').forEach(d=>d.close())
  flush().catch(fail)
  if(!back&&(page!==ui.page||JSON.stringify(args)!==JSON.stringify(ui.args))){
    trace.push({page:ui.page,args:ui.args,scroll:scrollState()})
    if(trace.length>80)trace.shift()
  }
  ui.page=page
  ui.args=args
  render(back||[])
}
function back(event){
  const top=Array.from(document.querySelectorAll('dialog[open]')).at(-1)
  const panel=root.querySelector('.panel')
  if(top)top.close()
  else if(ui.dismissWelcome)ui.dismissWelcome()
  else if(panel)panel.querySelector('button[aria-label="收起"]').click()
  else if(trace.length){
    const prev=trace.pop()
    go(prev.page,prev.args,prev.scroll)
  }else if(ui.page!=='today')go('today',{},[])
  else return
  event?.preventDefault()
}
function open(o){
  if(!o)return
  if(store.get(o.id)?.v!==o.v){
    const d=dialog('版本 '+o.v)
    d.append(note(when(o.updated)),description(o),picture(o.data.photo),attachments(o.data))
    return
  }
  switch(o.type){
    case 'record':return go('notes',{id:o.id})
    case 'direction':return direction(o)
    case 'action':return editAction(o)
    case 'stage':return editDirection(o)
    case 'collection':return go('collection',{id:o.id})
    case 'view':return go('collection',{id:o.data.collectionId,viewId:o.id})
    case 'topic':return go('topic',{id:o.id})
    case 'conversation':return go('chat',{id:o.id})
    case 'work':return openWork(o.id)
    case 'entry':return ui.entry(o)
  }
  const d=dialog(types[o.type]||'详情','broad')
  if(o.type==='artifact'){d.append(artifact(o));return}
  const actions=[]
  if(['question','answer','understanding','method','experience','wiki','claim','memory'].includes(o.type)){
    if(o.author==='user')actions.push(act('修改',()=>{d.close();editKnowledge(o.type,o)}))
    else actions.push(act('写下我的理解',()=>editKnowledge('understanding',null,{refs:[{id:o.id,v:o.v}]})))
    actions.push(act('联系',()=>connections(o)))
  }
  if(o.type==='question'){
    actions.push(soft('写下回答',()=>editKnowledge('answer',null,{questionId:o.id,refs:[{id:o.id,v:o.v}]})))
    for(const answer of store.list('answer').filter(x=>x.data.questionId===o.id))actions.push(act([note(when(answer.created)),para(answer.data.text)],()=>open(answer),'src'))
  }
  if(o.data.conversationId)actions.push(act('查看话题',()=>go('chat',{id:o.data.conversationId})))
  if(o.data.targetId)actions.push(act('打开原件',()=>open(store.get(o.data.targetId))))
  d.append(o.author==='bot'?by('Prism　'+when(o.created)):note(when(o.created)+'　本人'),stack(o.data.title&&para(o.data.title,'title'),o.data.text?para(o.data.text):description(o),picture(o.data.photo),attachments(o.data),sources(o),actions,act('历次修改',()=>textVersions(o))))
}
async function flush(){
  await Promise.all([...document.querySelectorAll('.writer,.chat,.panel,.home-box')].map(node=>node.flush?.()))
}
function refresh(){
  const live=root.querySelector('.panel,.chat')
  if(live){live.refresh?.();return}
  const home=root.querySelector('.home-box')
  if(home&&(home.matches(':focus-within')||home.querySelector('textarea').readOnly)){
    home.refresh()
    dirty=true
    return
  }
  if(document.activeElement?.matches('main input,main textarea,main select')){dirty=true;return}
  render()
}
function schedule(){
  // Coalesce stream tokens without delaying the first update until the stream ends.
  timer??=setTimeout(()=>{timer=null;refresh()},60)
}
function theme(){
  const preferences=store.draft('display')||{}
  document.documentElement.dataset.theme=preferences.theme||'auto'
  document.documentElement.dataset.large=String(preferences.scale>=1.5)
  document.documentElement.style.fontSize=(preferences.scale||1)*100+'%'
}
Object.assign(ui,{render,go,back,open,capture,ask,theme,pair,welcome})
window.prismFlush=flush
async function start(){
  createFrame()
  const [library,settings]=await Promise.all([import('./library.js'),import('./settings.js'),store.init(undefined,{deferReceipts:true})])
  theme()
  Object.assign(pages,library.views,settings.views)
  Object.assign(ui,{entry:library.entry,rule:settings.rule})
  render()
  root.querySelector('.win').classList.add('launched')
  store.subscribe(stream=>{
    if(stream)root.querySelector('.panel,.chat')?.stream?.(stream)
    else schedule()
  })
  document.addEventListener('focusout',()=>{if(dirty)schedule()})
  addEventListener('prism:capture',()=>{ui.dismissWelcome?.();capture()})
  addEventListener('prism:back',back)
  addEventListener('pagehide',()=>{stopVoice();flush().catch(fail)})
  addEventListener('visibilitychange',()=>{if(document.hidden)flush().catch(fail);else if(ui.page==='today')schedule()})
  addEventListener('keydown',e=>{
    if(e.defaultPrevented||e.isComposing)return
    if(document.querySelector('dialog[open]'))return
    if(document.querySelector('.welcome')){
      if(e.key==='Escape')ui.dismissWelcome?.()
      else if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='n'){e.preventDefault();ui.dismissWelcome?.();capture()}
      return
    }
    if(e.key==='Escape'&&!document.querySelector('dialog[open]'))back(e)
    if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='n'){e.preventDefault();capture()}
    if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='f'&&!document.querySelector('dialog[open]')){
      e.preventDefault();go('notes');root.querySelector('.find input')?.focus()
    }
  })
  narrow.addEventListener('change',async()=>{stopVoice();await flush();render()})
  setInterval(()=>{if(!document.hidden&&ui.page==='today'&&!document.querySelector('dialog[open]'))schedule()},30000)
  if(new URLSearchParams(location.search).get('capture')==='1')capture()

}
start().catch(err=>{
  root.replaceChildren(div('blank',para('没有打开这台设备上的资料。'),note(err.message),soft('再试一次',()=>location.reload())))
})

