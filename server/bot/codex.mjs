import {spawn, execFileSync} from 'node:child_process'
import {once} from 'node:events'
import {mkdtemp, mkdir, writeFile, rm} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {createInterface} from 'node:readline'
import {REPLY_ONLY_FEATURES_OFF} from './orca.mjs'

export const VERSION = '0.180.0'
const safeConfig = {
  ...REPLY_ONLY_FEATURES_OFF,
  'features.plugins':false, 'features.goals':false, 'features.multi_agent_v2':false,
  'features.host_skills_read':false, 'features.shell_snapshot':false,
  'features.enable_request_compression':false, 'features.external_agent_memory_import':false,
  'analytics.enabled':false,'history.persistence':'none',
  'allow_login_shell':false, web_search:'disabled',
}
const textInput = text=>({type:'text',text,text_elements:[]})
const failure = code => Object.assign(new Error(code), {code})

// Provider messages and stderr may echo credentials or conversation text.
// Only return a fixed category, never the matching line or request payload.
function diagnostic(detail){
  const text=String(detail??'')
  if(/authenticat|unauthorized|forbidden|401|403/i.test(text))return 'authorization'
  if(/rate limit|quota|429/i.test(text))return 'rate_limit'
  if(/timed? ?out|timeout/i.test(text))return 'timeout'
  if(/connection|network|ECONN/i.test(text))return 'connection'
  if(/context length|context window/i.test(text))return 'context_length'
  if(/invalid.*schema|invalid.*tool/i.test(text))return 'tool_schema'
  if(/panic|out of memory/i.test(text))return 'process_failure'
  return 'unknown'
}

// Deployment configuration belongs to the runner, never to individual requests.
export function providerOptions({baseUrl,reasoningEffort}={}) {
  if(reasoningEffort!==undefined&&!['none','minimal','low','medium','high','xhigh'].includes(reasoningEffort))
    throw failure('invalid_PRISM_CODEX_REASONING_EFFORT')
  if(baseUrl!==undefined){
    const invalid=()=>failure('invalid_PRISM_CODEX_BASE_URL')
    if(typeof baseUrl!=='string'||!/^(https?):\/\/[^/]/i.test(baseUrl)||/[\s\\@?#\u0000-\u001f\u007f]/.test(baseUrl))throw invalid()
    let url
    try {url=new URL(baseUrl)} catch {throw invalid()}
    if(url.username||url.password||url.port==='0'||(url.protocol!=='https:'&&
      !['127.0.0.1','[::1]','localhost'].includes(url.hostname)))throw invalid()
    baseUrl=url.href.replace(/\/+$/,'')
  }
  return {baseUrl,reasoningEffort}
}

/** One ephemeral, dynamic-tools-only app-server per live conversation. No resume from disk. */
export async function openSession({instructions, tools, model, apiKey, binary = 'codex', fixturePort, syntheticLogin = undefined, debug,baseUrl,reasoningEffort}) {
  const config=providerOptions({baseUrl,reasoningEffort})
  if(config.baseUrl&&(fixturePort!==undefined||syntheticLogin))throw failure('conflicting_provider')
  const provider=syntheticLogin||(config.baseUrl?'prism_responses':'prism_openai')
  const dir = await mkdtemp(join(tmpdir(), 'prism-codex-'))
  const env = Object.fromEntries(['PATH','SystemRoot','WINDIR','COMSPEC','PATHEXT'].filter(k=>process.env[k]).map(k=>[k,process.env[k]]))
  for (const key of ['HOME','USERPROFILE','APPDATA','LOCALAPPDATA','TEMP','TMP','TMPDIR','CODEX_HOME']) env[key]=dir
  const cwd=join(dir,'empty')
  let child, threadId, current, closed, counter=0
  const pending=new Map()
  const write = obj=>child.stdin.write(JSON.stringify(obj)+'\n')
  const fail = err=>{
    for (const {reject,timer} of pending.values()) {clearTimeout(timer);reject(err)}
    pending.clear()
    current?.reject(err)
  }
  async function close() {
    if (closed) return closed
    closed = (async()=>{
      fail(failure('closed'))
      if (child?.pid && child.exitCode===null && child.signalCode===null) {
        const done = once(child,'exit').catch(()=>{})
        child.stdin.end()
        const kill = setTimeout(()=>child.kill('SIGKILL'),1500)
        await done
        clearTimeout(kill)
      }
      await rm(dir,{recursive:true,force:true,maxRetries:5,retryDelay:100})
    })()
    return closed
  }
  function rpc(method,params){
    return new Promise((resolve,reject)=>{
      if(closed || !child?.stdin.writable) return reject(failure('closed'))
      const id=++counter
      const timer=setTimeout(()=>{pending.delete(id);reject(failure('rpc_timeout'))},30000)
      pending.set(id,{method,resolve,reject,timer})
      write({id,method,params})
    })
  }
  async function request({id,method,params:p}){
    const turn = current
    if (method!=='item/tool/call' || !turn || p.threadId!==threadId || p.turnId!==turn.id ||
        p.namespace || !tools.some(t=>t.name===p.tool) || turn.signal.aborted) {
      write({id,error:{code:-32601,message:'Not available'}})
      return
    }
    let result
    try{
      const out=await turn.onTool({name:p.tool,args:p.arguments,callId:p.callId})
      result={success:!out?.error,contentItems:[{type:'inputText',text:JSON.stringify(out??null)}]}
    }catch{
      result={success:false,contentItems:[{type:'inputText',text:'Tool unavailable'}]}
    }
    if(current===turn&&!closed) write({id,result})
  }
  function receive(line){
    const msg=JSON.parse(line)
    if (msg.method && msg.id!=null) return void request(msg).catch(()=>fail(failure('invalid_request')))
    if (msg.id!=null){
      const p=pending.get(msg.id)
      if (!p) return
      pending.delete(msg.id)
      clearTimeout(p.timer)
      if(msg.error){debug?.(p.method,diagnostic(msg.error.message));p.reject(failure('rpc_'+p.method))}
      else p.resolve(msg.result)
      return
    }
    const {method,params:p}=msg, t=current
    if (!t || p?.threadId!==threadId) return
    if (method==='turn/started') t.id=p.turn.id
    if ((p.turnId??p.turn?.id)!==t.id) return
    if (method==='item/agentMessage/delta') t.onDelta(p.delta)
    if (method==='thread/tokenUsage/updated') t.usage=p.tokenUsage.total
    if (method==='thread/compacted'||p.item?.type==='contextCompaction') t.compacted=true
    if (method==='item/completed' && p.item.type==='agentMessage') {
      if (p.item.phase!=='commentary') t.text=p.item.text
    }
    if (method==='turn/completed') {
      if (p.turn.status==='completed') t.resolve()
      else {
        debug?.('turn',diagnostic(p.turn.error?.message))
        t.reject(failure(p.turn.status==='interrupted'?'interrupted':'model_failed'))
      }
    }
  }
  let total=null
  async function turn({text,images=[],onDelta=()=>{},onTool,signal=new AbortController().signal}){
    if (current) throw failure('busy')
    signal.throwIfAborted()
    const done=Promise.withResolvers()
    done.promise.catch(()=>{})
    const t=current={...done,text:'',onDelta,onTool,signal,usage:null,compacted:false}
    const abort=()=>{
      if (t.id) rpc('turn/interrupt',{threadId,turnId:t.id}).catch(()=>{})
      done.reject(failure('interrupted'))
    }
    signal.addEventListener('abort',abort,{once:true})
    try{
      const input=[textInput(text),...images.filter(url=>/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/]+=*$/.test(url)).map(url=>({type:'image',url}))]
      const start=await rpc('turn/start',{threadId,input,effort:config.reasoningEffort})
      t.id=start.turn.id
      if(signal.aborted) abort()
      await done.promise
      const usage=t.usage&&Object.fromEntries(Object.entries(t.usage).map(([k,v])=>[k,v-(total?.[k]??0)]))
      total=t.usage??total
      return {text:t.text,usage,compacted:t.compacted,model}
    } finally {signal.removeEventListener('abort',abort);current=null}
  }
  async function steer(text){
    if (!current?.id) throw failure('not_running')
    return rpc('turn/steer',{threadId,expectedTurnId:current.id,input:[textInput(text)]})
  }
  try{
    await mkdir(cwd)
    env.TMP=env.TMPDIR=env.TEMP=join(dir,'tmp')
    await mkdir(env.TMP)
    if (fixturePort!==undefined) {
      if (!Number.isSafeInteger(fixturePort)||fixturePort<1||fixturePort>65535) throw failure('port')
      if (apiKey!=='local-fixture'||syntheticLogin) throw failure('unsafe_fixture')
    }
    if (syntheticLogin) {
      // Only the standalone opt-in test uses CLI-managed ChatGPT login. No file is read or copied here.
      for (const key of ['HOME','USERPROFILE','APPDATA','LOCALAPPDATA','CODEX_HOME']) {
        if (process.env[key]) env[key]=process.env[key]
        else delete env[key]
      }
    } else if (apiKey) {
      env.OPENAI_API_KEY=apiKey
      const endpoint=fixturePort?'http://127.0.0.1:'+fixturePort+'/v1':config.baseUrl??'https://api.openai.com/v1'
      const host=new URL(endpoint).hostname
      // Local gateways require no external model connection, including on retry.
      if(['127.0.0.1','[::1]','localhost'].includes(host)){
        Object.assign(env,{NO_PROXY:host==='[::1]'?'::1,[::1]':host,
          HTTP_PROXY:'http://127.0.0.1:1',HTTPS_PROXY:'http://127.0.0.1:1'})
      }
      await writeFile(join(dir,'config.toml'),`model_provider="${provider}"
[model_providers.${provider}]
name="${config.baseUrl?'Prism Responses':'Prism OpenAI'}"
base_url=${JSON.stringify(endpoint)}
env_key="OPENAI_API_KEY"
wire_api="responses"
`)
    } else throw failure('not_configured')
    const options={cwd,env,windowsHide:true}
    const version=execFileSync(binary,['--version'],{...options,timeout:10000,encoding:'utf8'}).trim()
    if (version!=='codex-cli '+VERSION) throw failure('wrong_codex_version')
    const args=['app-server']
    child=spawn(binary,args,{...options,stdio:['pipe','pipe',fixturePort?'inherit':'pipe']})
    let stderrTail=Buffer.alloc(0)
    child.stderr?.on('data',chunk=>{
      stderrTail=Buffer.concat([stderrTail,chunk.subarray(-2048)]).subarray(-2048)
    })
    child.once('error',err=>{debug?.('launch',err?.code??'error');fail(failure('launch_failed'))})
    child.once('exit',(code,sig)=>{
      if((code||sig)&&!closed)debug?.('exit',diagnostic(stderrTail),{code,sig})
      fail(failure('exited'))
    })
    child.stdin.on('error',()=>fail(failure('closed')))
    createInterface({input:child.stdout}).on('line',line=>{
      try{receive(line)}catch{fail(failure('protocol_error'))}
    })
    await rpc('initialize',{clientInfo:{name:'prism',version:'1.0.0'},capabilities:{experimentalApi:true}})
    write({method:'initialized'})
    const opened=await rpc('thread/start',{
      modelProvider:provider,ephemeral:true, isolatedDynamicTools:true, dynamicTools:tools, baseInstructions:instructions,
      developerInstructions:'仅可使用此回合提供的工具。',config:safeConfig,approvalPolicy:'never',sandbox:'read-only',environments:[],cwd,model
    })
    if (opened.isolatedDynamicTools!==true || opened.modelProvider!==provider) {
      debug?.('isolation','isolation_unconfirmed')
      throw failure('isolation_unconfirmed')
    }
    model=opened.model
    threadId=opened.thread.id
    return {turn,steer,close,get alive(){return !closed&&child.exitCode===null&&!child.signalCode}}
  }catch(err){await close();throw err}
}






