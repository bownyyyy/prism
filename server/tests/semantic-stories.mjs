// Fixed evaluation with over 512 real embeddings, competing evidence, and
// unanswerable questions. The HTTP client gets revision anchors only.
import assert from 'node:assert/strict'
import {start} from '../core/service.mjs'
import {Store} from '../app/store.js'
import {localEmbedding,model} from '../core/local-embedding.mjs'
import {invoke,policy} from '../core/gateway.mjs'

const cases=[
  ['quiet','哪儿可以找个清静角落写作','市档案馆三楼有间阅览室，几乎没人，下午能专心改完两章稿子。','商场楼上新开的咖啡店一直在放音乐。'],
  ['keys','备用钥匙放到哪了','多配的那把开门用的小铜片收进了门厅右边的饼干盒。','电动车的遥控器在玄关。'],
  ['post','寄大件上门取货的办法','在快递小程序下单后，第二天师傅把两个行李箱一起搬走了。','邮局周末只收小包裹。'],
  ['art','怎么避免水彩画纸起皱','画之前四边用胶带固定在木板上，颜料干透后揭开，很平整。','把铅笔削尖后才开始打草稿。'],
  ['tea','decaf','睡前我现在只泡不含咖啡因的南非红茶。','早起照样要喝一杯浓缩。'],
  ['vegetarian','vegetarian restaurant','河畔的小馆只有蔬菜、豆腐和菌菇，没有荤菜，适合不吃肉的朋友。','周末去了新开的烤肉店。'],
  ['bike','一早去单位怎么避开地铁','工作日沿运河骑车只需要二十五分钟，办公楼后面能锁车。','周末早晨的公交很挤。'],
  ['waterproof','徒步时突然下雨，怎样保护相机','爬山前把镜头和机身分开装进双层密封袋，过溪水也没进水。','摄影展的门口有架子可以放伞。'],
  ['feedback','别人指出问题时我怎么才能不急着辩解','这次听完批评，我先重复了一遍对方的意思，再解释缘由，气氛缓和了很多。','上次一争论就把话题岔开了。'],
  ['focus','什么做法让我更专注','把所有通知关掉再开文档，连续两小时一句都没被打断。','原本想静下心看报告，手机响个不停。'],
  ['suit','那次面试穿的衣服','去公司参加最后一轮招聘时，选了浅灰色西服和白衬衫。','去年运动会发的是红帽子。'],
  ['receipt','退货凭据还留着吗','新耳机的小票夹在保修卡背面，可以拿去柜台换钱。','出差的发票已经交掉。'],
  ['music','演讲声音太小','上台前请音响师把无线麦克风的增益调高，最后一排也能听见了。','听歌时总把耳机的音量开得很低。'],
  ['cooking','怎么让饭不粘锅','米煮好后断电，盖着再焖十分钟，盛的时候内胆很干净。','早餐买了两个包子。'],
  ['sleep','提高睡眠质量有没有成功过','把卧室遮光帘换厚后连续一周都一觉到天亮。','试过早些躺下还是半夜醒来。'],
  ['lost','丢东西以后联系谁','上回背包落在车上，到终点站找值班调度员领回来了。','搬家时把旧衣物送给了朋友。'],
  ['birthday','给爸爸过生日准备什么','父亲上次吹蜡烛时说最喜欢我亲手做的栗子蛋糕。','朋友每逢纪念日都喜欢收花。'],
  ['museum','博物馆免票怎么进去','市展览馆周三凭身份证在侧门预约后不用花钱。','上次音乐会买了两张学生票。']
]
const empty=['南极科考站的历史','木星磁场方向','半导体制程良率','古希腊语语法','深海热液喷口','风力发电机叶片设计','medieval taxation in Iceland','orbital mechanics of comets']
const topics=['阳台种菜','围棋课','公司聚餐','画室预约','毕业相册','钢琴调音','夏令营','公益市集','中文读书会','交换书信','商务旅行','单车保养','乐器租赁','采购清单','场馆借用','新书发布','租房事宜','户外露营','宠物洗澡','图纸打印','城市马拉松','临时工位','咖啡豆采购','签证办理','舞台排练','文具采购','英语听力','期末报告','书架组装','花店送货','作品征集','周年聚会']
const variants=['改在周日再讨论。','由小组里另外两个人一起处理。','需要核对最后的价格。','这回赶上了好天气。','的照片放在蓝色文件夹里。','没有及时收到回复。','比上一年顺利许多。','因为时间冲突只好取消。','提前准备了两份资料。','记录只保留纸质版。','临出门才想起要带证件。','地点换到南门附近。','中途换了负责人。','名单还缺一个人。','的纸条留在冰箱上。','在下周五下午结束。']
const arg=process.argv[2]
assert.match(arg??'',/^(?:\d{2,5}|--internal)$/)
const actual=localEmbedding(arg==='--internal'?undefined:'http://127.0.0.1:'+arg)
let calls=0
const embedding={queryMs:12000,paceMs:0,embed:async(input,signal)=>{
  assert.ok(!input.some(s=>s.includes('forbidden-fixture')))
  calls+=input.length
  return actual(input,signal)
}}
const service=await start({sqlite:':memory:',runner:{enabled:false},embedding})
await service.runtime.stop()
const client=await new Store().init({load:()=>({}),write:()=>{}})
const report={synthetic:true,model,arch:process.arch,queries:[],unanswerable:[]}
const started=performance.now()
try{
  await service.db.tx(t=>{
    const put=(id,text,year='2020')=>t.put('record',{text},id,{author:'user',at:year+'-05-22T12:00:00Z'})
    for(const [id,,yes,no] of cases){put(id,yes);put('near-'+id,no,'2025')}
    let n=0
    for(const topic of topics)for(const variant of variants)put('other'+(++n),topic+variant,'2026')
    put('long','🌿 翻到旧相册。'+'这段时间每天都在院子里查看植物，测量枝叶的高度。'.repeat(480)+
      '最后决定去机场时乘坐夜班大巴，末班车从汽车南站开出。'.repeat(4))
    put('forbidden','forbidden-fixture '+cases[0][1])
    t.put('policy',{rules:[{id:'forbidden',mode:'no_analysis'}]},'policy',{author:'user'})
  })
  report.index=await service.db.semantic.settle(900000)
  report.indexMs=Math.round(performance.now()-started)
  report.embeddedChunks=calls
  assert.equal(report.index.ready,549)
  assert.equal(report.index.partial,1)
  await client.pair(service.origin,(await service.invite()).code,'synthetic evaluation')
  client.stop()
  const find=async query=>{
    const response=await client.recall(query)
    assert.equal(response.retrieval,'hybrid')
    assert.ok(!response.items.some(x=>x.id==='forbidden'))
    return response.items
  }
  for(const [id,q] of cases){
    const plain=await service.db.tx(t=>invoke(t,{name:'search_memory',args:{type:'record',query:q},operationId:crypto.randomUUID(),
      run:{policy:policy(t),kind:'chat',id:'evaluation'}}))
    const time=performance.now(),items=await find(q)
    const rank=(entries,key)=>entries.slice(0,16).findIndex(x=>x.id===key)+1
    report.queries.push({id,lexical:rank(plain.items,id),hybrid:rank(items,id),near:rank(items,'near-'+id),
      ms:Math.round(performance.now()-time),candidates:items.length})
  }
  for(const q of empty){
    const items=await find(q)
    report.unanswerable.push({query:q,candidates:items.length,semanticOnly:items.filter(x=>x.match==='semantic').length})
  }
  const result=await find('凌晨的航班怎么从市区出发')
  const passage=result.find(x=>x.id==='long')?.passage
  report.conclusion=passage??null
  report.noAnswerWithCandidates=report.unanswerable.filter(x=>x.candidates>0).length
  report.summary=Object.fromEntries(['lexical','hybrid'].map(mode=>[mode,Object.fromEntries([1,3,5,16].map(n=>[
    'at'+n,report.queries.filter(x=>x[mode]&&x[mode]<=n).length]))]))
  report.elapsedMs=Math.round(performance.now()-started)
  console.log(JSON.stringify(report,null,2))
  assert.ok(report.summary.hybrid.at5>report.summary.lexical.at5)
  assert.ok(passage?.start>10000,'The end of a long note was missed')
}finally{client.stop();await service.close()}
