import {memoryTier} from '../app/domain.js'

const fortnight=14*86400000
const normalize=text=>String(text??'').normalize('NFKC').toLowerCase()

// Segment CJK runs independently of Latin words and digits. A number change
// can distinguish two facts even when almost every other word is identical.
function terms(value){
  const text=normalize(value),words=new Set()
  for(const [part] of text.matchAll(/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]+|[a-z0-9]+/gu)){
    if(/^[a-z0-9]/u.test(part)){words.add(part);continue}
    let last
    for(const ch of part){
      if(last)words.add(last+ch)
      last=ch
    }
    if(part===last)words.add(part)
  }
  return {words,numbers:(text.match(/[+-]?\d+(?:\.\d+)?/gu)??[]).join('|')}
}
function similarity(a,b){
  if(!a.words.size||a.numbers!==b.numbers)return 0
  let shared=0
  for(const word of a.words)if(b.words.has(word))shared++
  return shared/(a.words.size+b.words.size-shared)
}

export function resurrects(t,text,now,ownerTexts=[]){
  let candidate
  for(const o of t.list('memory')){
    if(!['archived','disabled'].includes(o.data.status)&&o.data.enabled!==false)continue
    const at=Date.parse(o.updated)
    if(!(at>=now-fortnight&&at<=now))continue
    candidate??=terms(text)
    if(similarity(candidate,terms(o.data.text))<.8)continue
    // Background reflection may cite an older statement. Only fresh owner
    // evidence after the withdrawal can reinstate it.
    if(!ownerTexts.some(s=>s.at>=at&&similarity(candidate,terms(s.text))>=.5))return true
  }
  return false
}

const secret=/\b(?:sk-[\w-]{12,}|gh[pousr]_\w{16,}|AKIA[A-Z0-9]{16}|bearer\s+[\w./+=-]{8,})|-----BEGIN [A-Z ]*PRIVATE KEY-----|(?:api[ _-]?key|access[ _-]?token|token|password|passwd|secret|密码|口令|密钥|令牌)\s*["']?\s*(?:[:=]|是|为)\s*\S/iu
export const sensitive=value=>secret.test(normalize(value))

const schedule=/(?:今天|明天|后天|今晚|今早|本周|下周|周[一二三四五六日天]|星期[一二三四五六日天]|\d{4}-\d\d-\d\d).{0,16}(?:\d{1,2}:\d\d|[\d一二两三四五六七八九十]{1,3}\s*[点时]|开会|会议|见面|提醒|截止|预约|提交)|(?:\d{1,2}:\d\d|[\d一二两三四五六七八九十]{1,3}\s*点).{0,8}(?:开会|会议|见面|出发|取件|提交)/u
const appointment=/\b(?:today|tomorrow|tonight)\b.{0,32}\b(?:meeting|appointment|deadline|\d{1,2}(?::\d\d|\s*[ap]m))\b|\b(?:meeting|appointment|deadline)\b.{0,24}\b(?:today|tomorrow|tonight)\b/iu
const task=/(?:任务|工单|待办|进度|构建|部署|测试|状态).{0,20}(?:完成|结束|进行中|待处理|已取消|已关闭|已提交|已通过|失败|成功|阻塞|\d{1,3}%)|(?:已完成|完成了|取消了).{0,12}(?:任务|工单|待办)/u
const workStatus=/\b(?:task|ticket|issue|build|deployment|status|todo|progress)\b.{0,32}(?:\b(?:pending|done|completed?|in progress|closed|blocked|failed|passed|cancelled)\b|\d{1,3}%)/iu
const recurring=/每天|每周|通常|习惯|一直|长期|偏好|例行|一般|喜欢|\b(?:every|usually|prefer|always)\b/iu
export function transientCore(data){
  if(memoryTier(data)!=='core')return false
  const text=normalize([data.title,data.text].join(' '))
  return !recurring.test(data.text)&&[task,workStatus,schedule,appointment].some(re=>re.test(text))
}
