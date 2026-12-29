import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtemp,rm} from 'node:fs/promises'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {DatabaseSync} from 'node:sqlite'
import {database} from '../core/database.mjs'
import {openStorage} from '../core/storage.mjs'
import {invoke,visible} from '../core/gateway.mjs'
import {assemble} from '../bot/context.mjs'
import {ref} from '../app/domain.js'
import {start} from '../core/service.mjs'
import {Store} from '../app/store.js'
import {randomUUID} from 'node:crypto'

const photo='data:image/png;base64,'+Buffer.alloc(120000,12).toString('base64')
const url='data:text/plain;base64,'+Buffer.from('手记附件 📝').toString('base64')
const file={name:'test.txt',url}
test('按当前版本同步会跳过旧图，配对后按需取附件，纯文字编辑不覆盖图片或文件，删除和撤销授权立即生效',async t=>{
  const service=await start({sqlite:':memory:',runner:{enabled:false}})
  t.after(()=>service.close())
  const post=(op,body,token='')=>fetch(service.origin+'/api/'+op,{method:'POST',
    headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)})
  const {token,id}=await (await post('pair',await service.invite())).json()
  const sync=async(command,cursor=0)=>await (await post('sync',{cursor,projection:'heads-v1',command},token)).json()
  const get=async v=>post('media',{id:'note',v},token)
  await service.db.tx(x=>{
    for(let v=1;v<=18;v++)x.put('record',{text:'修改 '+v,...media},'note',{author:'user'})
  })
  const first=await sync()
  assert.equal(first.rows.filter(([k])=>k.startsWith('rev/')).length,1)
  const current=first.rows.find(([k])=>k.startsWith('rev/'))[1]
  assert.equal(current.v,18)
  assert.deepEqual(current.deferred,{images:2,files:1})
  assert.ok(!JSON.stringify(first).includes('base64'))
  assert.ok(!JSON.stringify(first).includes('mediaV1'))
  assert.equal((await post('media',{id:'note',v:18})).status,403)
  assert.equal((await get(17)).status,400)
  assert.equal((await (await get(18)).json()).photo,photo)
  const command={id:randomUUID(),changes:[{id:'note',type:'edit_record_text',at:new Date().toISOString(),
    expected:18,operationId:randomUUID(),data:{text:'纯文字编辑',just:true,photo:'ignored'}}]}
  const next=await sync(command,first.cursor)
  assert.equal(next.receipt.status,'committed')
  assert.equal(next.rows.find(([k])=>k==='rev/note/19')[1].data.text,'纯文字编辑')
  const raw=await (await get(19)).json()
  assert.deepEqual(raw,{id:'note',v:19,...media})
  assert.deepEqual((await sync(command,first.cursor)).receipt,next.receipt)
  const stale=await sync({id:randomUUID(),changes:[{...command.changes[0],operationId:randomUUID()}]})
  assert.equal(stale.conflict[0].remote.v,19)
  assert.ok(!JSON.stringify(stale).includes('base64'))
  assert.equal((await get(18)).status,400)
  await service.db.tx(x=>x.cascade('note'))
  assert.equal((await get(19)).status,400)
  await service.db.tx(x=>x.set('device/'+id,{...x.read('device/'+id),revoked:true}))
  assert.equal((await get(19)).status,403)
})
const media={photo,photos:[photo],files:[file]}
test('手机只取当前版、任务回执和最近活动，跳过旧活动仍能续传，桌面历史保持完整',async t=>{
  const service=await start({sqlite:':memory:',runner:{enabled:false}})
  t.after(()=>service.close())
  await service.runtime.stop()
  const post=async (route,body,token='')=>await (await fetch(service.origin+'/api/'+route,{method:'POST',
    headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)})).json()
  const {token}=await post('pair',await service.invite())
  await service.db.tx(x=>{
    x.log({operation:'codex.finish',workId:'old-job',id:'old-job-log',usage:{model:'synthetic'}})
    for(let i=0;i<1250;i++)x.put('record',{text:'条目 '+i},'row'+i)
    for(let i=0;i<250;i++)x.put('record',{text:'更新 '+i},'row'+i)
  })
  let cursor=0
  const records=[],logs=[]
  for(;;){
    const page=await post('sync',{cursor,projection:'heads-v1',activity:'work-recent-v1'},token)
    assert.ok(page.cursor>cursor)
    for(const [key,row] of page.rows)(key.startsWith('rev/')?records:logs).push(row)
    cursor=page.cursor
    if(!page.more)break
  }
  assert.equal(records.length,1250)
  assert.equal(records.filter(o=>o.v===2).length,250)
  assert.equal(logs.length,65)
  assert.equal(logs[0].id,'old-job-log')
  const full=await all(service.db)
  assert.equal(full.filter(([key])=>key.startsWith('rev/')).length,1500)
  assert.ok(full.filter(([key])=>key.startsWith('log/')).length>=1501)
  await service.db.tx(x=>x.put('record',{text:'最后一条'},'last'))
  const page=await post('sync',{cursor,projection:'heads-v1',activity:'work-recent-v1'},token)
  assert.equal(page.rows.length,2)
  assert.equal(page.more,false)
  assert.equal(page.rows[0][1].id,'last')
})
async function fileDb(t){
  const dir=await mkdtemp(join(tmpdir(),'prism-media-'))
  t.after(()=>rm(dir,{recursive:true,force:true}))
  return join(dir,'notes.db')
}
function inspect(path,fn){
  const sql=new DatabaseSync(path)
  try{return fn(sql)}finally{sql.close()}
}
const count=(path,table)=>inspect(path,s=>s.prepare('SELECT count(*) AS n FROM '+table).get().n)
test('恢复前批量移除 1500 个内部执行快照和历史，不同步内部删除凭据',async t=>{
  const sqlite=await fileDb(t)
  let db=await database({sqlite})
  try{
    await db.tx(x=>{
      for(let i=0;i<1500;i++){
        x.put('botstate',{key:'historic/'+i,slot:'old'},'run'+i)
        x.put('botstate',{key:'historic/'+i,slot:'new'},'run'+i)
      }
      x.put('record',{text:'保留这条'},'survive')
    })
    const before=await db.page(0)
    await db.tx(x=>x.purgePrivate())
    await db.close()
    db=await database({sqlite})
    await db.tx(x=>{
      assert.equal(x.list('botstate').length,0)
      assert.equal(x.history('run1200').length,1)
      assert.equal(x.history('run1200')[0].purged,true)
      assert.equal(x.get('survive').data.text,'保留这条')
    })
    assert.deepEqual(await db.page(0),before)
  }finally{await db.close()}
})
async function all(db){
  const rows=[]
  let cursor=0
  for(;;){
    const page=await db.page(cursor)
    rows.push(...page.rows)
    if(!page.more)return rows
    assert.ok(page.cursor>cursor)
    cursor=page.cursor
  }
}
test('冷启动只读当前版本，历史按需读取，共享附件只存一次，最后一个引用删除才清理',async t=>{
  const sqlite=await fileDb(t)
  let db=await database({sqlite})
  try{
  await db.tx(x=>{
    for(let i=1;i<=36;i++)x.put('record',{text:'第'+i+'版',...media},'a',{author:'user'})
    x.put('record',{text:'另一页',photo},'b',{author:'user'})
  })
  assert.equal(count(sqlite,'prism_media'),2)
  assert.equal(count(sqlite,'prism_media_links'),73)
  assert.equal(db.residency().revisions,2)
  assert.equal(db.residency().logs,0)
  assert.equal((await db.page(0)).more,true)
  const before=await all(db)
  assert.equal(before.length,74)
  assert.equal(before.filter(([k,o])=>k.startsWith('rev/')&&o.data.photo===photo).length,37)
  assert.equal(before.find(([k])=>k==='rev/a/15')[1].data.files[0].url,url)
  assert.ok(!JSON.stringify(before).includes('mediaV1'))
  await db.close();db=await database({sqlite})
  assert.equal(db.residency().revisions,2)
  assert.deepEqual(await all(db),before)
  await db.tx(x=>{
    assert.equal(x.history('a').length,36)
    assert.equal(x.original(x.read('rev/a/10')).data.photos[0],photo)
    assert.equal(x.original(x.get('a')).data.files[0].url,url)
    const output=invoke(x,{name:'invoke',args:{id:'prism:read_file',version:1,args:{id:'a'}},
      run:{kind:'chat',policy:1},operationId:'read-file'})
    assert.equal(output.text,'手记附件 📝')
    assert.equal(x.get('a').data.photo.id.length,64)
  })
  await assert.rejects(db.tx(x=>{x.cascade('a');throw Error('rollback')}),/rollback/)
  assert.equal(count(sqlite,'prism_media'),2)
  await db.tx(x=>x.cascade('a'))
  assert.equal(count(sqlite,'prism_media'),1)
  assert.equal(count(sqlite,'prism_media_links'),1)
  assert.equal((await all(db)).filter(([k,o])=>o.id==='a'&&!o.purged).length,0)
  await db.tx(x=>x.cascade('b'))
  assert.equal(count(sqlite,'prism_media'),0)
  assert.equal(count(sqlite,'prism_media_links'),0)
  }finally{await db.close()}
})
test('旧版数据库原地转换和反向转换保留日志、游标和原有 URL，不输出未验证的二进制',async t=>{
  const sqlite=await fileDb(t)
  const doc={id:'legacy',type:'record',author:'user',v:1,data:{text:'旧版',...media}}
  inspect(sqlite,s=>{
    s.exec('CREATE TABLE prism_rows(key TEXT PRIMARY KEY,value TEXT NOT NULL,cursor BIGINT UNIQUE)')
    const put=s.prepare('INSERT INTO prism_rows VALUES (?,?,?)')
    put.run('rev/legacy/1',JSON.stringify(doc),4)
    put.run('log/evt',JSON.stringify({targetId:'legacy',id:'evt'}),5)
    put.run('cursor','5',null)
  })
  let db=await database({sqlite})
  const old=await db.page(0)
  assert.deepEqual(old.rows[0][1],doc)
  assert.equal(old.cursor,5)
  assert.equal(count(sqlite,'prism_media'),2)
  await db.close()
  const legacy=await openStorage({sqlite},true)
  await legacy.close()
  assert.equal(count(sqlite,'prism_media'),0)
  assert.deepEqual(inspect(sqlite,s=>JSON.parse(s.prepare("SELECT value FROM prism_rows WHERE key='rev/legacy/1'").get().value)),doc)
  db=await database({sqlite})
  assert.deepEqual(await db.page(0),old)
  inspect(sqlite,s=>s.exec("UPDATE prism_media SET bytes=x'0001'"))
  await assert.rejects(db.page(0),{code:'storage'})
  await db.close()
})
test('删除联动只沿有证据的版本生效，原话改写后保留，照片仍能进入授权的模型输入',async t=>{
  const db=await database({sqlite:':memory:'})
  t.after(()=>db.close())
  await db.tx(x=>{
    const a=x.put('record',{text:'待移除',photo},'a',{author:'user'})
    const w=x.put('wiki',{text:'引用',refs:[ref(a)]},'w',{author:'bot'})
    x.put('record',{text:'独立内容',refs:[ref(w)],photo},'b',{author:'user'})
    x.put('wiki',{text:'新的独立版本'},'w',{author:'user'})
    x.put('conversation',{title:'QA'},'chat')
    x.put('message',{role:'user',text:'看图',refs:[ref(a)],conversationId:'chat'},'m',{author:'user'})
  })
  await db.tx(x=>{
    const payload=assemble(x,{id:'job',data:{messageId:'m',conversationId:'chat',kind:'chat',refs:[]}},null,{fresh:true,visible,now:Date.now()})
    assert.deepEqual(payload.images,[photo])
    x.cascade('a')
  })
  await db.tx(x=>{
    assert.ok(x.read('rev/w/1').redacted)
    assert.equal(x.get('w').data.text,'新的独立版本')
    assert.equal(x.get('b').data.refs.length,0)
    assert.equal(x.original(x.get('b')).data.photo,photo)
    assert.equal(x.get('m').data.refs.length,0)
  })
  assert.ok(!JSON.stringify(await all(db)).includes('待移除'))
})
test('两台设备同步和冲突都还原完整附件，同一摘要在用户数据里不能冒充附件',async t=>{
  const service=await start({sqlite:':memory:',runner:{enabled:false}})
  t.after(()=>service.close())
  const pair=async()=>{
    const a=await new Store().init({load:()=>({}),write:()=>{}})
    await a.pair(service.origin,(await service.invite()).code,'isolated')
    a.stop()
    return a
  }
  const a=await pair()
  const source=await a.save('record',{text:'原版',...media,just:true})
  await a.sync()
  const b=await pair()
  assert.equal(b.get(source.id).data.photo,photo)
  await b.save('record',{...b.get(source.id).data,text:'改写'},source.id)
  await a.save('record',{...source.data,text:'另一台改动'},source.id)
  await a.sync();await b.sync()
  assert.equal(b.status.conflicts[0].remote.data.files[0].url,url)
  const marker=await service.db.tx(x=>x.get(source.id).data.photo)
  const spoof=await a.save('record',{text:'无照片',photo:JSON.parse(JSON.stringify(marker)),just:true})
  await a.sync()
  assert.notEqual((await all(service.db)).find(([k])=>k==='rev/'+spoof.id+'/1')[1].data.photo,photo)
})

test('超过一千个旧版引用和动态类型可批量核验，禁止把继承的助手原文当作本人依据',async t=>{
  const sqlite=await fileDb(t)
  const n=1080
  let db=await database({sqlite})
  try{
    await db.tx(x=>{
      const ingest=(type,id,v,data,author='user')=>x.ingest({id,v,type,author,data,
        created:'2020-01-01T00:00:00Z',updated:'2020-01-01T00:00:00Z'})
      ingest('record','hidden',1,{text:'不准使用',just:true})
      for(let i=1;i<=n;i++){
        const id='r'+i
        ingest('record',id,1,{text:'旧正文'},i%2===0?'user':'bot')
        ingest('record',id,2,{text:'旧正文'})
        ingest('wiki','w'+i,1,{text:'归纳',refs:[{id,v:2}]},'bot')
        ingest('schema','definition',i,{title:'类型',fields:[{id:'old'+i,label:'旧版关联',type:'ref'}]})
        ingest('entry','e'+i,1,{text:'资料',schemaId:'definition',schemaVersion:i,
          values:{['old'+i]:i%2===0?id:'hidden'}})
      }
      ingest('schema','definition',n+1,{title:'改版',fields:[]})
      ingest('entry','missing',1,{text:'结构缺失',schemaId:'definition',schemaVersion:n+5,values:{}})
    })
    await db.close()
    const embedding={embed:async()=>{throw Error('no inference expected')},paceMs:3600000}
    db=await database({sqlite,embedding})
    assert.equal(db.semantic.status().total,2*n)
    let passes=0
    await db.tx(x=>{
      passes++
      for(const type of ['entry','wiki'])assert.equal(x.list(type).filter(o=>visible(x,o,'chat')).length,n/2)
    })
    assert.equal(passes,1)
    assert.equal(db.residency().revisions,db.residency().heads)
    await db.tx(x=>x.put('record',{text:'禁用',just:true},'r2',{author:'user'}))
    assert.equal(db.semantic.status().total,2*n-3)
    await db.tx(x=>{
      assert.equal(visible(x,x.get('w2'),'chat'),false)
      assert.equal(visible(x,x.get('e2'),'chat'),false)
      assert.equal(visible(x,x.get('missing'),'chat'),false)
    })
  }finally{await db.close()}
})
