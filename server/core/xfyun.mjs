/** IAT v2. Only the two authenticated control-plane endpoints run on Prism.
 * Never log credentials, tickets (the URL is a capability), PCM or hypotheses.
 */
import {createHmac,timingSafeEqual} from 'node:crypto'
import {secret as loadSecret} from '../bot/secrets.mjs'

export const PROVIDER='xfyun_iat_v2'
export const HOST='iat-api.xfyun.cn'
export const ENDPOINT='wss://'+HOST+'/v2/iat'
export const BUSINESS=Object.freeze({
  language:'zh_cn',domain:'iat',accent:'mandarin',dwa:'wpgs',ptt:1,vad_eos:2500
})
export const FRAME_BYTES=1280, FRAME_MS=40, SESSION_MS=55000, TICKET_MS=60000
const FORMAT='audio/L16;rate=16000'
const b64=s=>Buffer.from(s,'utf8').toString('base64')
const appIdOk=s=>typeof s==='string'&&/^[\w-]{1,128}$/.test(s)
const tokenOk=s=>typeof s==='string'&&/^[A-Za-z0-9_.+~\/=-]{1,256}$/.test(s)
function credentialsOk(c){
  return appIdOk(c?.appId)&&tokenOk(c.apiKey)&&tokenOk(c.apiSecret)
}

// A broken secret mount disables only voice without disclosing paths.
export function readXfyunCredentials(secret=loadSecret){
  try{
    const get=name=>secret('PRISM_XFYUN_'+name)?.trim()
    const c={appId:get('APP_ID'),apiKey:get('API_KEY'),apiSecret:get('API_SECRET')}
    return credentialsOk(c)?c:null
  }catch{return null}
}

export function signUrl(credentials,at=Date.now()){
  if(!credentialsOk(credentials))throw new TypeError('听写设置不完整')
  const {apiKey,apiSecret}=credentials
  const date=new Date(at)
  if(!Number.isFinite(date.getTime()))throw new RangeError('请检查设备时间')
  const utc=date.toUTCString()
  const origin='host: '+HOST+'\ndate: '+utc+'\nGET /v2/iat HTTP/1.1'
  const signature=createHmac('sha256',apiSecret).update(origin,'utf8').digest('base64')
  const auth=b64('api_key="'+apiKey+'", algorithm="hmac-sha256", headers="host date request-line", signature="'+signature+'"')
  return ENDPOINT+'?authorization='+encodeURIComponent(auth)+'&date='+encodeURIComponent(utc)+'&host='+HOST
}

// Check the exact canonical endpoint, fields and order we issue, not just a
// query string on an arbitrary URL. No replay beyond our local ticket window.
export function validateSignedUrl(url,credentials,now=Date.now()){
  if(typeof url!=='string'||url.length>2048||!credentialsOk(credentials))return false
  try{
    const date=new URL(url).searchParams.get('date')
    const at=Date.parse(date),age=Number(now)-at
    if(!Number.isFinite(age)||age<0||age>=TICKET_MS)return false
    const expected=Buffer.from(signUrl(credentials,at))
    const actual=Buffer.from(url)
    return actual.length===expected.length&&timingSafeEqual(actual,expected)
  }catch{return false}
}

export function issueTicket(credentials,now=Date.now()){
  const issuedAt=Math.floor(Number(now)/1000)*1000
  return {url:signUrl(credentials,issuedAt),appId:credentials.appId,
    issuedAt,expiresAt:issuedAt+TICKET_MS,business:BUSINESS}
}
export function validateTicket(t,c,now=Date.now()){
  return credentialsOk(c)&&t?.appId===c.appId&&Number.isSafeInteger(t.issuedAt)&&
    t.issuedAt%1000===0&&t.expiresAt===t.issuedAt+TICKET_MS&&
    t.issuedAt<=now&&now<t.expiresAt&&validateSignedUrl(t.url,c,now)&&
    new URL(t.url).searchParams.get('date')===new Date(t.issuedAt).toUTCString()&&
    Object.keys(t.business??{}).length===Object.keys(BUSINESS).length&&
    Object.entries(BUSINESS).every(([k,v])=>t.business[k]===v)
}

export function buildFrame(status,pcm=new Uint8Array(),appId){
  if(![0,1,2].includes(status)||!(pcm instanceof Uint8Array)||
    pcm.byteLength!==(status===2?0:FRAME_BYTES)||status===0&&!appIdOk(appId))
    throw new RangeError('听写音频格式不正确')
  const data={status,format:FORMAT,encoding:'raw',
    audio:Buffer.from(pcm.buffer,pcm.byteOffset,pcm.byteLength).toString('base64')}
  return status===0?{common:{app_id:appId},business:BUSINESS,data}:{data}
}

// Reference packetizer for tests and non-live PCM sources. Native clients
// read from bounded live buffers. Only a short final sample block is padded.
export function* pcmFrames(pcm,appId){
  if(!(pcm instanceof Uint8Array)||!pcm.length||pcm.length%2||
    pcm.length>SESSION_MS/FRAME_MS*FRAME_BYTES)throw new RangeError('请分段听写')
  for(let offset=0;offset<pcm.length;offset+=FRAME_BYTES){
    const frame=Buffer.alloc(FRAME_BYTES)
    frame.set(pcm.subarray(offset,offset+FRAME_BYTES))
    yield buildFrame(offset===0?0:1,frame,appId)
  }
  yield buildFrame(2)
}

const sequence=n=>Number.isInteger(n)&&n>=0&&n<=0x7fffffff
function invalid(){throw new TypeError('没有读懂这次听写结果')}
export class WpgsAssembler {
  // Reapply corrections in serial order after a late update. Erasing only the
  // current map would resurrect superseded text on a delayed apd or rpl.
  #events=new Map()
  #segments=new Map()
  #last=-1
  #size=0
  get text(){return [...this.#segments.values()].join('')}
  #apply(sn,{start,end,words}){
    if(start!=null){
      for(const n of this.#segments.keys())if(start<=n&&n<=end)this.#segments.delete(n)
    }
    this.#segments.set(sn,words)
  }
  accept(result){
    if(result?.ls===true&&(result.ws==null||
        result.sn==null&&Array.isArray(result.ws)&&!result.ws.length))return this.text
    const {sn,pgs,rg,ws}=result??{}
    if(!sequence(sn)||!Array.isArray(ws)||!['apd','rpl',undefined].includes(pgs))invalid()
    const words=ws.map(s=>{
      const word=s?.cw?.[0]?.w
      if(typeof word!=='string')invalid()
      return word
    }).join('')
    let start,end
    if(pgs==='rpl'){
      if(!Array.isArray(rg)||rg.length!==2||!rg.every(sequence)||rg[0]>rg[1])invalid()
      ;[start,end]=rg
    }
    const next=this.#size+words.length-(this.#events.get(sn)?.words.length??0)
    if(next>262144||this.#events.size>=4096&&!this.#events.has(sn))invalid()
    this.#size=next
    const event={start,end,words}
    this.#events.set(sn,event)
    if(sn>this.#last){this.#apply(sn,event);this.#last=sn}
    else{
      this.#segments.clear()
      for(const n of [...this.#events.keys()].sort((a,b)=>a-b))this.#apply(n,this.#events.get(n))
    }
    return this.text
  }
}

// A draft patch owns only the text inserted by this recording. A selection
// is collapsed to its end. Abort on an external edit rather than overwriting it.
export class DraftSpan {
  #expected
  #start
  #length=0
  constructor(text,caret){
    if(typeof text!=='string'||!Number.isInteger(caret)||caret<0||caret>text.length||
      /[\uD800-\uDBFF]/.test(text[caret-1])&&/[\uDC00-\uDFFF]/.test(text[caret]))invalid()
    this.#expected=text
    this.#start=caret
  }
  patch(current,words){
    if(this.#expected==null||current!==this.#expected||typeof words!=='string'){
      this.#expected=null
      return null
    }
    const start=this.#start,end=start+this.#length
    this.#expected=current.slice(0,start)+words+current.slice(end)
    this.#length=words.length
    return {start,end,words}
  }
  detach(){this.#expected=null}
}

const errors=new Map([
  [10105,'听写授权没有通过，请检查设置。'],[10106,'听写设置不完整。'],[10107,'有一项听写设置不合适。'],
  [10163,'听写服务没有接受这次设置。'],[10165,'这段声音没有传完整。'],
  [10313,'缺少听写应用编号，请检查设置。'],[11200,'听写授权或剩余次数不足。'],
  [11201,'今天的听写次数用完了。'],[11202,'听写服务暂时繁忙。'],
  [10114,'听写连接超时了。'],[10019,'这次听写等得太久了。'],[10043,'听写服务无法读取这段声音。']
])
export function errorMessage(code){
  return '草稿还在。'+(errors.get(Number(code))??'暂时无法听写。')+'可以直接输入文字。'
}
export function acceptResponse(assembler,message){
  if(!Number.isInteger(message?.code))invalid()
  if(message.code!==0)return {text:assembler.text,final:true,error:errorMessage(message.code)}
  const {result,status}=message.data??{}
  if(![0,1,2].includes(status)&&result?.ls!==true)invalid()
  if(result!=null)assembler.accept(result)
  return {text:assembler.text,final:status===2||result?.ls===true}
}

const STATUS='/api/voice/status', TICKET='/api/voice/xfyun/ticket'
const LIMIT_KEY='private/voice/xfyun-iat-v2'
async function emptyBody(req){
  if(!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type']??''))return false
  if(Number(req.headers['content-length'])>128)return false
  let body=''
  for await(const chunk of req.iterator({destroyOnReturn:false})){
    if(body.length+chunk.length>128)return false
    body+=chunk.toString('latin1')
  }
  return /^[ \t\n\r]*\{[ \t\n\r]*\}[ \t\n\r]*$/.test(body)
}

/** Call after existing CORS/OPTIONS, before GET assets and POST body parsing.
 * tx and authenticate are Prism's synchronous-in-transaction device checks.
 * The only persisted data is a per-server count of issued tickets by UTC+8
 * day. Local credentials and actual vendor quota remain provider-enforced.
 */
export function createVoiceHandler({tx,authenticate,secret,now=Date.now,dailyLimit=500}){
  if(typeof tx!=='function'||typeof authenticate!=='function'||!Number.isSafeInteger(dailyLimit)||dailyLimit<1)
    throw new TypeError('需要设备认证与听写次数限制')
  return async function voice(req,res){
    const status=req.url===STATUS
    if(!status&&req.url!==TICKET)return false
    res.setHeader('Cache-Control','private, no-store')
    res.setHeader('X-Content-Type-Options','nosniff')
    res.setHeader('Referrer-Policy','no-referrer')
    function send(code,body){
      if(!req.complete){res.setHeader('Connection','close');req.resume()}
      res.writeHead(code,{'Content-Type':'application/json; charset=utf-8'})
      res.end(JSON.stringify(body))
      return true
    }
    const denied=()=>send(403,{error:'这台设备需要重新配对'})
    const unavailable=()=>send(503,{error:'听写暂时不可用，可以直接输入文字。'})
    if(req.method!==(status?'GET':'POST')){
      res.setHeader('Allow',status?'GET':'POST')
      return send(405,{error:'找不到这个入口'})
    }
    const token=req.headers.authorization?.match(/^Bearer ([A-Za-z0-9_-]{1,512})$/)?.[1]
    if(!token)return denied()
    try{
      if(status?(req.headers['transfer-encoding']!=null||Number(req.headers['content-length']??0)!==0):!await emptyBody(req))
        return send(400,{error:'这个入口不接收听写内容'})
      const reply=await tx(t=>{
        const device=authenticate(t,token)
        if(!device||typeof device!=='string'||device==='admin')return [403]
        const c=readXfyunCredentials(secret)
        if(status)return [200,{configured:!!c,provider:PROVIDER}]
        if(!c)return [503]
        const at=Number(now()),day=Math.floor((at+8*3600000)/86400000)
        const previous=t.read(LIMIT_KEY)
        const count=previous&&previous.day>=day?previous.count:0
        if(count>=dailyLimit)return [429,{error:errorMessage(11201)}]
        const ticket=issueTicket(c,at)
        t.set(LIMIT_KEY,{day:Math.max(previous?.day??day,day),count:count+1})
        return [200,ticket]
      })
      if(reply[0]===403)return denied()
      if(reply[0]===503)return unavailable()
      return send(...reply)
    }catch(e){
      return e?.code==='denied'?denied():send(500,{error:'听写连接暂时不可用，可以直接输入文字。'})
    }
  }
}
