import {createVoiceHandler} from './xfyun.mjs'
import {searchGateway} from './search.mjs'
import {secret as loadSecret} from '../bot/secrets.mjs'
import {builtinSkills} from '../bot/skills.mjs'
import {connectFences,writeFence} from './fences.mjs'
import {createServer} from 'node:http'
import {isDeepStrictEqual} from 'node:util'
import {randomBytes,randomUUID,timingSafeEqual} from 'node:crypto'
import {readFile} from 'node:fs/promises'
import {check,isId,active} from '../app/extensions.js'
import {now,conflicts,textRange} from '../app/domain.js'
import {ownerChange,internal,MAIN_CHAT,visibleToOwner} from '../app/workspace.js'
import {digest,policy,visible,invoke,verifyCode} from './gateway.mjs'
import {adoptionReceipt,checkPlanRefs,reconcileNoteProposals,reconcilePlan,reconcileWorks} from './adoption.mjs'
import {calculations} from './calculations.mjs'
import {database} from './database.mjs'
import {localEmbedding} from './local-embedding.mjs'
import {compactMedia} from './media.mjs'
import {reader,records} from './visibility.mjs'
import {ranked,resultPassage} from '../bot/recall.mjs'
import {createRuntime} from '../bot/runtime.mjs'
import {runnerClient} from '../bot/client.mjs'

const fail=(ok,message='这台设备需要重新配对')=>check(ok,message,'denied')
const secret=()=>randomBytes(32).toString('base64url')
function authenticate(t,token) {
  const device=t.read('token/'+digest(token))
  const account=t.read('device/'+device)
  fail(account && !account.revoked && account.hash===digest(token))
  return account.id
}
function invite(t) {
  const code=randomBytes(12).toString('base64url')
  const expires=Date.now()+600000
  for(const [k,v] of t.entries('invite/'))if(v<Date.now())t.drop(k)
  t.set('invite/'+digest(code),expires)
  return {code,expires}
}
function pair(t,{code,name,device}) {
  const k='invite/'+digest(String(code))
  fail(t.read(k)>Date.now(),'配对码无效或已过期')
  t.drop(k)
  const id=isId(device)&&!t.read('device/'+device)?device:randomUUID()
  const token=secret(),hash=digest(token)
  t.set('device/'+id,{id,name:String(name||'Prism').slice(0,80),hash,created:now(),revoked:false})
  t.set('token/'+hash,id)
  t.log({author:'user',operation:'pair',targetId:id})
  return {id,token,vault:t.read('vault')}
}
function prepareAdoption(t,changes){
  const movedActions=new Map(),drafts=new Map()
  for(const c of changes){
    if(c.deleted||t.read('applied/'+c.operationId))continue
    const prev=t.get(c.id)
    if(c.type==='action'&&prev?.type==='action'){
      check(c.expected===prev.v,'日程已经变化，请重新试排','conflict')
      movedActions.set(c.id,{from:prev.v,to:prev.v+1,previous:prev})
    }
    if(c.type==='artifact'&&prev?.type==='artifact'&&prev.data.kind==='plan'&&c.data?.status==='adopted'){
      check(c.expected===prev.v&&prev.data.status==='draft','草案已经变化，请重新核对','conflict')
      drafts.set(c,prev)
    }
  }
  for(const [change,plan] of drafts)checkPlanRefs(t,plan,change,movedActions)
  return {movedActions,drafts,actions:[]}
}

export function mutate(t,device,command,runtime){
  check(isId(command?.id),'缺少操作编号')
  const key='command/'+device+'/'+command.id
  const hash=digest(command)
  t.preload?.([key,...(Array.isArray(command.changes)?command.changes.slice(0,128):[]).flatMap(c=>
    ['applied/'+c?.operationId,...(c?.compensates?['log/'+c.compensates]:[])])])
  if(t.read(key)){
    check(t.read(key).hash===hash,'操作编号已使用','reused')
    return t.read(key)
  }
  const targets=[]
  if(command.purge) {
    check(isId(command.purge),'请核对删除编号')
    fail(command.purge!==MAIN_CHAT,'主对话始终保留')
    const prev=t.get(command.purge,true)
    fail(!prev||!internal(prev) && !['policy','soul'].includes(prev.type))
    if(!prev?.purged) {
      t.cascade(command.purge)
      t.beforeCommit(()=>writeFence(t,command.purge))
      t.set('generation',policy(t)+1)
      t.log({author:'user',operation:'purge',targetId:command.purge})
    }
  }else{
    check(Array.isArray(command.changes) && command.changes.length>0 && command.changes.length<=128,'请核对操作数量')
    const batch=command.adopt===true?prepareAdoption(t,command.changes):null
    const advanced=new Map(),adopted=[],resolvedNotes=[]
    const modified=new Set(command.changes.map(c=>c.id))
    const busy=command.adopt?t.list('action').filter(x=>!modified.has(x.id)&&!x.data.done).map(o=>o.data):[]
    // Apply moves before status edits regardless of the client's ordering.
    // Fingerprints and target ordering always refer to the original input.
    const entries=[...command.changes.entries()]
    if(batch?.drafts.size)entries.sort(([,a],[,b])=>Number(batch.drafts.has(a))-Number(batch.drafts.has(b)))
    for(const [index,input] of entries){
      let c=input
      fail(!c.local && isId(c.operationId))
      const k='applied/'+c.operationId
      const fingerprint=digest([device,c])
      if(t.read(k)) {
        check(t.read(k)===fingerprint,'操作凭据不匹配','reused')
        continue
      }
      if(c.type==='edit_record_text'){
        // A separate command type makes an old core fail closed. Never let
        // a thin client overwrite unseen attachment fields with empty data.
        const old=t.get(c.id)
        check(old?.type==='record'&&old.v===c.expected,'手记已有变化，请重新核对','conflict')
        check(!c.deleted&&typeof c.data?.text==='string'&&typeof c.data?.just==='boolean','请核对正文和读取范围')
        const full=t.original(old)
        c={...c,type:'record',data:{...full.data,text:c.data.text,just:c.data.just},refs:full.refs}
      }
      if(c.type==='control'){
        const w=runtime.accept(t,{...c,author:'user'})
        if(w)targets[index]={id:w.id,v:w.v}
      }else{
        check(Number.isFinite(Date.parse(c.at)),'请核对记录时间')
        if(command.adopt && c.type==='action'){
          check(!busy.some(x=>conflicts(c.data,x)),'时间有重叠，请重新试排','conflict')
          busy.push(c.data)
        }
        // Readable soul and memory edits travel as per-thread context deltas.
        // Revocation still invalidates every session, including in-flight work.
        const withdrawn=c.type==='memory'&&(c.data?.enabled===false||![undefined,'active','topic'].includes(c.data?.status))
        if(c.type==='policy'||c.deleted||c.type==='collection'||c.expected&&(['record','relation'].includes(c.type)||withdrawn))
          t.set('generation',policy(t)+1)
        const plan=batch?.drafts.get(input)
        let adoption
        if(plan){
          c=reconcilePlan(plan,c,batch.movedActions)
          adoption=adoptionReceipt(batch.actions,batch.movedActions)
          check(c.data.adoption==null||isDeepStrictEqual(c.data.adoption,adoption),'采纳回执与本次日程变更不一致，请重新同步','conflict',
            {reason:'adoption_mismatch',field:'adoption.actions',retryable:false})
        }
        const priorArtifact=!c.deleted&&c.type==='artifact'?t.get(c.id):null
        const o=ownerChange(t,c,device,adoption)
        verifyCode(o,t.compute)
        if(priorArtifact?.data.kind==='note_proposal'&&priorArtifact.data.status==='draft'&&
          !c.deleted&&o.type==='artifact'&&o.data.kind==='note_proposal'&&
          ['adopted','dismissed'].includes(o.data.status)&&
          o.data.text===priorArtifact.data.text&&o.data.title===priorArtifact.data.title&&
          o.data.occurred===priorArtifact.data.occurred&&o.data.workId===priorArtifact.data.workId){
          resolvedNotes.push({previous:priorArtifact,current:o})
        }
        if(batch&&!c.deleted&&(o.type==='action'||plan)){
          advanced.set(o.id,{from:o.v-1,to:o.v})
          if(plan)adopted.push(o)
          else batch.actions.push(o)
        }
        if(!c.compensates)runtime.accept(t,o)
        targets[index]={id:o.id,v:o.v}
      }
      t.set(k,fingerprint)
    }
    reconcileWorks(t,adopted,advanced,{skipRunning:true})
    reconcileNoteProposals(t,resolvedNotes)
    if(adopted.length||resolvedNotes.length)runtime?.reconcileLive?.(t,{adopted,advanced,resolvedNotes})
  }
  return t.set(key,{hash,targets:targets.filter(Boolean),status:'committed',at:now()})
}
async function readBody(req){
  check(req.headers['content-type']?.startsWith('application/json'),'需要 JSON 请求')
  let size=0
  const data=[]
  for await(const chunk of req) {
    size+=chunk.length;check(size<=32*1024*1024,'请分批上传')
    data.push(chunk)
  }
  let body
  try{body=JSON.parse(Buffer.concat(data).toString('utf8')||'{}')}
  catch{check(false,'JSON 格式不正确')}
  check(body&&typeof body==='object'&&!Array.isArray(body),'请使用 JSON 对象')
  return body
}
const mime={html:'text/html',css:'text/css',js:'text/javascript',woff2:'font/woff2',txt:'text/plain',svg:'image/svg+xml',webp:'image/webp'}
async function assets(req,res){
  const key=req.url.split('?')[0].slice(1)||'index.html'
  const type=mime[key.split('.').pop()]
  if(!type || !/^(fonts\/)?[\w.-]+$/.test(key))return false
  const file=await readFile(new URL('../app/'+key,import.meta.url)).catch(()=>null)
  if(!file)return false
  res.writeHead(200,{'Content-Type':type,'Cache-Control':'no-cache'})
  res.end(file);return true
}
export function safeWrite(streams,res,chunk){
  try{
    if(res.destroyed||res.writableEnded){streams.delete(res);return}
    if(res.writableLength>512000){streams.delete(res);res.end();return}
    res.write(chunk)
  }catch{
    streams.delete(res)
    try{res.destroy()}catch{}
  }
}

export function broadcast(streams,event){
  if(!streams.size)return
  const line=JSON.stringify(event)+'\n'
  for(const res of streams.keys())safeWrite(streams,res,line)
}

export async function start({sqlite,url,host='127.0.0.1',port=0,admin,runner=runnerClient(),runtimeOptions={},embedding,voiceSecret=loadSecret}={}){
  if(!sqlite&&embedding===undefined&&process.env.PRISM_LOCAL_EMBEDDING==='e1')embedding={embed:localEmbedding()}
  const db=await database({sqlite,url,embedding,beforeIndex:sqlite?null:t=>connectFences(t,process.env.PRISM_FENCES)})
  const voice=createVoiceHandler({tx:db.tx,authenticate,secret:voiceSecret})
  const streams=new Map(), attempts=new Map()
  const calculator=calculations(db.tx),computeTx=calculator.transaction
  const search=searchGateway(db.tx,{secret:loadSecret('PRISM_SEARCH_SECRET')})
  const runtime=createRuntime({tx:db.tx,computeTx,invoke,policy,visible,runner,search,semantic:db.semantic,emit:event=>db.events.emit('event',event),...runtimeOptions})
  let bot=false
  const probe=async()=>{bot=await runtime.health()}
  const health=setInterval(probe,30000)
  probe()
  function disconnect(id){
    for(const [res,device] of streams)if(id===device){
      streams.delete(res)
      res.end()
    }
  }
  db.events.on('event',e=>broadcast(streams,e))
  const keepAlive=setInterval(()=>{for(const res of streams.keys())safeWrite(streams,res,'\n')},15000)
  const server=createServer(async(req,res)=>{
    const send=(status,data)=>{res.writeHead(status,{'Content-Type':'application/json; charset=utf-8'});res.end(JSON.stringify(data))}
    res.setHeader('Cache-Control','no-store')
    res.setHeader('X-Content-Type-Options','nosniff')
    res.setHeader('X-Frame-Options','DENY')
    try{
      const origin=req.headers.origin
      if(origin==='https://prism.local' || origin===process.env.PRISM_ALLOWED_ORIGIN && origin ||
        /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin??'')) {
        res.setHeader('Access-Control-Allow-Origin',origin)
        res.setHeader('Vary','Origin')
        res.setHeader('Access-Control-Allow-Headers','content-type,authorization')
        res.setHeader('Access-Control-Allow-Methods','GET,POST,OPTIONS')
      }
      if(req.method==='OPTIONS'){res.writeHead(204);res.end();return}
      // Do not yield before readBody subscribes on ordinary POSTs. A request
      // observer may already have put the incoming stream in flowing mode.
      if(req.url.startsWith('/api/voice/')){
        if(await voice(req,res))return
        return send(404,{error:'找不到这个入口'})
      }
      if(req.method==='GET'){
        if(req.url==='/healthz'){
          let timeout
          const slow=new Promise(resolve=>{timeout=setTimeout(()=>resolve(false),2500)})
          const ok=await Promise.race([db.probe(),slow])
          clearTimeout(timeout)
          return send(ok?200:503,{ok,bot:ok&&bot})
        }
        if(await assets(req,res))return
      }
      if(req.method!=='POST'||!req.url.startsWith('/api/'))return send(404,{error:'找不到这个入口'})
      const path=req.url.slice(5), token=req.headers.authorization?.match(/^Bearer (.+)$/)?.[1]??''
      const b=await readBody(req)
      if(path==='pair'){
        const addr=req.socket.remoteAddress,n=Date.now()
        const recent=(attempts.get(addr)??[]).filter(x=>x>n-60000)
        if(recent.length>=12)return send(429,{error:'稍后再试一次'})
        attempts.set(addr,[...recent,n])
        return send(200,await db.tx(t=>pair(t,b)))
      }
      const isAdmin=admin && timingSafeEqual(Buffer.from(digest(admin)),Buffer.from(digest(token))) &&
        ['invite','devices','revoke','fences'].includes(path)
      const auth=t=>isAdmin?'admin':authenticate(t,token)
      if(path==='skills'){
        await db.tx(auth)
        return send(200,{items:builtinSkills})
      }
      if(path==='media'){
        const result=await db.tx(t=>{
          auth(t)
          const o=t.get(b.id)
          check(isId(b.id)&&o&&o.v===b.v&&['record','message','attachment','artifact'].includes(o.type)&&
            !o.local&&visibleToOwner(t,o),'原件已变化，请同步后重新打开','conflict')
          const {photo,photos,files}=t.original(o).data
          return {id:o.id,v:o.v,photo,photos,files}
        })
        return send(200,result)
      }
      if(path==='recall'){
        // Explicit, paired-device search. Return revision anchors only. Never
        // send keystrokes, local-only notes, hidden previews or vector data.
        const allowed=t=>{
          auth(t)
          fail(!t.get('policy')?.data.disabledTools?.includes('search_memory'),'已关闭助手检索')
          check(typeof b.query==='string'&&b.query.trim()&&b.query.length<=1200,'请缩短检索内容')
          return policy(t)
        }
        const epoch=await db.tx(allowed)
        const semantic=await db.semantic.query(b.query,()=>db.tx(t=>allowed(t)===epoch),undefined,
          t=>allowed(t)===epoch?records(t):[])
        const result=await db.tx(t=>{
          check(allowed(t)===epoch,'资料或权限已改变，请重新查找','conflict')
          const can=reader(t,'chat')
          const all=records(t)
          const hints=[...t.list('memory'),...t.list('relation')].filter(can)
          const rows=ranked(all,b.query,hints,semantic)
          const items=rows.slice(0,32).map(row=>{
            const {obj,semantic:byMeaning,hint}=row
            const passage=resultPassage(row,b.query)
            const item={id:obj.id,v:obj.v,match:byMeaning?'semantic':hint?'hint':row.passage?'hybrid':'lexical'}
            if(passage){
              const {start,end}=passage.text?passage:textRange(obj.data.text,passage.start,passage.end)
              if(start<end)item.passage={start,end}
            }
            return item
          })
          return {items,more:rows.length>items.length,retrieval:semantic?'hybrid':'lexical',semantic:db.semantic.status()}
        })
        return send(200,result)
      }
      if(path==='events') {
        const device=await db.tx(auth)
        fail(streams.size<32)
        streams.set(res,device)
        res.on('close',()=>streams.delete(res))
        res.on('error',()=>{streams.delete(res);res.destroy()})
        res.writeHead(200,{'Content-Type':'application/x-ndjson','X-Accel-Buffering':'no'})
        safeWrite(streams,res,'\n')
        return
      }
      if(path==='sync'){
        const compact=b.projection==='heads-v1'
        let receipt,conflict,reason
        if(b.command){
          try{
            receipt=await computeTx(t=>{
              const device=auth(t)
              // An old client may be ahead of a restored database. A rejected
              // cursor cannot authorize a write, especially a permanent erasure.
              db.checkCursor(b.cursor??0)
              return mutate(t,device,b.command,runtime)
            })
          }
          catch(e) {
            // PostgreSQL JSONB cannot represent NUL. Keep the original in the
            // device's conflict branch instead of retrying a doomed queue head.
            if(!['conflict','expired','invalid','extension','denied','22P05'].includes(e.code))throw e
            reason=e.code==='22P05'?'这条内容含有数据库不支持的字符，请编辑后重试':e.message
            conflict=await db.tx(t=>{
              auth(t)
              db.checkCursor(b.cursor??0)
              if(!b.command.purge)check(Array.isArray(b.command.changes)&&b.command.changes.every(c=>c&&typeof c==='object'),'请核对操作')
              t.log({author:'user',operation:'sync',result:e.code,operationId:b.command.id})
              return (b.command.purge?[]:b.command.changes).map(c=>{
                const o=t.get(c.id,true)
                return {id:c.id,remote:o&&!internal(o)?compact?compactMedia(o):t.original(o):null}
              })
            })
          }
        }
        const page=await db.page(b.cursor??0,auth,compact,compact&&b.activity==='work-recent-v1',b.purgeAfter)
        if(receipt && (b.command.purge||b.command.changes?.some?.(c=>c.deleted||c.expected||['message','control','policy','soul','automation'].includes(c.type))))runtime.wake()
        return send(200,{...page,bot,semantic:db.semantic.status(),receipt,conflict,reason})
      }
      const result=await computeTx(t=>{
        auth(t)
        if(path==='compute') {
          const o=t.get(b.id)
          check(active(o)&&['tool','plugin'].includes(o.type)&&o.v===b.version,'扩展已改变，请同步后再试')
          const value=t.compute(o.data,b.args)
          t.log({author:'user',operation:'compute',targetId:o.id,version:o.v,result:'read'})
          return {value}
        }
        if(path==='invite')return invite(t)
        if(path==='devices')return Array.from(t.entries('device/'),([,{hash,...d}])=>d)
        if(path==='fences' && isAdmin)return Array.from(t.entries('purge/'),([,o])=>o.id)
        if(path==='revoke'){
          const d=t.read('device/'+b.id)
          check(d,'设备不存在')
          t.drop('token/'+d.hash)
          t.set('device/'+d.id,{...d,revoked:true})
          t.log({author:'user',operation:'revoke',targetId:d.id})
          return {revoked:true}
        }
        check(false,'找不到这个操作')
      })
      if(path==='revoke')disconnect(b.id)
      send(200,result)
    }catch(e){
      if(res.headersSent){res.destroy();return}
      const known=['denied','invalid','expired','conflict','reused'].includes(e.code)
      if(!known)console.error('request failed',e.code??e.name)
      send(e.code==='denied'?403:known?400:500,{error:known?e.message:'没有保存成功，请稍后再试'})
    }
  })
  // Some Windows ephemeral ranges include ports refused by Fetch and
  // Chromium. Retry only automatic binds, never change a configured port.
  const reserved=new Set([2049,3659,4045,4190,5060,5061,6000,6566,6665,6666,6667,6668,6669,6697,10080])
  for(;;){
    await new Promise((resolve,reject)=>server.once('error',reject).listen(port,host,()=>{
      server.off('error',reject)
      resolve()
    }))
    if(port||!reserved.has(server.address().port))break
    await new Promise(resolve=>server.close(resolve))
  }
  runtime.start()
  return {origin:'http://'+host+':'+server.address().port,db,runtime,invite:()=>db.tx(invite),
    close:async()=>{clearInterval(keepAlive);clearInterval(health);server.close();server.closeAllConnections();await runtime.stop();await calculator.close();await db.close()}}
}
