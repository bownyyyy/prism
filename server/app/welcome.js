import {native,call} from './native.js'
import {store} from './store.js'
import {ui,el,div,para,note,flex,icon,act,main,soft,input,field,dialog,fail,toast} from './ui.js'

export function createFrame(){
  if(native!=='windows')return
  const frame=div('window-frame')
  const control=(action,title)=>act('',()=>call('window',{name:action}),'window-'+action,{'aria-label':title,title})
  const toggle=control('toggle','最大化')
  frame.append(control('minimize','最小化'),toggle,control('close','关闭窗口'))
  function paint(state){
    if(!state?.integrated)return
    document.documentElement.classList.add('integrated')
    if(!frame.isConnected)document.body.prepend(frame)
    toggle.title=state.maximized?'还原窗口':'最大化'
    toggle.setAttribute('aria-label',toggle.title)
    toggle.classList.toggle('restored',state.maximized)
  }
  window.addEventListener('prism:window',e=>paint(e.detail))
  call('window',{name:'state'}).then(paint).catch(()=>{})
}

const DEFAULT_SERVER='https://prism.example.com'
const platform=native==='windows'?'Windows':native==='android'?'Android':'浏览器'
export async function invitation(){
  const code=await store.invite()
  const d=dialog('一次性配对码')
  const until=Date.now()+600000
  const timer=note('')
  const value=para(code,'title num')
  const copy=act('复制配对码',async()=>{
    try{await navigator.clipboard.writeText(code);toast('已复制。只在你的另一台设备上粘贴。')}
    catch{
      const selection=getSelection()
      selection.selectAllChildren(value)
      toast('已选中，可以手动复制。')
    }
  },'btn soft')
  const tick=()=>{
    const s=Math.max(0,Math.ceil((until-Date.now())/1000))
    timer.textContent=s?'有效期还剩 '+Math.floor(s/60)+' 分 '+String(s%60).padStart(2,'0')+' 秒，用一次即失效。':'这枚码已过期。'
    if(!s){copy.disabled=true;value.textContent='已过期';clearInterval(id)}
  }
  const id=setInterval(tick,1000)
  d.cleanup=()=>clearInterval(id)
  d.append(note(store.status.url),value,timer,flex(copy,act('完成',()=>d.close())))
  tick()
}

export function pair(){
  const d=dialog('配对服务器','connect-dialog')
  const url=input('服务器地址',store.status.url||DEFAULT_SERVER,'url',{placeholder:'https://',required:true,autocapitalize:'none',spellcheck:'false'})
  const name=input('设备名称',platform,'text',{required:true,maxlength:80})
  const code=input('配对码','','password',{placeholder:'粘贴一次性配对码',autocapitalize:'none',autocomplete:'one-time-code',required:true,spellcheck:'false'})
  const reveal=act('显示',(_,b)=>{
    code.type=code.type==='password'?'text':'password'
    b.textContent=code.type==='password'?'显示':'隐藏'
  },'reveal')
  const status=el('p',{class:'note pair-status',role:'status'})
  const pending=store.status.pending
  const help=el('details','details',el('summary','','在哪里找配对码？'),
    note('已有设备可在「设置 → 配对的设备 → 配对另一台设备」获取。第一台设备请在服务器的 Prism 目录生成。'),
    el('code','pair-command','sudo docker compose exec -T core node core/admin.mjs invite'),
    note('只填 code 后面的内容。十分钟内有效，只能用一次。'))
  const notice=note((pending?'本机有 '+pending+' 项待同步的修改。':'')+'配对后，手记和消息会同步到这台服务器。草稿和仅本机资料留在这里。Codex 会将用到的内容发给所配置的模型。')
  const submit=el('button',{type:'submit',class:'btn main'},'配对并同步')
  let busy=false
  const verify=act('检查连接',async()=>{
    if(!url.reportValidity())return
    let u
    try{u=new URL(url.value.trim())}catch{}
    if(!u||u.username||u.password||u.pathname!=='/'||u.search||u.hash||
       !(u.protocol==='https:'||u.protocol==='http:'&&['127.0.0.1','localhost'].includes(u.hostname))){
      status.textContent='请填 HTTPS 地址，不加路径。';url.focus();return
    }
    status.textContent='正在检查服务器…'
    const before=url.value
    try{
      const response=await fetch(u.origin+'/healthz',{cache:'no-store',redirect:'error',credentials:'omit',signal:AbortSignal.timeout(9000)})
      const health=await response.json()
      if(!response.ok||health.ok!==true)throw Error()
      if(before===url.value&&!busy)status.textContent=health.bot?'服务器可用，Codex 执行器已连接。':'服务器可用，Codex 尚未连接。可以先同步。'
    }catch{if(before===url.value&&!busy)status.textContent='没有连上。核对地址和网络后再试，仍可离线记录。'}
  },'link-pair')
  url.oninput=()=>status.textContent=''
  const f=el('form','stack',field('服务器地址',url),field('设备名称',name),
    div('code-field',field('配对码',code),reveal),help,notice,status,flex(submit,verify))
  d.addEventListener('cancel',e=>{if(busy)e.preventDefault()})
  f.onsubmit=async e=>{
    e.preventDefault()
    if(busy)return
    code.value=code.value.trim()
    if(!code.value||!name.value.trim()){status.textContent='请填好设备名称和配对码。';return}
    busy=true
    const before=store.status.deviceId
    const wasPaired=store.status.paired
    for(const n of [url,name,code,submit,verify])n.disabled=true
    d.querySelector('.dialog-head button').disabled=true
    status.textContent='正在配对并同步…'
    try{
      await store.pair(url.value,code.value,name.value.trim())
      d.close()
      if(ui.dismissWelcome){await ui.dismissWelcome();ui.go('chat')}
      toast(store.status.bot?'已配对，Codex 执行器已连接。':'已配对，Codex 尚未连接。')
    }catch(err){
      const paired=store.status.paired&&(!wasPaired||before!==store.status.deviceId)
      status.textContent=paired?'已经配对，资料仍在本机。回到设置点「现在同步」。':
        err.status===403?'配对码无效、已使用或已过期。请重新获取。':
        err instanceof TypeError||err.name==='TimeoutError'?'资料仍在本机。请检查服务器地址、网络和证书。':err.message
      if(!d.open)toast(status.textContent)
    }finally{
      busy=false
      for(const n of [url,name,code,submit,verify])n.disabled=false
      d.querySelector('.dialog-head button').disabled=false
      if(d.open){code.focus();code.select()}
    }
  }
  d.append(f)
  code.focus()
  return d
}

export function welcome(){
  if(document.querySelector('.welcome'))return
  const app=document.getElementById('app')
  const prior=document.activeElement
  const host=el('section',{class:'welcome scroll','aria-label':'欢迎使用 Prism'})
  app.hidden=true
  const exit=async()=>{
    delete ui.dismissWelcome
    host.remove()
    app.hidden=false
    prior?.focus()
    await store.setDraft('welcome-v1','done').catch(fail)
  }
  ui.dismissWelcome=exit
  const leave=fn=>async()=>{await exit();fn()}
  const skip=act('稍后设置',leave(()=>{}),'btn plain',{'aria-label':'稍后设置'})
  const mark=div('welcome-mark',icon('prism'),el('span','mark','Prism'))
  const cover=el('img',{class:'welcome-art',src:'landscape.webp',alt:''})
  const themes=div({class:'welcome-themes',role:'group','aria-label':'阅读配色'})
  const current=()=>store.draft('display')?.theme||'auto'
  function update(){
    for(const b of themes.children)b.setAttribute('aria-pressed',String(b.dataset.value===current()))
  }
  for(const [value,label] of [['auto','随系统'],['light','白天'],['dark','夜里']]){
    themes.append(act(label,async()=>{
      await store.setDraft('display',{...store.draft('display'),theme:value})
      ui.theme();update()
    },'theme-pick',{'data-value':value}))
  }
  update()
  const body=div('welcome-page')
  const actions=div('welcome-actions')
  const choice=(glyph,title,fn)=>act([icon(glyph),div('grow',para(title,'welcome-choice-title')),icon('right')],fn,'begin-choice',{'aria-label':title})
  actions.append(choice('pen','记一句',leave(()=>ui.capture())),
    choice('sun','今天',leave(()=>ui.go('today'))),
    choice('chat','对话',leave(()=>ui.go('chat'))))
  const paired=store.status.paired
  body.append(div('welcome-top',mark,skip),div('welcome-spread',cover,div('welcome-copy',
    el('h1','display','快捷入口'),actions,
    div('welcome-connect',paired?soft('配对另一台设备',invitation):main('配对服务器',pair)))),
    div('welcome-foot',themes,native==='windows'&&note('Ctrl + Shift + Space　记一句')))
  host.append(body)
  document.body.insertBefore(host,app)
  host.tabIndex=-1
  host.focus({preventScroll:true})
}
