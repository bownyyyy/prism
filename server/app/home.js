import {store} from './store.js'
import {MAIN_CHAT} from './workspace.js'
import {ui,zone,div,icon,area,act,fail,toast} from './ui.js'
import {microphone,stopVoice} from './voice.js'
import {openWork} from './chat.js'
import {assistantName,describeWork,workState} from './work-ui.js'

// Separate drafts keep a quick note out of the transcript, including after a restart.
const key='home:input'
let current,busy=false
export function home(){
  const field=area('输入文字或语音','',{rows:2,class:'home-text','aria-label':'首页输入'})
  field.value=current??store.draft(key)?.text??''
  const mic=microphone(field,'语音输入')
  const record=act('存为手记',()=>submit(false),'btn soft')
  const send=act([icon('up'),'发给 Prism'],()=>submit(true),'btn main')
  const profile=act([icon('prism'),assistantName(store)],()=>ui.go('memory'),'profile-link',{'aria-label':'Prism 设置'})
  const status=div('home-status')
  const box=div('home-box',div('split',profile,status),div('home-compose',field,div('home-actions',mic,record,send)))
  let timer,dirty=false
  function state(){
    record.disabled=send.disabled=busy||!field.value.trim()
    mic.disabled=field.readOnly=busy
  }
  function persist(){
    clearTimeout(timer)
    if(!busy&&dirty){
      dirty=false
      return store.setDraft(key,current?{text:current}:null).catch(error=>{dirty=true;throw error})
    }
  }
  field.oninput=()=>{
    dirty=true
    current=field.value
    clearTimeout(timer)
    timer=setTimeout(()=>persist()?.catch(fail),220)
    state()
  }
  field.onkeydown=e=>{
    // No plain Enter submission here. The two actions have different destinations.
    if(e.isComposing||e.keyCode===229||e.key!=='Enter'||!(e.ctrlKey||e.metaKey))return
    e.preventDefault()
    if(e.shiftKey)record.click()
    else send.click()
  }
  send.title='发给 Prism（Ctrl + Enter）'
  record.title='存为手记（Ctrl + Shift + Enter）'
  async function submit(chat){
    if(busy||!field.value.trim())return
    stopVoice()
    busy=true
    state()
    clearTimeout(timer)
    const text=field.value
    try{
      const item=chat?{type:'message',data:{conversationId:MAIN_CHAT,role:'user',text,zone,mode:'queue'}}:
        {type:'record',data:{text,zone}}
      await store.batch([item],{consumeDraft:key})
      dirty=false
      field.value=current=''
      if(!box.isConnected)return
      if(chat)ui.go('chat')
      else toast('已保存到手记',1600)
    }catch(error){
      if(field.value)await store.setDraft(key,{text})
      throw error
    }finally{busy=false;state();if(!box.isConnected&&ui.page==='today')ui.render()}
  }
  function refresh(){
    const {paired,connected,bot}=store.status
    const job=store.list('work').find(w=>workState(w).ask&&!store.pendingControls().has(w.id))
    if(job){
      const row=describeWork(store,job)
      status.replaceChildren(act([icon('chat'),row.status+'　'+row.question],()=>openWork(job.id),'resume'))
      return
    }
    const last=paired&&connected&&bot&&store.transcript(MAIN_CHAT).at(-1)
    const label=last?.data?.text?.trim().slice(0,80)||'查看对话'
    status.replaceChildren(!paired?act('未配对 · 配对服务器',()=>ui.pair(),'link-pair'):
      !connected?act('离线 · 重新连接',()=>store.sync(),'link-pair'):
      !bot?act('Codex 未连接',()=>ui.go('settings'),'link-pair'):
      act([icon('chat'),label],()=>ui.go('chat'),'resume',{'aria-label':'查看对话'}))
  }
  box.flush=persist
  box.refresh=refresh
  refresh()
  state()
  return box
}
