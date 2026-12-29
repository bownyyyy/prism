// Second diagnostic set. The weak-match rejection threshold was subsequently
// adjusted after looking at these examples. Do not call this a blind estimate.
import assert from 'node:assert/strict'
import {database} from '../core/database.mjs'
import {localEmbedding,model} from '../core/local-embedding.mjs'
import {invoke} from '../core/gateway.mjs'
const endpoint=process.argv[2]
assert.ok(/^\d+$/.test(endpoint)||endpoint==='--internal')
const embed=localEmbedding(endpoint==='--internal'?undefined:'http://127.0.0.1:'+endpoint)
const db=await database({sqlite:':memory:',embedding:{embed,paceMs:0,queryMs:15000}})
const cases=[
  ['mint','mint','把薄荷移到了朝东的窗边。','这周的罗勒长出了新叶。'],
  ['luggage','luggage','行李箱放在楼梯下储物柜最靠里。','出门记得提前两小时到机场。'],
  ['medals','swimming','周五晚上和邻居去泳池练了十趟自由泳。','跑步比赛在星期四下午举行。'],
  ['shade','避暑','午后去地下一层的阅览室，空调特别凉快。','冬天最冷的时候总在露台晒太阳。'],
  ['revenues','报销','出差回来把发票交给财务，三天就打款了。','开会前打印好每个月的预算表。'],
  ['broken','维修','笔记本电脑黑屏后送去售后换主板。','把相册的照片备份到新硬盘。'],
  ['kitchen','晚餐吃点清淡的','下班回来煮了小米粥，拌了一份黄瓜。','去食堂买了一大份麻辣香锅。'],
  ['fatigue','整天盯屏幕眼睛酸','午休到楼顶望远，视线终于不再模糊。','椅子靠背调整后肩膀轻松很多。'],
  ['sound','怎么让邻居听不到琴声','练习室换上吸音棉，门缝也贴了密封条。','楼下的小孩在练小提琴。'],
  ['plants','哪一种花耐旱','仙人掌一个月忘了浇水仍然活得好好的。','盆景一天没有补水就垂下了叶片。'],
  ['traffic','绕开拥堵的路段','走南面的隧道比高峰期过桥节约了半个小时。','我在河岸走了两万步。'],
  ['listen','听不清会议里其他人讲话','新耳机打开通透模式后同事的声音明白多了。','同学提醒我把开会时间改到明早。']
]
const negative=['弦理论与引力波','火星上能否种水稻','量子霍尔效应','古巴的地质史','how to sail across the Pacific']
const run={id:'qa',kind:'chat',policy:1}
const search=(query,semanticMatches)=>db.tx(t=>invoke(t,{name:'search_memory',args:{query,type:'record'},operationId:crypto.randomUUID(),run,semanticMatches}))
const report={model,synthetic:true,queries:[],negative:[]}
try{
  await db.tx(t=>{
    for(const [id,,yes,near] of cases){
      t.put('record',{text:yes},id,{author:'user'})
      t.put('record',{text:near},'near-'+id,{author:'user'})
    }
    for(const text of ['春天在屋顶看星星。','去年的安排都记在蓝色本子里。','邻居的猫很亲人。','工作日每天都在厨房做早餐。','下午三点去银行。','手机屏幕的亮度调低了一半。','跑了十分钟就开始下雨。','garden','合同上写了三个日期。','想多留一些空闲。'])
      t.put('record',{text},undefined,{author:'user'})
  })
  const status=await db.semantic.settle()
  assert.equal(status.ready,34)
  for(const [id,query] of cases){
    const matches=await db.semantic.query(query,()=>true)
    assert.ok(matches)
    const lexical=await search(query)
    const hybrid=await search(query,matches)
    const ids=hybrid.items.map(o=>o.id)
    const score=await db.tx(t=>matches(t.list('record')).slice(0,6).map(x=>Math.round(x.similarity*1000)))
    report.queries.push({id,score,lexical:lexical.items.findIndex(o=>o.id===id)+1,hybrid:ids.indexOf(id)+1,near:ids.indexOf('near-'+id)+1,candidates:ids.length})
  }
  for(const text of negative){
    const matches=await db.semantic.query(text,()=>true)
    const score=await db.tx(t=>matches(t.list('record')).slice(0,6).map(x=>Math.round(x.similarity*1000)))
    const result=await search(text,matches)
    report.negative.push({query:text,score,semanticOnly:result.items.filter(o=>o.match==='semantic').length,total:result.items.length})
  }
  for(const mode of ['lexical','hybrid']){
    report[mode]=Object.fromEntries([1,3,5,16].map(n=>['at'+n,report.queries.filter(x=>x[mode]>0&&x[mode]<=n).length]))
  }
  console.log(JSON.stringify(report,null,2))
  assert.ok(report.hybrid.at5>report.lexical.at5)
}finally{await db.close()}
