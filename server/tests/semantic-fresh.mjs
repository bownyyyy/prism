// Additional synthetic data written after choosing the E1 scoring rule.
// No per-example tuning. Report incorrect rankings and no-answer candidates.
import assert from 'node:assert/strict'
import {localEmbedding,model} from '../core/local-embedding.mjs'
import {database} from '../core/database.mjs'
import {invoke,policy} from '../core/gateway.mjs'
import {memoryScope} from '../core/visibility.mjs'
const examples=[
  ['relay','如何避免分工时重复劳动','每人先在看板上认领一项，再开始做，几个人终于没撞车。','开完会把文件打印了三份。'],
  ['package','快递单上的隐私怎么处理','扔纸箱前把收件人地址和电话号码用黑笔涂掉了。','包裹还在小区门口。'],
  ['boarding','带猫出远门前要准备什么','长途旅行前给英短订了寄养，提前把疫苗本交给店员。','我去外地一般坐火车。'],
  ['distance','remote collaboration','分散在三个城市的同事轮流在共享文档里留言，免去了跨时区开会。','坐在一起画白板时气氛很热烈。'],
  ['reserve','应急资金','工资到账后先划出一部分留作生病或失业时的生活费。','这个月多交了一笔物业费。'],
  ['cake','家里没有秤时怎样确定面粉用量','上次烘焙照着食谱里的杯数取料，一样能成功。','买菜用的电子磅需要换电池。'],
  ['reading','记不住读过的内容','合上书试着用自己的话复述，第二天脑子里还挺清楚。','昨晚又翻了一遍漫画。'],
  ['weekend','适合带孩子去的免费活动','市民广场周日上午有亲子手工课，不收报名费。','儿童剧院的票涨了二十块。'],
  ['card','银行卡被吞那次找了谁','自助取款机没有吐出卡片，打给网点值班经理，次日带身份证领回。','借书证忘在前台。'],
  ['camera','改善夜景照片模糊的问题','用脚架固定机身，快门延迟两秒，街灯的轮廓清晰了。','天快黑了，就早点回家了。'],
  ['meeting','怎样防止讨论跑题','开始前把唯一要解决的分歧写在白板上，半小时就得到了结论。','新会议室最多能坐二十个人。'],
  ['heating','冬天屋里漏风怎么办','给窗框四周装好橡胶密封条，客厅暖和多了。','刚从北方回来，把围巾收进抽屉。']
]
const topics=['松树苗','街舞班','网球场','票据抬头','旅行箱','铅笔盒','遮阳伞','早餐摊','图书角','无线网','教学楼','缝纫机','美术课','洗衣机','白衬衫','门禁卡','跑步机','结业证','植物标牌','打印机','自行车','硬盘','课桌','行程表']
const variants=['这次放在北门门房。','预算三百元。','计划月底再处理。']
const absent=['太阳耀斑预测','全球海水盐度分布','量子场论的起源','刻蚀机原理','南美洲印加帝国','tides on the moon','how to classify volcanoes','拉丁文语法','古生物化石鉴定','哈尔滨冬奥场馆名单']
const port=process.argv[2]
assert.match(port??'',/^(?:\d{2,5}|--internal)$/)
const embed=localEmbedding(port==='--internal'?undefined:'http://127.0.0.1:'+port)
const db=await database({sqlite:':memory:',embedding:{embed,paceMs:0,queryMs:12000}})
const report={synthetic:true,model,arch:process.arch,cases:[],absent:[]}
try{
  await db.tx(t=>{
    const put=(id,text)=>t.put('record',{text},id,{author:'user',at:'2024-03-01T05:00:00Z'})
    for(const [id,,yes,no] of examples){put(id,yes);put('near-'+id,no)}
    let seq=0
    for(const topic of topics)for(const v of variants)put('d'+(++seq),topic+v)
  })
  report.coverage=await db.semantic.settle(480000)
  assert.equal(report.coverage.ready,96)
  const run={kind:'chat',id:'audit',policy:await db.tx(policy)}
  const search=async(query,use)=>{
    const matches=use?await db.semantic.query(query,()=>true,undefined,t=>memoryScope(t,run,'record')):null
    if(use)assert.ok(matches)
    const response=await db.tx(t=>invoke(t,{run,name:'search_memory',args:{type:'record',query},
       operationId:crypto.randomUUID(),semanticMatches:matches}))
    return response.items.map(o=>o.id)
  }
  for(const [id,q] of examples){
    const baseline=await search(q,false),hybrid=await search(q,true)
    report.cases.push({id,lexical:baseline.indexOf(id)+1,hybrid:hybrid.indexOf(id)+1,near:hybrid.indexOf('near-'+id)+1})
  }
  for(const q of absent)report.absent.push({query:q,results:(await search(q,true)).length})
  report.noAnswerWithCandidates=report.absent.filter(e=>e.results>0).length
  for(const mode of ['lexical','hybrid'])
    report[mode]=Object.fromEntries([1,3,5,16].map(n=>['at'+n,report.cases.filter(r=>r[mode]&&r[mode]<=n).length]))
  console.log(JSON.stringify(report,null,2))
}finally{await db.close()}
