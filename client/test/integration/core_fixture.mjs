// The real service and SQL store run in memory. No model, user configuration,
// secrets, journal, external server or network service is involved.
import {channel} from 'node:diagnostics_channel'
import {createHash, randomBytes} from 'node:crypto'
import {createInterface} from 'node:readline'
import {setTimeout as delay} from 'node:timers/promises'

for (const key of Object.keys(process.env)) {
  if (/^(PRISM_|OPENAI_|CODEX_|PG)/.test(key)) delete process.env[key]
}

const {start} = await import('../../../server/core/service.mjs')
const {invoke,policy} = await import('../../../server/core/gateway.mjs')
const {uuid} = await import('../../../server/app/domain.js')
const {quantize} = await import('../../../server/core/local-embedding.mjs')
const {seedMarkers} = await import('../../../server/tests/purge-data.mjs')
const answer = value => process.stdout.write(JSON.stringify(value) + '\n')
const trace = []
let leaked = false
let eventOpen = false
let dropNext = false
// Passive wire assertions. Never record credentials, input text or reply bodies.
channel('http.server.request.start').subscribe(({request:req}) => {
  const parts = []
  req.on('data', buf => parts.push(buf))
  req.on('end', () => {
    const raw = Buffer.concat(parts).toString('utf8')
    leaked ||= raw.includes('PRIVATE_CANARY') || raw.includes('DRAFT_CANARY') || raw.includes('LOCAL_IAT_SENTINEL') || raw.includes('authorization=')
    const body = JSON.parse(raw || '{}')
    if (dropNext && req.url==='/api/sync' && body.command) {
      dropNext=false
      // Simulate a transport failure after COMMIT, before the HTTP receipt.
      // Leave both service.mjs and its database implementation untouched.
      service.db.events.once('event',event=>{
        if(event.type==='changed')req.socket.destroy()
      })
    }
    const changes = body.command?.changes ?? []
    if (req.url === '/api/events') eventOpen = true
    trace.push({
      url:req.url, method:req.method,
      auth:!!req.headers.authorization?.startsWith('Bearer '),
      json:req.headers['content-type']?.startsWith('application/json'),
      encoding:req.headers['accept-encoding'],
      projection:body.projection, activity:body.activity, cursor:body.cursor,
      mark:body.purgeAfter?.split('.')[0], command:!!body.command,
      fingerprint:body.command && createHash('sha256').update(JSON.stringify(body.command)).digest('hex'),
      changes:changes.map(c => ({type:c.type,expected:c.expected,fields:Object.keys(c.data)})),
    })
  })
})

const axis = n => quantize(Array.from({length:1024},(_,i) => i===n?1:0))
const embedding = {paceMs:1,embed: async input => input.map(x=>axis(x.includes('河岸')?1:2))}
let release, delta
const runner = {
  enabled:process.argv.includes('--chat'), health:async()=>true, forget:async()=>{},
  async turn({signal,onDelta}) {
    delta = onDelta
    await new Promise(resolve => {
      release = resolve
      signal.addEventListener('abort',resolve,{once:true})
    })
    return {text:'持久化回答', usage:{inputTokens:8,outputTokens:3}}
  },
}
const signer = new Map(['APP_ID','API_KEY','API_SECRET'].map(k=>[
  'PRISM_XFYUN_'+k, randomBytes(16).toString('hex')
]))
let configured = false
const service = await start({
  voiceSecret: key => configured ? signer.get(key) : undefined,
  sqlite:':memory:',host:'127.0.0.1',port:0,embedding,runner,
  runtimeOptions:{intervalMs:60000,lookDelay:86400000,backgroundMs:86400000,tidy:false},
})
answer({origin:service.origin,code:(await service.invite()).code})
async function until(condition) {
  for(let i=0;i<250;i++){
    if(condition())return
    await delay(20)
  }
  throw Error('Fixture timeout')
}
const commands=createInterface({input:process.stdin,crlfDelay:Infinity})
try {
  for await(const line of commands) {
    if (line==='close') break
    switch(line) {
      case 'trace': answer({trace:trace.splice(0),leaked}); break
      case 'skills':
        answer(await service.db.tx(t=>{
          const run={kind:'chat',id:uuid(),workId:uuid(),policy:policy(t)}
          const call=(name,args)=>invoke(t,{name,args,run,operationId:uuid()})
          const items=call('discover',{kind:'skill'}).items
          return {items:items.map(({id,version})=>call('describe',{id,version}))}
        }))
        break
      case 'propose-skill':
        answer(await service.db.tx(t=>invoke(t,{
          name:'apply_change',operationId:uuid(),run:{kind:'chat',id:uuid(),workId:uuid(),policy:policy(t)},
          args:{type:'skill',data:{title:'训练部位',whenToUse:'健身打卡',text:'记录明确提到的部位。'}}
        })))
        break
      case 'voice-on': configured=true; answer({ok:true}); break
      case 'voice-quota':
        await service.db.tx(t=>t.set('private/voice/xfyun-iat-v2',
          {day:Math.floor((Date.now()+28800000)/86400000),count:500}))
        answer({ok:true})
        break
      case 'drop': dropNext=true;answer({ok:true});break
      case 'seed': await service.db.tx(t=>seedMarkers(t,1028)); answer({ok:true}); break
      case 'settle': answer(await service.db.semantic.settle(5000)); break
      case 'widget-schedule':
        await service.db.tx(t=>t.put('action',{
          title:'Delegated',start:'2099-01-02T11:00:00.000Z',end:'2099-01-02T12:00:00.000Z',
          detail:'HIDDEN_BODY'
        },'delegated-id',{author:'bot',operationId:uuid()}))
        answer({ok:true})
        break
      case 'proposals':
        answer(await service.db.tx(t=>{
          const message=t.list('message').find(m=>m.data.text==='月台交换')
          const run={kind:'chat',id:uuid(),messageId:message.id,workId:uuid(),
            conversationId:message.data.conversationId,policy:policy(t)}
          const propose=text=>invoke(t,{run,operationId:uuid(),name:'apply_change',
            args:{type:'artifact',data:{kind:'note_proposal',text,origin:'conversation_distilled'}}}).id
          return {adopt:propose('我在月台换了车。'),local:propose('日记草案'),dismiss:propose('备选')}
        }))
        break
      case 'events': await until(()=>eventOpen); answer({ok:true}); break
      case 'delta':
        await service.runtime.tick()
        await until(()=>delta)
        delta('临时🌱')
        delta('预览')
        answer({ok:true})
        break
      case 'finish':
        release()
        await service.runtime.idle()
        answer({ok:true})
        break
      case 'counts':
        answer(await service.db.tx(t=>({notes:t.list('record').length,
          private:t.get('private')!==undefined,history:t.history('shared').length})))
        break
      default: throw Error('Unknown local fixture command')
    }
  }
} finally {
  commands.close()
  release?.()
  await service.close()
}
