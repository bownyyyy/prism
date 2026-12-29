// Child process for runtime-restart.test.mjs. Exit without calling stop or close.
import assert from 'node:assert/strict'
import {join,dirname,basename,resolve} from 'node:path'
import {tmpdir} from 'node:os'
import {database} from '../core/database.mjs'
import {invoke,visible,policy} from '../core/gateway.mjs'
import {createRuntime} from '../bot/runtime.mjs'
import {MAIN_CHAT} from '../app/workspace.js'
import {draft,ask} from '../bot-tests/fixture.mjs'

const [dir,phase]=process.argv.slice(2)
assert.equal(dirname(resolve(dir)),resolve(tmpdir()))
assert.match(basename(dir),/^prism-run-crash-[a-z0-9]+$/i)
assert.ok(['committed','waiting','computing'].includes(phase))
const db=await database({sqlite:join(dir,'db.sqlite')})
const runner={enabled:true,turn:async input=>{
  if(phase==='committed'){
    assert.equal((await draft(input)).status,'committed')
    assert.equal((await draft(input)).duplicate,true)
  }else if(phase==='waiting'){
    assert.equal((await ask(input,'request_wait',{question:'请核对星期几'})).accepted,true)
  }
  process.exit(42)
}}
const rt=createRuntime({tx:db.tx,invoke,visible,policy,runner,clock:()=>Date.parse('2026-12-27T08:00Z')})
await db.tx(t=>{
  t.ingest({id:MAIN_CHAT,type:'conversation',data:{title:'QA'},v:1,author:'system',created:'2026-12-27',updated:'2026-12-27'})
  rt.accept(t,t.put('message',{role:'user',conversationId:MAIN_CHAT,text:phase==='committed'?'请提交一份文档并回复':'请核对内容'},
    'message',{author:'user'}))
})
await rt.tick()
await rt.idle()
throw Error('Crash point was not reached')
