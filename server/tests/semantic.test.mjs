import test from 'node:test'
import assert from 'node:assert/strict'
import {setTimeout as wait} from 'node:timers/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {mkdtemp,rm} from 'node:fs/promises'
import {DatabaseSync} from 'node:sqlite'
import {database} from '../core/database.mjs'
import {start} from '../core/service.mjs'
import {invoke,policy} from '../core/gateway.mjs'
import {cosine,quantize,encoded,decoded,pieces,indexPieces,queryText,localEmbedding,model,signature} from '../core/local-embedding.mjs'
import {Store} from '../app/store.js'
import {memoryScope,records} from '../core/visibility.mjs'
import {ranked} from '../bot/recall.mjs'

const axis=n=>quantize(Array.from({length:1024},(_,i)=>i===n?1:0))
const fake=async input=>input.map(x=>axis(x.includes('A')?1:2))
const create=async(t,options={})=>{
  const db=await database({sqlite:':memory:',embedding:{embed:fake,paceMs:1,...options}})
  t.after(()=>db.close())
  return db
}
const row=(t,id,text='A')=>t.put('record',{text},id,{author:'user'})

test('E1 绑定本机，向量校验、序列化、Unicode 分块和部分覆盖',()=>{
  for(const host of ['https://example.invalid','http://127.0.0.1:80@host','http://localhost','http://prism-embedding:8080/other'])
    assert.throws(()=>localEmbedding(host))
  for(const data of [[],Array(1024).fill(0),Array(1024).fill(NaN),Array(1024).fill(1)])assert.throws(()=>quantize(data))
  assert.throws(()=>decoded('AAAA'))
  const a=axis(1),b=axis(2)
  assert.equal(cosine(a,decoded(encoded(a))),1)
  assert.equal(cosine(a,b),0)
  const sample='📚读到这里，还想接着写下去。'.repeat(160)
  const {parts,partial}=pieces(sample)
  assert.equal(partial,false)
  for(const part of parts){
    assert.equal(part.text,Array.from(sample).slice(part.start,part.end).join(''))
    assert.ok(Buffer.byteLength(part.text)<=460)
  }
  assert.equal(pieces(sample.repeat(10)).partial,true)
  assert.ok(Buffer.byteLength(queryText(sample))<=470)
})
test('超长正文分布取样包含开头、正文和结尾，码点定位一致，空白前缀不会吞掉正文',async()=>{
  const source='开篇。'+'🌳周末去江滩散步，看风吹过芦苇。'.repeat(3500)+'最后的决定。'
  const result=await indexPieces(source)
  assert.deepEqual(result,pieces(source))
  const {parts,partial}=result
  assert.equal(partial,true)
  assert.equal(parts.length,32)
  assert.ok(parts[0].text.startsWith('开篇'))
  assert.ok(parts.at(-1).text.endsWith('最后的决定。'))
  const points=Array.from(source)
  assert.ok(Math.abs(parts[16].start/points.length-.5)<.05)
  for(const part of parts){
    assert.equal(part.text,points.slice(part.start,part.end).join(''))
    assert.ok(Buffer.byteLength(part.text)<=460)
  }
  assert.ok(pieces(' '.repeat(35000)+'最后的决定。').parts.at(-1).text.includes('最后的决定'))
})
test('增量向量只索引获准资料，不同步向量，不因建索引产生额外操作，撤权、停用和删除同事务失效',async t=>{
  const sent=[]
  const db=await create(t,{embed:async input=>{sent.push(...input);return fake(input)}})
  await db.tx(x=>{
    row(x,'a')
    row(x,'b','B')
    row(x,'hidden','不应被计算')
    x.put('policy',{rules:[{id:'hidden',mode:'no_analysis'}]},'policy')
    x.put('record',{text:'仅留存',just:true},'just')
    x.put('record',{text:'本机'},'local',{local:true})
    x.put('memory',{title:'记忆',text:'A',refs:[{id:'a',v:1}]},'linked',{author:'bot'})
    x.put('memory',{text:'停用',status:'archived'},'old')
  })
  const at=await db.tx(x=>x.read('cursor'))
  assert.equal((await db.semantic.settle()).ready,3)
  assert.equal(sent.length,3)
  assert.ok(!sent.some(s=>/不应|仅留存|本机|停用/.test(s)))
  assert.equal((await db.page(at)).rows.length,0)
  assert.equal((await db.page(0)).rows.some(([k])=>k.startsWith('vector/')),false)
  const matcher=await db.semantic.query('A',()=>true)
  assert.ok((await db.tx(x=>matcher(x.list('record')))).some(r=>r.obj.id==='a'))
  await db.tx(x=>x.put('policy',{rules:[{id:'a',mode:'denied'},{id:'hidden',mode:'denied'}]},'policy'))
  assert.equal(db.semantic.status().ready,1)
  await db.tx(x=>{
    assert.ok(!x.read('vector/a')&&!x.read('vector/linked'))
    assert.equal(matcher(x.list('record')).length,0)
    const result=invoke(x,{name:'search_memory',args:{type:'record',query:'A'},operationId:'q',
      run:{policy:policy(x),kind:'chat'},semanticMatches:matcher})
    assert.ok(!result.items.some(r=>r.id==='a'))
  })
  await db.tx(x=>x.cascade('b'))
  assert.equal(db.semantic.status().total,0)
  assert.equal(await db.tx(x=>x.read('vector/b')),undefined)
  await db.tx(x=>x.put('policy',{background:false},'policy'))
  assert.equal(db.semantic.status().total,0)
})
test('索引推理不占数据库写队列，推理中改写、删除或撤权，旧嵌入不能发布',async t=>{
  for(const action of ['edit','purge','restrict']){
    const entered=Promise.withResolvers(),again=Promise.withResolvers()
    const db=await create(t,{embed:async input=>{entered.resolve();await again.promise;return fake(input)}})
    await db.tx(x=>row(x,'a'))
    await Promise.race([entered.promise,wait(200).then(()=>{throw Error('not started')})])
    await db.tx(x=>{
      if(action==='edit')row(x,'a','B')
      if(action==='purge')x.cascade('a')
      if(action==='restrict')x.put('policy',{background:false},'policy')
    })
    again.resolve()
    const state=await db.semantic.settle()
    assert.equal(state.ready,action==='edit'?1:0)
    assert.equal(await db.tx(x=>x.read('vector/a')?.v),action==='edit'?2:undefined)
  }
})
test('重启复用当前向量，换格式、坏数据和旧签名重建，未改资料不重算',async()=>{
  const dir=await mkdtemp(join(tmpdir(),'prism-vectors-')),sqlite=join(dir,'v.db')
  let calls=0,db
  const embedding={paceMs:1,embed:async input=>{calls+=input.length;return fake(input)}}
  try{
    db=await database({sqlite,embedding})
    await db.tx(x=>{for(const id of ['a','b','c','d'])row(x,id,id)})
    await db.semantic.settle()
    assert.equal(calls,4)
    await db.close();db=null
    const sql=new DatabaseSync(sqlite)
    sql.exec("UPDATE prism_rows SET value=json_set(value,'$.model','obsolete') WHERE key='vector/a';"+
      "UPDATE prism_rows SET value=json_set(value,'$.sig','wrong') WHERE key='vector/b';"+
      "UPDATE prism_rows SET value=json_set(value,'$.parts[0].bytes','invalid') WHERE key='vector/c'")
    sql.close()
    db=await database({sqlite,embedding})
    assert.equal((await db.semantic.settle()).ready,4)
    assert.equal(calls,7)
    await db.tx(x=>row(x,'c','revision'))
    assert.equal((await db.semantic.settle()).ready,4)
    assert.equal(calls,8)
    await db.close();db=null
    db=await database({sqlite})
    assert.equal(db.semantic.status().state,'disabled')
    assert.equal(await db.tx(x=>[...x.entries('vector/')].length),0)
  }finally{await db?.close();await rm(dir,{recursive:true,force:true})}
})
test('服务失败和超时都保留词法路径，失败后限速重试，查询不可跳过授权',async t=>{
  let fail=true,calls=0
  const db=await create(t,{retryMs:35,queryMs:20,embed:async a=>{
    calls++
    if(fail)throw Error()
    if(a[0]===queryText('查询'))await wait(90)
    return fake(a)
  }})
  await db.tx(x=>row(x,'a','合成资料'))
  assert.equal((await db.semantic.settle()).state,'unavailable')
  assert.equal((await db.tx(x=>invoke(x,{name:'search_memory',args:{query:'合成资料'},run:{kind:'chat',policy:1},operationId:'q'}))).items[0].id,'a')
  fail=false
  for(let i=0;i<100&&db.semantic.status().ready===0;i++)await wait(10)
  assert.equal(db.semantic.status().ready,1)
  const count=calls
  assert.equal(await db.semantic.query('查询',()=>false),undefined)
  assert.equal(calls,count)
  assert.equal(await db.semantic.query('查询',()=>true),undefined)
  assert.equal(calls,count+1)
})
test('真实配对的按意检索只发版本锚点，未授权、停用工具和同步中的本地权限均不送出查询',async t=>{
  const sent=[]
  const s=await start({sqlite:':memory:',runner:{enabled:false},embedding:{paceMs:1,embed:async input=>{
    sent.push(...input)
    return fake(input)
  }}})
  t.after(()=>s.close())
  const disk={}
  const a=await new Store().init({load:()=>({}),write:({put,remove})=>{
    Object.assign(disk,put)
    for(const k of remove)delete disk[k]
  }})
  await a.pair(s.origin,(await s.invite()).code,'isolated')
  a.stop()
  const source=await a.save('record',{text:'A 原件'})
  await a.save('record',{text:'A 仅本机'},undefined,{local:true})
  await a.save('record',{text:'A 不整理',just:true})
  await a.sync()
  await s.db.semantic.settle()
  const response=await a.recall('A 查询')
  assert.equal(response.retrieval,'hybrid')
  assert.deepEqual(response.items.map(r=>r.item.id),[source.id])
  const afterQuery=sent.length
  assert.deepEqual(a.restoreRecall(response.cache),response)
  assert.equal(sent.length,afterQuery)
  assert.ok(!sent.some(s=>s.includes('仅本机')||s.includes('不整理')))
  const post=token=>fetch(s.origin+'/api/recall',{method:'POST',headers:{'Content-Type':'application/json',
    Authorization:'Bearer '+token},body:JSON.stringify({query:'A 查询'})})
  const wire=await (await post(disk.auth.token)).json()
  assert.equal(wire.items.length,1)
  assert.ok(!JSON.stringify(wire).includes('原件'))
  const calls=sent.length
  assert.equal((await post('invalid')).status,403)
  await a.save('policy',{disabledTools:['search_memory']},'policy')
  assert.equal(a.restoreRecall(response.cache),undefined)
  await assert.rejects(a.recall('A'),/先同步/)
  await a.sync()
  assert.equal((await post(disk.auth.token)).status,403)
  const originalFetch=globalThis.fetch
  let transmitted=false
  try{
    globalThis.fetch=async()=>{transmitted=true;throw Error('不应发送')}
    await assert.rejects(a.recall('A'),/已关闭助手检索/)
    assert.equal(transmitted,false)
  }finally{globalThis.fetch=originalFetch}
  assert.equal(sent.length,calls)
  assert.deepEqual(s.db.semantic.status(),{state:'disabled',ready:0,total:0,partial:0})
  await a.save('policy',{disabledTools:[]},'policy')
  await a.sync()
  assert.equal((await s.db.semantic.settle()).ready,1)
})
test('未固定版本的来源从禁止到允许，原先被排除的引用资料也必须重新检查',async t=>{
  const db=await create(t)
  await db.tx(x=>{
    x.put('record',{text:'A',just:true},'source',{author:'user'})
    x.put('question',{text:'B',sourceId:'source'},'linked',{author:'user'})
  })
  assert.equal((await db.semantic.settle()).ready,0)
  for(let i=0;i<2;i++){
    await db.tx(x=>row(x,'source'))
    assert.equal((await db.semantic.settle()).ready,2)
    await db.tx(x=>x.put('record',{text:'A',just:true},'source',{author:'user'}))
    assert.equal(db.semantic.status().total,0)
    assert.equal(await db.tx(x=>x.read('vector/linked')),undefined)
  }
})
test('大库回填时新手记优先，关闭会等在途片段完成，不打断本地模型',async t=>{
  const started=Promise.withResolvers(),resume=Promise.withResolvers()
  const inputs=[]
  let interrupted=false
  const db=await database({sqlite:':memory:',embedding:{paceMs:1,embed:async (values,signal)=>{
    signal.addEventListener('abort',()=>{interrupted=true},{once:true})
    inputs.push(values[0])
    if(inputs.length===1){started.resolve();await resume.promise}
    await wait(3)
    return fake(values)
  }}})
  try{
    await db.tx(x=>{for(let i=0;i<60;i++)row(x,'old'+i,'backfill '+i)})
    await Promise.race([started.promise,wait(500).then(()=>{throw Error('not started')})])
    await db.tx(x=>row(x,'new','priority'))
    resume.resolve()
    for(let i=0;i<50&&inputs.length<2;i++)await wait(2)
    assert.equal(inputs[1],'priority')
  }finally{resume.resolve();await db.close()}
  assert.equal(interrupted,false)
})

test('索引传播穿过未索引的消息、动态引用和循环，撤销修改不动依赖，拒绝关联同时清除派生知识',async t=>{
  const db=await create(t)
  await db.tx(x=>{
    row(x,'a');row(x,'b')
    x.put('conversation',{title:'主线'},'chat')
    x.put('message',{conversationId:'chat',role:'user',text:'间接内容',refs:[{id:'a'}]},'link',{author:'user'})
    x.put('question',{text:'旧问题',refs:[{id:'link'}]},'question',{author:'user'})
    x.put('schema',{title:'资料',fields:[{id:'field',label:'链接',type:'ref'}]},'schema')
    x.put('entry',{text:'一段文字',schemaId:'schema',schemaVersion:1,values:{field:'question'}},'entry')
    x.put('topic',{title:'主题',members:['entry','cycle']},'topic')
    x.put('topic',{title:'返回',members:['topic']},'cycle')
    x.put('wiki',{text:'归纳',refs:[{id:'a',v:1},{id:'b',v:1}]},'wiki',{author:'bot'})
  })
  assert.equal((await db.semantic.settle()).ready,7)
  await db.tx(x=>x.put('relation',{kind:'related_to',from:'a',to:'b',status:'rejected'},'pair',{author:'user'}))
  assert.equal(db.semantic.status().ready,6)
  assert.equal(await db.tx(x=>x.read('vector/wiki')),undefined)
  await assert.rejects(db.tx(x=>{
    x.put('topic',{title:'分离'},'topic')
    x.beforeCommit(()=>{throw Error('abort')})
  }),/abort/)
  await db.tx(x=>x.put('record',{text:'撤权',just:true},'a',{author:'user'}))
  assert.equal(db.semantic.status().ready,1)
  await db.tx(x=>row(x,'a'))
  assert.equal((await db.semantic.settle()).ready,6)
  await db.tx(x=>x.put('schema',{title:'新定义',fields:[]},'schema',{author:'user',migration:true}))
  assert.equal((await db.semantic.settle()).ready,6)
  await db.tx(x=>{
    const old=x.read('rev/schema/1')
    x.ingest({...old,redacted:true,deleted:true,data:{}})
  })
  assert.equal(db.semantic.status().ready,3)
  assert.equal(await db.tx(x=>records(x).length),2)
  assert.equal(await db.tx(x=>memoryScope(x,{kind:'chat'},'entry').length),0)
})

test('大库分批打分与同步查找一致，反向向量可跳过。改权、回滚及同版脱敏都不能复用旧候选',async t=>{
  const dir=await mkdtemp(join(tmpdir(),'prism-bulk-auth-')),sqlite=join(dir,'isolated.db')
  t.after(()=>rm(dir,{recursive:true,force:true}))
  let db=await database({sqlite})
  try{
    const yes=encoded(axis(1)),no=encoded(axis(2))
    const opposite=encoded(quantize(Array.from({length:1024},(_,i)=>i===1?-1:0)))
    await db.tx(x=>{
      for(let i=0;i<640;i++){
        const id='n'+String(i).padStart(3,'0'),text=i===0?'A 原始资料':i===1?'A 另一个资料':'参考 '+i
        row(x,id,text)
        x.set('vector/'+id,{model,v:1,sig:signature(text),partial:false,
          parts:[{start:0,end:text.length,bytes:i<40?yes:i===40?opposite:no}]})
      }
    })
    await db.close()
    db=await database({sqlite,embedding:{embed:fake,paceMs:300000}})
    const select=x=>memoryScope(x,{kind:'chat'},'record')
    const asyncFind=await db.semantic.query('A 原始资料',()=>true,undefined,select)
    const legacyFind=await db.semantic.query('A 原始资料',()=>true)
    await db.tx(x=>{
      const all=select(x)
      assert.equal(asyncFind(all).length,32)
      assert.ok(!asyncFind(all).some(v=>v.obj.id==='n040'))
      assert.deepEqual(asyncFind(all),legacyFind(all))
      assert.deepEqual(ranked(all,'A 原始资料',[],asyncFind),ranked(all,'A 原始资料',[],legacyFind))
      assert.deepEqual(ranked(all,'另一个',[],asyncFind),ranked(all,'另一个',[],legacyFind))
      all.length=0
      assert.equal(select(x).length,640)
    })
    await assert.rejects(db.tx(x=>{
      x.put('policy',{rules:[{id:'n000',mode:'denied'}]},'policy')
      assert.equal(records(x).length,639)
      throw Error('rollback')
    }),/rollback/)
    assert.equal((await db.tx(select)).length,640)
    await db.tx(x=>x.put('policy',{rules:[{id:'n000',mode:'denied'}]},'policy'))
    await db.tx(x=>{
      const all=select(x)
      assert.equal(all.length,639)
      assert.equal(asyncFind(all)[0].obj.id,'n001')
      assert.ok(!ranked(all,'A 原始资料',[],asyncFind).some(r=>r.obj.id==='n000'))
      x.ingest({...x.get('n001'),data:{text:'已脱敏'}})
    })
    await db.tx(x=>{
      const rows=ranked(select(x),'A 原始资料',[],asyncFind)
      assert.ok(!rows.some(r=>r.obj.id==='n001'||r.obj.id==='n000'))
      assert.equal(select(x).find(o=>o.id==='n001').data.text,'已脱敏')
    })
  }finally{await db.close()}
})
