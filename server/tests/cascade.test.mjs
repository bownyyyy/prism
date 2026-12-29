import {test} from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,rmSync,readFileSync,writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {Workspace,canUndo} from '../app/workspace.js'
import {uuid,ref} from '../app/domain.js'
import {Store} from '../app/store.js'
import {start} from '../core/service.mjs'
import {connectFences,writeFence,readJournal,inspectJournal,checkpointAt,restoreLock} from '../core/fences.mjs'
test('Empty, truncated, foreign, stale and partial restore journals fail closed',ctx=>{
  const dir=mkdtempSync(join(tmpdir(),'prism-fences-'))
  ctx.after(()=>rmSync(dir,{recursive:true,force:true}))
  const file=join(dir,'journal')
  const t=new Workspace().begin()
  t.set('vault',uuid());connectFences(t,file)
  const base=readJournal(file)
  writeFence(t,'record-1',file)
  const latest=readJournal(file)
  assert.throws(()=>inspectJournal('',base.head))
  assert.throws(()=>inspectJournal(base.lines,latest.head))
  assert.throws(()=>inspectJournal(latest.lines.replace('record-1','record-2'),latest.head))
  assert.throws(()=>checkpointAt(base,latest.head))
  assert.throws(()=>checkpointAt(latest,{...base.head,vault:uuid()}))
  writeFileSync(restoreLock(file),'blocked')
  assert.throws(()=>connectFences(t,file))
})
test('Source erasure redacts old generated fields and keeps independently revised words and unrelated sessions',()=>{
  const t=new Workspace().begin()
  const input=t.put('record',{text:'sensitive'})
  const wiki=t.put('wiki',{title:'old',text:'old paragraph',exception:'old material',refs:[ref(input)]},undefined,{author:'bot'})
  const next=t.put('wiki',{...wiki.data,text:'hand-written replacement'},wiki.id,{author:'user'})
  const state=t.put('botstate',{key:'thread/other',refs:[]})
  t.cascade(input.id)
  assert.equal(t.get(wiki.id).data.text,next.data.text)
  assert(t.history(wiki.id).find(x=>x.v===1).redacted)
  assert(!JSON.stringify([...t.entries('')]).includes('old material'))
  assert(t.get(state.id))
  assert(![...t.entries('log/')].some(([,a])=>canUndo(a,t.get)))
})
test('Erasing a conversation erases its private attachments but not separately saved originals',()=>{
  const t=new Workspace().begin()
  const thread=t.put('conversation',{title:'sample'},undefined,{author:'user'})
  const attachment=t.put('attachment',{title:'picture'},undefined,{author:'user'})
  const message=t.put('message',{conversationId:thread.id,role:'user',text:'words',refs:[ref(attachment)]},undefined,{author:'user'})
  const copy=t.put('record',{text:'separate',just:true},undefined,{author:'user'})
  t.cascade(thread.id)
  assert(!t.get(message.id)&&!t.get(attachment.id))
  assert(t.get(copy.id))
})
test('An offline independent revision survives erasure and syncs, without its withdrawn citation',async ctx=>{
  const server=await start({sqlite:':memory:'})
  const disk=()=>({load:()=>({}),write:()=>{}})
  const a=await new Store().init(disk()),b=await new Store().init(disk())
  ctx.after(async()=>{a.stop();b.stop();await server.close()})
  const src=await a.save('record',{text:'withdrawn words'})
  const mine=await a.save('understanding',{text:'my own',refs:[ref(src)]})
  await a.purge(src.id)
  await a.pair(server.origin,(await server.invite()).code,'1');a.stop()
  await b.pair(server.origin,(await server.invite()).code,'2');b.stop()
  assert.equal(b.get(mine.id).data.text,'my own')
  assert.deepEqual(b.get(mine.id).data.refs,[])
  assert(!b.get(src.id))
})
