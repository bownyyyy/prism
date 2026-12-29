// Explicit isolated audit. No real library, personal network, or remote LLM.
// In the core container pass --internal. On the test machine pass E1's mapped
// loopback port. Never pass the address of a third-party embedding provider.
import assert from 'node:assert/strict'
import {mkdtemp,rm} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {database} from '../core/database.mjs'
import {localEmbedding,model} from '../core/local-embedding.mjs'
import {invoke,visible,policy} from '../core/gateway.mjs'
import {assemble} from '../bot/context.mjs'
import {createRuntime} from '../bot/runtime.mjs'
const port=process.argv[2]
assert.ok(port==='--internal'||/^\d{2,5}$/.test(port??''),'Supply the explicitly started local test sidecar')
const real=localEmbedding(port==='--internal'?undefined:'http://127.0.0.1:'+port)
let embedded=0
const embedding={paceMs:0,queryMs:15000,embed:async(input,signal)=>{
  embedded+=input.length
  return real(input,signal)
}}
const cases=[
  ['access','坐轮椅如何到楼上','拐角有直达电梯，旁边是无障碍坡道。'],
  ['sleep','怎样避免夜间失眠','午后改喝温水，戒掉咖啡因就能一觉到天亮。'],
  ['pet','给小狗看病去哪里','上回带金毛去过河西那家宠物医院，兽医很耐心。'],
  ['water','给盆栽补水','出差前在阳台给花装好自动滴灌。'],
  ['rain','暴雨出门怎样不淋湿','背包底层常备一把折叠伞，还有防水鞋套。'],
  ['bike','单车轮胎漏气如何处理','上次骑行路上扎了钉子，补胎工具和打气筒都放在鞍座下。'],
  ['language','怎么练习口语','每周三跟交换生用英语轮流讲故事，纠正发音。'],
  ['cold','低温天气怎么保暖','羽绒服和羊毛围巾收在衣柜最上面。'],
  ['travel','去境外旅游要带哪些证件','出国前把护照和签证放在随身行李内袋。'],
  ['noise','我想安静地看书','图书馆顶层的自习室隔音很好。'],
  ['power','手机快没电怎么办','背包侧袋里装着移动电源和一根充电线。'],
  ['english','I forgot where I parked my car','停车位在地下二层，靠东侧出口。']
]
const subjects=['月底租金','周末电影','会计凭证','食谱分量','美术馆画展','地铁线路','水果价格','项目汇报','足球比赛','网络账单','早餐菜单','报刊订阅','婚礼请柬','洗衣标签','节日贺卡','烤箱温度','数据报表','亲子活动','装修报价','外卖订单','二手相机','围棋棋谱','中秋礼盒','数字钟表']
const actions=['需要下周再核对。','的费用已经结清。','改成四月再讨论。','发给同事确认完毕。']
const dir=await mkdtemp(join(tmpdir(),'prism-e1-audit-'))
const sqlite=join(dir,'isolated.sqlite')
let db,rt
const elapsed=start=>Math.round(performance.now()-start)
const start=performance.now()
const search=(query,matches)=>db.tx(t=>invoke(t,{name:'search_memory',args:{query,type:'record'},
  run:{kind:'chat',policy:policy(t),id:'synthetic'},operationId:crypto.randomUUID(),semanticMatches:matches}))
const look=(t,id,use)=>{
  const w={id:'w',data:{kind:'look',sourceId:id,refs:[{id,v:1}]}}
  if(!use)t.similar=undefined
  return JSON.parse(assemble(t,w,null,{visible,now:Date.now(),fresh:true}).text).candidates.map(x=>x.id)
}
const rank=(hits,id)=>hits.indexOf(id)+1
const report={model,synthetic:true,clues:0,sharedAdjacentPairs:0,queries:[]}
try{
  db=await database({sqlite,embedding})
  const write=(t,id,text,at='2021-01-01T00:00:00Z')=>t.put('record',{text},id,{author:'user',at})
  await db.tx(t=>{
    for(const [id,query,text] of cases){
      const pairs=Array.from(query).slice(1).map((c,i)=>query[i]+c)
      assert.ok(!pairs.some(p=>text.includes(p)),id+' shares an adjacent pair')
      write(t,id,text)
    }
    let n=0
    for(const subject of subjects)for(const action of actions)
      write(t,'other'+(++n),subject+action,'2026-12-18T10:00:00Z')
    write(t,'contrary','我试过下午一口咖啡都不碰，可是仍然辗转反侧到清晨。')
    write(t,'hidden','坐轮椅如何到楼上，使用专用升降平台。')
    write(t,'declined','有条旧坡道供行动不便者上下楼。')
    write(t,'long','在这个地点做了一份关于花卉颜色的目录。'.repeat(23)+'找回账号时用于身份验证的备用恢复码保管在保险箱里。')
    t.put('policy',{rules:[{id:'hidden',mode:'denied'}]},'policy',{author:'user'})
  })
  report.corpus=await db.semantic.settle(360000)
  assert.equal(report.corpus.ready,cases.length+subjects.length*actions.length+3)
  report.indexMs=elapsed(start)
  const calls=embedded
  await db.close()
  db=await database({sqlite,embedding})
  assert.equal(db.semantic.status().ready,report.corpus.ready)
  assert.equal(calls,embedded)
  report.embeddingsOnReopen=embedded-calls
  for(const [id,query] of cases){
    const before=await search(query)
    const time=performance.now()
    const matches=await db.semantic.query(query,()=>true)
    assert.ok(matches,'E1 unavailable')
    const after=await search(query,matches)
    const found=after.items.map(x=>x.id)
    assert.ok(!found.includes('hidden'))
    const score=await db.tx(t=>matches(t.list('record')).slice(0,6).map(x=>Math.round(x.similarity*1000)))
    report.queries.push({id,score,lexical:rank(before.items.map(x=>x.id),id),hybrid:rank(found,id),returned:found.length,ms:elapsed(time)})
    if(id==='sleep')report.oppositeRank=rank(found,'contrary')
  }
  const query='登陆密码丢失怎样重置用户凭据'
  const long=await search(query,await db.semantic.query(query,()=>true))
  const passage=long.items.find(x=>x.id==='long')?.passage
  report.latePassage=!!passage?.text.includes('恢复码')&&passage.start>0
  await db.tx(t=>{
    for(const [id,q] of cases)write(t,'new:'+id,q,'2026-12-25T12:00:00Z')
    t.put('relation',{kind:'related_to',from:'new:access',to:'declined',status:'rejected'},'decline',{author:'user'})
  })
  await db.semantic.settle()
  for(const row of report.queries){
    const before=await db.tx(t=>look(t,'new:'+row.id,false))
    const after=await db.tx(t=>look(t,'new:'+row.id,true))
    assert.ok(!after.includes('hidden'))
    if(row.id==='access')assert.ok(!after.includes('declined'))
    row.exploreBefore=rank(before,row.id)
    row.exploreAfter=rank(after,row.id)
  }
  let received
  const runner={enabled:true,forget:async()=>{},turn:async({onTool})=>{
    received=await onTool({name:'search_memory',args:{query:cases[0][1],type:'record'},callId:'e1'})
    return {text:'已核对'}
  }}
  rt=createRuntime({tx:db.tx,semantic:db.semantic,invoke,visible,policy,runner})
  const work=await db.tx(t=>{
    const chat=t.put('conversation',{title:'隔离验证'})
    return rt.accept(t,t.put('message',{conversationId:chat.id,role:'user',text:'找一下无障碍通道'},undefined,{author:'user'}))
  })
  await rt.tick()
  await rt.idle()
  report.runtime=await db.tx(t=>t.get(work.id).data.status)
  report.runtimeFound=received?.items?.some(x=>x.id==='access')
  report.summary={}
  for(const k of ['lexical','hybrid','exploreBefore','exploreAfter']){
    const ranks=report.queries.map(x=>x[k]).filter(Boolean)
    report.summary[k]={at1:ranks.filter(x=>x===1).length,at3:ranks.filter(x=>x<=3).length,at16:ranks.length,n:cases.length}
  }
  report.totalMs=elapsed(start)
  console.log(JSON.stringify(report,null,2))
  assert.equal(report.runtime,'completed')
  assert.equal(received.retrieval,'hybrid')
  assert.ok(report.runtimeFound)
  assert.ok(!received.items.some(x=>x.id==='hidden'))
  assert.ok(report.summary.hybrid.at3>=9)
  assert.ok(report.summary.exploreAfter.at16>=9)
  assert.ok(report.oppositeRank)
  assert.ok(report.latePassage)
}finally{
  await rt?.stop()
  await db?.close()
  await rm(dir,{recursive:true,force:true})
}
