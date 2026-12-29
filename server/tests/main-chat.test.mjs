import test from 'node:test'
import assert from 'node:assert/strict'
import {start} from '../core/service.mjs'
import {Store} from '../app/store.js'
import {MAIN_CHAT, MAIN_CHAT_TITLE} from '../app/workspace.js'
import {uuid} from '../app/domain.js'

function disk(){
  const rows={}
  return {rows,load:()=>structuredClone(rows),write:({put,remove})=>{
    Object.assign(rows,structuredClone(put))
    for(const key of remove)delete rows[key]
  }}
}
const say=(s,text)=>s.save('message',{conversationId:MAIN_CHAT,role:'user',text})

test('主对话：两台设备离线首次发言后同时配对，只有一条主线，原话题和三个草稿互不覆盖',async t=>{
  const server=await start({sqlite:':memory:',runner:{enabled:false}})
  const diskA=disk(),diskB=disk()
  const a=await new Store().init(diskA),b=await new Store().init(diskB)
  t.after(async()=>{a.stop();b.stop();await server.close()})
  const old=await a.save('conversation',{title:'原有项目'})
  await a.save('message',{conversationId:old.id,role:'user',text:'独立内容'})
  await a.setDraft('chat:'+old.id,{text:'旧话题的草稿'})
  await a.setDraft('chat:new',{text:'未开启的话题'})
  await a.setDraft('chat:'+MAIN_CHAT,{text:'主对话的草稿'})
  await Promise.all([say(a,'电脑先写'),say(b,'手机先写')])
  assert.equal(b.status.pending,1)
  const tokens=await Promise.all([server.invite(),server.invite()])
  await Promise.all([a.pair(server.origin,tokens[0].code,'电脑'),b.pair(server.origin,tokens[1].code,'手机')])
  a.stop();b.stop()
  await Promise.all([a.sync(),b.sync()])
  const resumed=await new Store().init(diskA)
  resumed.stop()
  for(const s of [a,b,resumed]){
    assert.equal(s.status.pending,0)
    assert.deepEqual(s.status.conflicts,[])
    assert.equal(s.history(MAIN_CHAT).length,1)
    assert.equal(s.list('conversation').length,2)
    assert.equal(s.get(MAIN_CHAT).data.title,MAIN_CHAT_TITLE)
    assert.equal(s.get(old.id).data.title,'原有项目')
    assert.deepEqual(s.list('message').filter(x=>x.data.conversationId===MAIN_CHAT).map(x=>x.data.text).sort(),['电脑先写','手机先写'].sort())
    assert.deepEqual(s.list('work').filter(x=>x.data.conversationId===MAIN_CHAT).map(x=>x.data.sequence).sort(),[1,2])
    assert.deepEqual(s.get(MAIN_CHAT),a.get(MAIN_CHAT))
  }
  assert.equal(resumed.draft('chat:new').text,'未开启的话题')
  assert.equal(resumed.draft('chat:'+old.id).text,'旧话题的草稿')
  assert.equal(resumed.draft('chat:'+MAIN_CHAT).text,'主对话的草稿')
  assert.equal(b.draft('chat:'+MAIN_CHAT),undefined)
  await a.purge(old.id)
  await a.sync();await b.sync()
  assert.equal(b.list('message').length,2)
  assert.equal(b.list('conversation').length,1)
})

test('主对话：不能通过其他资料、撤销、回收站或配对端清除主入口，仍可删除单条消息',async t=>{
  const server=await start({sqlite:':memory:',runner:{enabled:false}})
  const storage=disk(),s=await new Store().init(storage)
  t.after(async()=>{s.stop();await server.close()})
  await assert.rejects(s.save('record',{text:'占用编号'},MAIN_CHAT),{code:'denied'})
  await s.pair(server.origin,(await server.invite()).code,'隔离验证')
  s.stop()
  async function attempt(command){
    const res=await fetch(server.origin+'/api/sync',{method:'POST',body:JSON.stringify({command:{id:uuid(),...command},cursor:0}),
      headers:{'Content-Type':'application/json',Authorization:'Bearer '+storage.rows.auth.token}})
    assert.equal((await res.json()).reason,'主对话始终保留')
  }
  await attempt({purge:MAIN_CHAT})
  const image=await s.save('attachment',{title:'仅供本条消息引用'})
  const shared=await s.save('attachment',{title:'独立保留的附件'})
  await s.save('record',{text:'独立手记',refs:[{id:shared.id,v:1}]})
  const first=await s.save('message',{conversationId:MAIN_CHAT,role:'user',text:'先在这里说一句',refs:[{id:image.id,v:1},{id:shared.id,v:1}]})
  await s.sync()
  await assert.rejects(s.remove(MAIN_CHAT),{code:'denied'})
  await assert.rejects(s.purge(MAIN_CHAT),{code:'denied'})
  await assert.rejects(s.save('conversation',{title:'改名'},MAIN_CHAT),{code:'denied'})
  assert(!s.activities().some(x=>x.targetId===MAIN_CHAT&&x.undoable))
  await attempt({purge:MAIN_CHAT})
  await s.purge(first.id)
  await s.sync()
  assert.equal(s.list('message').length,0)
  assert.equal(s.get(image.id),undefined)
  assert.equal(s.get(shared.id).data.title,'独立保留的附件')
  assert.equal(s.get(MAIN_CHAT).data.title,MAIN_CHAT_TITLE)
  await say(s,'换个想法。')
  await s.sync()
  assert.equal(s.list('message').length,1)
  assert.deepEqual(s.status.conflicts,[])
})
