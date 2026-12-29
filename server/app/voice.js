import {native,call} from './native.js'
import {dialog,main,act,ib,flex,icon,note,toast} from './ui.js'

// Dictation only edits the focused draft. Nothing is sent or saved as a record.
let cancel, consent=false
export function stopVoice(){cancel?.()}
export function microphone(text,label='听写'){
  const button=ib('mic',label,start,'icon-btn microphone')
  button.setAttribute('aria-pressed','false')
  let selection
  button.onpointerdown=()=>{selection=[text.selectionStart,text.selectionEnd]}
  function insert(words){
    if(!text.isConnected||text.readOnly||text.disabled||!words)return
    text.setRangeText(words,text.selectionStart,text.selectionEnd,'end')
    text.dispatchEvent(new Event('input',{bubbles:true}))
  }
  async function start(){
    const range=selection||[text.selectionStart,text.selectionEnd]
    selection=null
    text.focus()
    text.setSelectionRange(...range)
    if(native){
      insert(await call('dictate'))
      return
    }
    if(button.getAttribute('aria-pressed')==='true'){stopVoice();return}
    const Recognition=window.SpeechRecognition||window.webkitSpeechRecognition
    if(!Recognition){
      toast('浏览器不支持听写。Windows 可按 Win + H，手机可用键盘上的麦克风。')
      return
    }
    if(!consent){
      const d=dialog('浏览器听写')
      d.append(note('浏览器可能将音频发送给语音服务商。识别结果只填入草稿。'),
        flex(main('开始听写',()=>{consent=true;selection=range;d.close();button.click()}),act('取消',d.closePanel)))
      return
    }
    stopVoice()
    const recognition=new Recognition()
    recognition.lang=document.documentElement.lang||'zh-CN'
    recognition.interimResults=false
    const end=()=>{
      if(cancel!==abort)return
      cancel=null
      button.setAttribute('aria-pressed','false')
      button.setAttribute('aria-label',label)
      button.title=label
      button.replaceChildren(icon('mic'))
      document.removeEventListener('visibilitychange',hide)
      document.removeEventListener('pointerdown',outside,true)
      document.removeEventListener('focusin',outside,true)
    }
    const abort=()=>{end();recognition.abort()}
    const hide=()=>{if(document.hidden)abort()}
    const outside=e=>{if(!button.contains(e.target)&&e.target!==text)abort()}
    cancel=abort
    recognition.onresult=e=>{
      if(cancel===abort)insert(Array.from(e.results).slice(e.resultIndex).filter(r=>r.isFinal).map(r=>r[0].transcript).join(''))
    }
    recognition.onerror=e=>{
      if(cancel!==abort)return
      end()
      if(e.error!=='aborted')toast(({'not-allowed':'请允许浏览器使用麦克风。','no-speech':'没有识别到语音，请再试一次。','audio-capture':'麦克风不可用。'})[e.error]||'听写服务不可用，可改用系统听写。')
    }
    recognition.onend=end
    try{recognition.start()}catch{end();toast('听写启动失败，请检查麦克风权限。');return}
    button.title='停止听写'
    button.setAttribute('aria-label',button.title)
    button.setAttribute('aria-pressed','true')
    button.replaceChildren(icon('stop'))
    document.addEventListener('visibilitychange',hide)
    document.addEventListener('pointerdown',outside,true)
    document.addEventListener('focusin',outside,true)
  }
  return button
}
