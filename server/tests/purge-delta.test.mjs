import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtemp,rm} from 'node:fs/promises'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {start} from '../core/service.mjs'
import {database} from '../core/database.mjs'
import {Store} from '../app/store.js'
import {ref} from '../app/domain.js'
import {seedMarkers} from './purge-data.mjs'

async function server(t){
  const service=await start({sqlite:':memory:',runner:{enabled:false}})
  t.after(()=>service.close())
  await service.runtime.stop()
  return service
}
function disk(){
  const saved=new Map()
  return {saved,load:()=>new Map(saved),write({put,remove}){
    for(const key of remove)saved.delete(key)
    for(const [key,v] of Object.entries(put))saved.set(key,v)
  }}
}
test('分批删除先于资料，跨进程断点继续，损坏或外库进度重发，旧端仍收全部',async t=>{
  const dir=await mkdtemp(join(tmpdir(),'prism-purge-'))
  const sqlite=join(dir,'qa.db')
  let db=await database({sqlite})
  t.after(async()=>{await db.close();await rm(dir,{recursive:true,force:true})})
  const read=after=>db.page(0,null,true,true,after)
  await db.tx(x=>{
    x.put('record',{text:'still here'},'keep')
    seedMarkers(x,1050)
    x.put('botstate',{key:'internal'},'secret')
    x.purge('secret')
  })
  const legacy=await db.page(0)
  assert.equal(legacy.purges.length,1050)
  assert.ok(!('purgeAfter' in legacy))
  const first=await read('')
  assert.equal(first.purges.length,512)
  assert.deepEqual([first.cursor,first.more,first.morePurges,first.rows.length],[0,true,true,0])
  assert.deepEqual(await read(''),first)
  assert.deepEqual(await read(first.purgeAfter+'wrong'),first)
  await db.close()
  db=await database({sqlite})
  const second=await read(first.purgeAfter)
  assert.equal(second.purges.length,512)
  assert.equal(second.rows.length,0)
  await assert.rejects(db.tx(x=>{x.cascade('keep');throw Error('rollback')}),/rollback/)
  const last=await read(second.purgeAfter)
  assert.equal(last.morePurges,false)
  assert.equal(last.purges.length,26)
  assert.equal(new Set([...first.purges,...second.purges,...last.purges].map(o=>o.id)).size,1050)
  assert.ok(last.rows.some(([,o])=>o.id==='keep'&&!o.deleted))
  assert.equal((await read(last.purgeAfter)).purges.length,0)
  await db.tx(x=>x.cascade('keep'))
  const late=await read(last.purgeAfter)
  assert.deepEqual(late.purges.map(o=>o.id),['keep'])
  await db.close()
  db=await database({sqlite})
  assert.deepEqual((await read(late.purgeAfter)).purges,[])
  const other=await database({sqlite:':memory:'})
  try{
    await other.tx(x=>seedMarkers(x,1050))
    const foreign=await other.page(0,null,false,false,first.purgeAfter)
    assert.deepEqual(foreign.purges,first.purges)
    assert.notEqual(foreign.purgeAfter,first.purgeAfter)
  }finally{await other.close()}
})
test('断线与磁盘写失败只确认已持久化的删除，设备重开先补掉余下批次再收正文',async t=>{
  const s=await server(t)
  await s.db.tx(x=>{x.put('record',{text:'能看到'},'survivor');seedMarkers(x,1100)})
  const pages=[],get=s.db.page
  s.db.page=async(...args)=>{
    const page=await get(...args)
    pages.push({sent:args[4],got:page.purgeAfter,count:page.purges.length,rows:page.rows.length})
    return page
  }
  const store=disk()
  let saves=0
  const app=await new Store().init({load:store.load,write:delta=>{
    if(delta.put.purgeAfter&&++saves===2)throw Error('disk full')
    store.write(delta)
  }})
  try{await assert.rejects(app.pair(s.origin,(await s.invite()).code,'A'),/disk full/)}finally{app.stop()}
  assert.equal(store.saved.get('purgeAfter'),pages[0].got)
  assert.equal(store.saved.get('cursor'),0)
  assert.equal([...store.saved.keys()].filter(k=>k.startsWith('purge/')).length,512)
  assert.equal(app.get('survivor'),undefined)
  const other=await new Store().init(store)
  other.stop()
  await other.sync()
  assert.equal(pages[1].sent,pages[2].sent)
  assert.deepEqual(pages.slice(0,4).map(p=>p.count),[512,512,512,76])
  assert.equal([...store.saved.keys()].filter(k=>k.startsWith('purge/')).length,1100)
  assert.equal(other.get('survivor').data.text,'能看到')
  await other.sync()
  assert.deepEqual([pages.at(-1).rows,pages.at(-1).count],[0,0])
  await s.db.tx(x=>x.cascade('survivor'))
  await other.sync()
  assert.equal(other.get('survivor'),undefined)
  assert.equal(pages.at(-1).count,1)
  assert.ok(store.saved.get('purge/survivor').purged)
  await other.sync()
  assert.equal(pages.at(-1).count,0)
})
test('合并清理不得保留旧修订、依赖、冲突或离线待发，短编号不会清除无关草稿',async t=>{
  const s=await server(t)
  await s.db.tx(x=>{
    const a=x.put('record',{text:'带有依赖'},'a',{author:'user'})
    const refs=[ref(a)]
    x.put('wiki',{text:'由来源生成',refs},'w',{author:'bot'})
    x.put('record',{text:'我的独立内容',refs},'keep',{author:'user'})
    x.put('record',{text:'独立删除'},'b',{author:'user'})
    x.put('record',{text:'旧文字'},'b',{author:'user'})
    x.log({id:'old-read',operation:'read',refs:[{id:'b',v:1}]})
  })
  const store=disk(),app=await new Store().init(store)
  await app.pair(s.origin,(await s.invite()).code,'A')
  app.stop()
  await app.save('record',{text:'未提交草稿',just:true},'b')
  await app.setDraft('native:home',{text:'暂存',source:{id:'b',v:1}})
  await app.setDraft('display',{theme:'dark'})
  await app.setDraft('record:a',{text:'随来源删除'})
  await app.setDraft('record:ab',{text:'留下'})
  await app.setDraft('chat:prism:main',{text:'输入',replyTo:'a',file:{ref:{id:'b'}}})
  await s.db.tx(x=>{x.cascade('a');x.cascade('b');x.cascade('main')})
  await app.sync()
  assert.equal(app.get('a'),undefined)
  assert.equal(app.get('b'),undefined)
  assert.equal(app.status.pending,0)
  assert.equal(app.get('w'),undefined)
  assert.equal(app.history('w')[0].redacted,true)
  assert.equal(app.get('keep').data.text,'我的独立内容')
  assert.deepEqual(app.get('keep').data.refs,[])
  assert.deepEqual(app.draft('native:home'),{text:'暂存'})
  assert.deepEqual(app.draft('display'),{theme:'dark'})
  assert.deepEqual(app.draft('chat:prism:main'),{text:'输入'})
  assert.equal(app.draft('record:a'),undefined)
  assert.equal(app.draft('record:ab').text,'留下')
  assert.deepEqual(app.history('b'),[])
  const stored=[...store.saved].filter(([key])=>key.startsWith('rev/b/'))
  assert.equal(stored.length,1)
  assert.ok(stored[0][1].purged)
  assert.equal(store.saved.get('log/old-read'),undefined)
  assert.doesNotMatch(JSON.stringify([...store.saved.values()]),/未提交草稿|独立删除|旧文字|由来源生成|带有依赖/)
})
test('切换旧服务和重新配对时只重放标记，内部工作不会出现在删除页',async t=>{
  const s=await server(t)
  await s.db.tx(x=>{seedMarkers(x,4);x.put('botstate',{key:'private'},'private')})
  const store=disk(),app=await new Store().init(store)
  const sent=[],read=s.db.page
  let legacy=false
  s.db.page=async(...args)=>{
    sent.push(args[4])
    if(legacy)args[4]=undefined
    return read(...args)
  }
  await app.pair(s.origin,(await s.invite()).code,'A')
  app.stop()
  const first=store.saved.get('purgeAfter')
  assert.ok(first)
  legacy=true
  await s.db.tx(x=>{x.purge('private');seedMarkers(x,1,4)})
  await app.sync()
  assert.ok(!store.saved.has('purgeAfter'))
  assert.ok(!store.saved.has('purge/private'))
  legacy=false
  await app.sync()
  assert.equal(sent.at(-1),'')
  assert.notEqual(store.saved.get('purgeAfter'),first)
  assert.equal([...store.saved.keys()].filter(k=>k.startsWith('purge/')).length,5)
  await app.pair(s.origin,(await s.invite()).code,'B')
  app.stop()
  assert.equal(sent.at(-1),'')
  assert.equal([...store.saved.keys()].filter(k=>k.startsWith('purge/')).length,5)
})
