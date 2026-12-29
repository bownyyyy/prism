import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {Store} from '../app/store.js'
import {uuid} from '../app/domain.js'
if(!process.env.COMPOSE_PROJECT_NAME?.startsWith('prism-current-qa'))throw Error('请使用独立 QA 数据库')
const host='http://127.0.0.1:'+process.env.PRISM_PORT
const docker=(...args)=>execFileSync('docker',['compose',...args],{encoding:'utf8'}).trim()
const runtime=docker('exec','-T','core','node','-p','process.arch')
const pg=docker('exec','-T','database','psql','-U','prism','-d','prism','-Atc','show server_version')
const pgMachine=docker('exec','-T','database','uname','-m')
const pgHost=({x86_64:'amd64',aarch64:'arm64'})[pgMachine]??pgMachine
const cli=docker('exec','-T','codex-runner','codex','--version')
const arch=docker('exec','-T','codex-runner','node','-p','process.arch')
assert.equal(runtime,'arm64')
assert.equal(arch,'arm64')
const device=async code=>{
  const d=await new Store().init({load:()=>({}),write:()=>{}})
  await d.pair(host,code,'QA')
  d.stop()
  return d
}
const a=await device(JSON.parse(docker('exec','-T','core','node','core/admin.mjs','invite')).code)
const b=await device(await a.invite())
const key=uuid()
const item=await a.save('record',{text:key,just:true})
await a.sync();await b.sync()
assert.equal(b.get(item.id).data.text,key)
const tool=await b.save('plugin',{title:'隔离计算'+key,code:'x=>x*8',sample:2,expectedResult:16})
assert.equal(await b.invoke(tool.id,7),56)
const message=await b.save('conversation',{title:'模型离线时'})
await b.save('message',{conversationId:message.id,role:'user',text:'只用于离线回归'})
await b.sync();await a.sync()
assert(a.list('work').some(x=>x.data.conversationId===message.id&&x.data.status==='queued'))
await a.purge(item.id)
await a.sync();await b.sync()
assert(!b.get(item.id))
await a.revoke(b.status.deviceId)
await assert.rejects(b.sync(),/重新配对/)
console.log(JSON.stringify({runtime,runner:arch,cli,postgres:pg,pgHost,paired:true,synced:true,plugin:true,offlineModelQueued:true,erased:true,revoked:true}))
