import test from 'node:test'
import assert from 'node:assert/strict'
import {database} from '../core/database.mjs'
import {calculations} from '../core/calculations.mjs'
import {invoke,verifyCode} from '../core/gateway.mjs'
import {fixture,ask} from '../bot-tests/fixture.mjs'

async function setup(t){
  const db=await database({sqlite:':memory:'})
  const worker=calculations(db.tx)
  t.after(async()=>{await worker.close();await db.close()})
  return {tx:db.tx,run:worker.transaction}
}
test('隔离计算没有占用写入队列，权限在计算期间收回则不交付结果',async t=>{
  const {tx,run}=await setup(t)
  const tool=await tx(x=>x.put('tool',{title:'验证',code:'x=>x+1',sample:0},undefined,{author:'user'}))
  const entered=Promise.withResolvers()
  const operation=run(x=>{
    entered.resolve()
    return invoke(x,{name:'invoke',args:{id:tool.id,version:tool.v,args:2},run:{kind:'chat',policy:1},operationId:'calc'})
  })
  await entered.promise
  await tx(x=>x.put('policy',{rules:[{id:tool.id,mode:'denied'}]},'policy'))
  await assert.rejects(operation,{code:'denied'})
  await tx(x=>assert.equal(x.get(tool.id).v,1))
})
test('多次样例校验只提交一个事务，发生冲突时早先写入也回滚',async t=>{
  const {run,tx}=await setup(t)
  const publish=(id,code,sample,expectedResult,x)=>{
    const o=x.put('plugin',{title:id,code,sample,expectedResult},id,{author:'user',expected:0})
    verifyCode(o,x.compute)
  }
  await run(x=>{
    publish('one','n=>n*2',1,2,x)
    publish('two','n=>n*3',2,6,x)
  })
  await tx(x=>{
    assert.equal(x.list('plugin').length,2)
    assert.equal(Array.from(x.entries('log/')).length,2)
  })
  const entered=Promise.withResolvers()
  const changing=run(x=>{
    x.put('record',{text:'不得半提交'},'half')
    entered.resolve()
    publish('three','n=>n*4',3,12,x)
  })
  await entered.promise
  await tx(x=>x.put('plugin',{title:'另一个版本',code:'x=>0',sample:0},'three'))
  await assert.rejects(changing,{code:'conflict'})
  await tx(x=>assert.equal(x.get('half'),undefined))
})
test('长计算期间仍能提交另一笔写入，失败后工作线程能继续服务',async t=>{
  const {run,tx}=await setup(t)
  await run(x=>x.compute({code:'x=>x'},1))
  const order=[]
  const entered=Promise.withResolvers()
  const task=run(x=>{
    entered.resolve()
    return x.compute({code:'x=>{while(true){}}'},1)
  }).catch(e=>{order.push(e.code)})
  await entered.promise
  await new Promise(resolve=>setTimeout(resolve,20))
  await tx(x=>x.put('record',{text:'另一笔写入'}))
  order.push('written')
  await task
  assert.deepEqual(order,['written','extension'])
  assert.deepEqual(await run(x=>x.compute({code:'x=>[x,typeof fetch,typeof process,typeof require]'},7)),[7,'undefined','undefined','undefined'])
})
test('异常版本隔离有独立回执，不能用隔离操作冒充交付',async t=>{
  let response
  const h=await fixture(t,async input=>{
    response=await ask(input,'invoke',{id:'broken',version:1,args:{}})
    return {text:'NO_REPLY'}
  })
  await h.put('tool',{title:'计算',code:'x=>x.value.n',sample:{value:{n:0}}},'broken','bot')
  const w=await h.send('请生成一个文档')
  await h.run()
  const work=await h.get(w.id)
  assert.ok(response.quarantine)
  assert.equal((await h.get('broken')).data.status,'quarantined')
  assert.equal(work.data.status,'paused')
  assert.deepEqual(work.data.receipts,[response.operationId])
})
