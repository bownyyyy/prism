// Real, disposable prism-core. Never import a production model configuration,
// capture device credentials, or persist any of the synthetic vault.
import {channel} from 'node:diagnostics_channel'
import {createInterface} from 'node:readline'
for (const k of Object.keys(process.env)) {
  if (/^(PRISM_|OPENAI_|CODEX_|PG)/.test(k)) delete process.env[k]
}
const {start}=await import('../../../server/core/service.mjs')
const send=data=>process.stdout.write(JSON.stringify(data)+'\n')
const trace=[],changes=[],calculations=[]
let leaked=false
channel('http.server.request.start').subscribe(({request})=>{
  const chunks=[]
  request.on('data',x=>chunks.push(x))
  request.on('end',()=>{
    const raw=Buffer.concat(chunks).toString('utf8')
    leaked ||= /PRIVATE_CANARY|DRAFT_CANARY/.test(raw)
    const b=JSON.parse(raw||'{}')
    trace.push(request.url)
    if(request.url==='/api/compute') calculations.push({
      id:b.id,version:b.version,args:b.args,method:request.method,
      authenticated:request.headers.authorization?.startsWith('Bearer ')===true,
    })
    for(const change of b.command?.changes??[]) changes.push({
      id:change.id,type:change.type,expected:change.expected,migration:change.migration
    })
  })
})
const service=await start({sqlite:':memory:',host:'127.0.0.1',port:0,
  runner:{enabled:false,health:async()=>true,forget:async()=>{}},
  runtimeOptions:{intervalMs:60000,lookDelay:86400000,backgroundMs:86400000,tidy:false}})
if(process.argv.includes('--plugin')){
  // Only the screenshot fixture starts with a calculator. The device
  // integration tests install and verify their plugin via the real /sync.
  await service.db.tx(t=>t.put('plugin',{title:'粉水比',version:'1.2',
    code:'x => x.water / x.powder',sample:{powder:15,water:240},expectedResult:16},
    'brew-ratio',{author:'user'}))
}
send({origin:service.origin,code:(await service.invite()).code})
const commands=createInterface({input:process.stdin,crlfDelay:Infinity})
try {
  for await (const line of commands) {
    if(line==='close') break
    if(line==='report') send({trace,changes,calculations,leaked})
    else if(line==='invite') send({code:(await service.invite()).code})
    else if(line==='reset') {
      trace.length=changes.length=calculations.length=0
      send({ok:true})
    } else throw Error('Unknown fixture operation')
  }
} finally {
  commands.close()
  await service.close()
}
