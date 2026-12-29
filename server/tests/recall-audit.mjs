// Same synthetic corpus and requests for any installed server tree.
// Pass the extracted 1.2 prism directory to measure its unmodified implementation.
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'
import {strict as assert} from 'node:assert'
const root=process.argv[2]?pathToFileURL(resolve(process.argv[2])+'/'):new URL('../',import.meta.url)
const {Workspace}=await import(new URL('app/workspace.js',root))
const {invoke,visible}=await import(new URL('core/gateway.mjs',root))
const {assemble}=await import(new URL('bot/context.mjs',root))
const t=new Workspace().begin()
const put=(type,id,data,at='2021-01-01T00:00:00Z',author='user')=>t.put(type,data,id,{at,author})
const record=(id,text,at)=>put('record',id,{text},at)
const basis=id=>({id,v:1})
const cases=[
  ['river','我在哪里能避开车流的噪声？','河堤水声','沿着河堤水声一路走，终于听清了鸟鸣。'],
  ['writing','读后感开头卡了好几天。','图书馆摘抄','这回在图书馆摘抄完一段就能接着写。'],
  ['rest','怎样才能午睡一会儿？','遮光窗帘','换上了遮光窗帘，房间暗下来。'],
  ['garden','我总忘记照顾阳台的花。','自动滴灌','自动滴灌终于装好了。'],
  ['cycling','晚高峰骑车回家太吵。','林间小路','林间小路很安静。'],
  ['language','开口说外语时脑子空白。','双人练习','做完双人练习就不紧张了。']
]
for(const [id,text,term,now] of cases){
  record(id,text)
  put('memory','clue:'+id,{title:'线索',text:term,refs:[basis(id)]},undefined,'bot')
  record('new:'+id,now,'2026-10-07T00:00:00Z')
}
record('opposite','在图书馆摘抄了三页，但是仍然没能动笔。')
record('denied','读后感的秘密笔记。')
put('memory','private',{title:'线索',text:'图书馆摘抄',refs:[basis('denied')]},undefined,'bot')
put('policy','policy',{rules:[{id:'denied',mode:'denied'}]})
record('retired','只能依靠已归档的检索提示。')
put('memory','old',{title:'线索',text:'图书馆摘抄',status:'archived',refs:[basis('retired')]},undefined,'bot')
record('nolink','在哪里可以找到无障碍设施？')
record('escalator','旋转扶梯旁边有直达电梯。')
record('rejected','图书馆摘抄的无关场景。')
put('relation','rejection',{from:'rejected',to:'new:writing',kind:'related_to',status:'rejected'})
for(let i=0;i<600;i++)record('other:'+i,'库存单号 '+i+'，核对过程未发现缺项。','2026-12-01T00:00:00Z')
const search=(query,type='record')=>invoke(t,{name:'search_memory',args:{query,type},
  run:{kind:'chat',policy:1,id:'synthetic'},operationId:crypto.randomUUID()}).items.map(x=>x.id)
const candidates=id=>JSON.parse(assemble(t,{id:'work',data:{kind:'look',sourceId:'new:'+id,refs:[basis('new:'+id)]}},
  null,{visible,now:Date.parse('2026-12-27T08:00:00Z'),fresh:true}).text).candidates.map(x=>x.id)
const hits=cases.map(([id,,term])=>({id,search:search(term).indexOf(id)+1,look:candidates(id).indexOf(id)+1}))
const result={environment:'synthetic, no network or model',records:t.list('record').length,
  queries:hits,searchHits:hits.filter(x=>x.search).length,candidateHits:hits.filter(x=>x.look).length,
  contrary:candidates('writing').includes('opposite'),rejectedInCandidates:candidates('writing').includes('rejected'),
  hiddenInSearch:search('图书馆摘抄').includes('denied'),archivedBoost:search('图书馆摘抄').includes('retired'),
  noClue:search('直达电梯').includes('nolink')}
console.log(JSON.stringify(result,null,2))
if(!process.argv[2]){
  assert.equal(result.searchHits,cases.length)
  assert.equal(result.candidateHits,cases.length)
  assert.equal(result.contrary,true)
  for(const k of ['hiddenInSearch','archivedBoost','rejectedInCandidates'])assert.equal(result[k],false,k)
}
