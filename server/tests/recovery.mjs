// Use only with two dedicated disposable compose projects and their own generation/.local.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {readFileSync,copyFileSync,constants,existsSync,chownSync} from 'node:fs'
import {basename,dirname,resolve,join} from 'node:path'
import {Store} from '../app/store.js'
import {uuid} from '../app/domain.js'
const suffix=uuid().slice(0,8)
const original=process.env.COMPOSE_PROJECT_NAME
if(!original?.startsWith('prism-current-qa')) throw Error('需要专用 QA 工程')
const restoreRoot=process.env.PRISM_TEST_EMPTY_RESTORE
const key=resolve('.secrets/recovery.pem')
if(restoreRoot)assert(!existsSync(join(restoreRoot,'.secrets'))&&!existsSync(join(restoreRoot,'.local')))
const docker=(...args)=>execFileSync('docker',['compose',...args],{encoding:'utf8'}).trim()
const node=(...args)=>execFileSync(process.execPath,args,{encoding:'utf8'}).trim()
async function client(){
  const device=await new Store().init({load:()=>({}),write:()=>{}})
  const code=JSON.parse(docker('exec','-T','core','node','core/admin.mjs','invite')).code
  await device.pair('http://127.0.0.1:'+process.env.PRISM_PORT,code,'恢复检查')
  return device
}
// Model a process lost between the domain COMMIT and the final reply.
// Only the disposable project may be stopped for the single-writer handoff.
if(restoreRoot){
  assert.match(original,/^prism-current-qa-[a-f0-9]{32}$/)
  assert.equal(readFileSync('.secrets/model').length,0)
  docker('stop','core')
  const seed=`
    import {database} from './core/database.mjs'
    import {setState} from './bot/work.mjs'
    const db=await database()
    await db.tx(t=>{
      const c=t.put('conversation',{title:'QA'})
      const m=t.put('message',{role:'user',conversationId:c.id,text:'QA' },undefined,{author:'user'})
      const refs=[{id:m.id,v:1}]
      t.put('work',{status:'running',kind:'chat',messageId:m.id,conversationId:c.id,refs,runId:'restore-run'},'restore-work')
      t.put('artifact',{title:'QA',text:'sample',workId:'restore-work',conversationId:c.id,refs},'restore-artifact',
        {operationId:'restore-receipt',workId:'restore-work',runId:'restore-run',author:'bot'})
      setState(t,'run/restore-run',{workId:'restore-work',leaseUntil:new Date(Date.now()+3600000).toISOString(),
        effects:true,receipts:['restore-receipt'],refs})
    })
    await db.close()`
  docker('run','--rm','--no-deps','-T','core','node','--input-type=module','-e',seed)
  docker('up','-d','--no-deps','--wait','--no-build','--pull','never','--wait-timeout','90','core')
}
const a=await client()
const secret='已撤回的样本'+suffix
const attachment='data:text/plain;base64,'+Buffer.from('本地样本'+suffix).toString('base64')
const keep=await a.save('record',{text:'应当恢复'+suffix,files:[{name:'样本.txt',url:attachment}]})
const drop=await a.save('record',{text:secret})
await a.sync()
assert.equal(a.status.pending,0)
const path=node('deploy/backup.mjs','backup').split(/\r?\n/)[0]
let selected=path
assert(!readFileSync(path).includes(secret))
node('deploy/backup.mjs','verify',path,'.secrets/recovery.pem')
await a.purge(drop.id)
await a.sync()
a.stop()
assert(!a.get(drop.id))
console.log('PostgreSQL save, ciphertext verification and deletion passed')
if(restoreRoot){
  const secondary=process.env.PRISM_SECOND_COPY
  assert(secondary)
  selected=resolve(secondary,basename(path))
  assert.deepEqual(readFileSync(path),readFileSync(selected))
  // Refresh both deletion files after erasure but recover the earlier ciphertext.
  node('deploy/backup.mjs','backup')
  process.chdir(restoreRoot)
  node('deploy/init.mjs')
  for(const name of ['deleted.jsonl','deleted.jsonl.head']){
    const dest=join('.local/fences',name)
    copyFileSync(join(secondary,name),dest,constants.COPYFILE_EXCL)
    if(process.getuid?.()===0)chownSync(dest,1000,1000)
  }
  assert(!readFileSync('.secrets/backup.pub').equals(readFileSync(join(dirname(key),'backup.pub'))))
}
process.env.COMPOSE_PROJECT_NAME='prism-recover-qa-'+suffix
process.env.PRISM_PORT=process.env.PRISM_TEST_RECOVERY_PORT||'17742'
process.env.COMPOSE_PROFILES=''
process.env.PRISM_RUNNER_URL=''
try {
  docker('up','-d','--wait','--pull','never','database')
  node('deploy/backup.mjs','restore',selected,key)
  docker('up','-d','--wait','--no-build','--pull','never','--wait-timeout','90','core')
  const b=await client()
  assert.equal(b.get(keep.id).data.files[0].url,attachment)
  assert(!b.get(drop.id))
  assert(!JSON.stringify(b.export()).includes(secret))
  assert.equal((await b.devices()).length,1)
  assert(b.get('policy').data.rules.some(r=>r.recovery&&r.mode==='denied'))
  assert(!b.list('work').some(w=>['running','queued'].includes(w.data.status)))
  if(restoreRoot){
    const w=b.get('restore-work')
    assert.equal(w.data.status,'paused')
    assert.equal(w.data.runId,null)
    assert.deepEqual(w.data.receipts,['restore-receipt'])
    assert.equal(b.get('restore-artifact').v,1)
    assert.equal(b.activities().filter(e=>e.operationId==='restore-receipt').length,1)
    console.log('PASS in-flight work recovered paused, one original artifact and one durable receipt, no old lease')
  }
  if(restoreRoot)console.log('PASS earlier secondary ciphertext restored in independent directory with fresh secrets and latest deletion records')
  console.log('Empty volume restore, retained file, deletion fences, credentials and work reset passed')
  b.stop()
}finally{
  docker('down','--volumes')
}
