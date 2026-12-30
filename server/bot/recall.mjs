// Retrieval works on authorized heads only. The domain gateway rechecks
// access before every read and write. Semantic matches are optional, local
// candidates and must be intersected with the authorized revisions.
import {literalPassage,newest,memoryTier} from '../app/domain.js'

const segmenter=new Intl.Segmenter('zh',{granularity:'word'})
const normalize=s=>String(s??'').normalize('NFKC').toLowerCase().trim()
const stop=new Set('一个 一些 什么 如何 怎么 这个 那个 还有 有没有 我们 可以 还是 不是 没有 这次 最近 之前 帮我 查找 找到 工作日 and for the with was you'.split(' '))
const fields=o=>[o.data.title,o.data.text,o.data.exception,o.data.reason,o.type==='memory'&&o.data.topic,...Object.values(o.data.values??{}),
  o.id,o.data.usage,o.data.whenToUse,Array.isArray(o.data.keywords)&&o.data.keywords.join(' ')]
  .filter(x=>typeof x==='string'&&!x.startsWith('data:')).join('\n')
const between=(a,b)=>newest(a.obj,b.obj)
// Keys are immutable authorized revisions. New revisions cannot reuse old
// normalized text, and a lookup still starts with a freshly filtered list.
const normalized=new WeakMap()
function searchable(obj){
  let value=normalized.get(obj)
  if(!value){
    value={title:normalize(obj.data.title),text:normalize(fields(obj))}
    if(value.text.length<=16384)normalized.set(obj,value)
  }
  return value
}

// Match words as well as overlapping Han pairs when segmentation changes
// across phrases. Keep negations in the source; an opposite experience may
// be precisely the passage that should be read alongside the query.
function terms(text){
  const words=new Map()
  for(const x of segmenter.segment(text.slice(0,1600))){
    if(!x.isWordLike||x.segment.length<2||stop.has(x.segment))continue
    words.set(x.segment,1)
    if(words.size>=32)break
  }
  for(const [part] of text.slice(0,300).matchAll(/\p{Script=Han}{3,}/gu)){
    const chars=Array.from(part)
    for(let i=1;i<chars.length&&words.size<48;i++){
      const pair=chars[i-1]+chars[i]
      if(!stop.has(pair)&&!words.has(pair))words.set(pair,.32)
    }
  }
  return [...words]
}

export function lexicalScan(query){
  const q=normalize(query)
  const features=terms(q),frequency=features.map(()=>0)
  const matches=[]
  let count=0
  function add(obj){
    count++
    if(!q)return
    const {title,text:value}=searchable(obj)
    const exact=value.includes(q)
    let hits
    for(let i=0;i<features.length;i++){
      const [term]=features[i]
      if(value.includes(term)){
        frequency[i]++
        hits??=[]
        hits.push([i,title.includes(term)?1.55:1])
      }
    }
    if(exact||hits)matches.push({obj,exact:exact?(title===q?3:title.includes(q)?2:1):0,hits:hits??[]})
  }
  function finish(){
    const weighted=features.map(([,weight],i)=>weight*Math.log1p((count+.5)/(frequency[i]+.5)))
    const scale=weighted.reduce((a,b)=>a+b,0)||1
    for(const row of matches){
      row.score=row.exact*2+row.hits.reduce((sum,[i,weight])=>sum+weighted[i]*weight,0)/scale
      if(!row.exact&&row.hits.length){
        const [best]=row.hits.reduce((a,b)=>weighted[b[0]]>weighted[a[0]]?b:a)
        row.term=features[best][0]
      }
    }
    return matches
  }
  return {add,finish}
}
// Locate only the handful of rows that are actually displayed. Exact text
// can occur outside the sampled embedding chunks, even during a model outage.
export function resultPassage(row,query){
  const text=row.obj.data.text
  if(row.exact){
    const match=literalPassage(text,query)
    if(match)return match
  }
  return row.passage??(row.term?literalPassage(text,row.term):undefined)
}
function scored(objects,query){
  const scan=lexicalScan(query)
  for(const o of objects)scan.add(o)
  return scan.finish().sort((a,b)=>b.score-a.score||between(a,b))
}

const clue=o=>o.type==='memory'&&memoryTier(o.data)==='clue'&&
  [undefined,'active','topic'].includes(o.data.status)||o.type==='relation'&&o.data.status==='accepted'
function clueHits(objects,query,hints){
  const available=new Map(objects.map(o=>[o.id,o])),results=new Map()
  for(const {obj,score} of scored(hints.filter(clue),query)){
    for(const r of [...obj.data.refs??[],...obj.refs??[]]){
      const source=available.get(r.id)
      if(!source||!['record','question'].includes(source.type)||source.v!==r.v||results.has(r.id))continue
      results.set(r.id,{obj:source,score,hint:obj})
    }
  }
  return [...results.values()]
}

// A clue is a query expansion, not a personal fact. Only boost records
// actually present in the caller's filtered result set, at the indexed revision.
export function ranked(objects,query,hints=[],semanticMatches){
  if(!normalize(query))return [...objects].sort(newest).map(obj=>({obj}))
  const prepared=semanticMatches?.lexical?.(objects,query)
  const hits=new Map((prepared??scored(objects,query)).map(row=>[row.obj.id,prepared?{...row}:row]))
  if(hints.length)for(const {obj,score,hint} of clueHits(objects,query,hints)){
    const existing=hits.get(obj.id)
    const boost=Math.min(1.2,score*.9)
    if(existing){existing.score+=boost;existing.hint=hint}
    else hits.set(obj.id,{obj,score:boost,hint})
  }
  if(semanticMatches)for(const {obj,similarity,passage} of semanticMatches(objects)){
    const existing=hits.get(obj.id)
    const boost=Math.max(0,(similarity-.27)*2.6)
    if(existing){existing.score+=boost;existing.passage=passage}
    else hits.set(obj.id,{obj,score:boost,passage,semantic:true})
  }
  return [...hits.values()].sort((a,b)=>b.score-a.score||between(a,b))
}
export function rank(objects,query,hints=[]){
  return ranked(objects,query,hints).map(x=>x.obj)
}

function month(o){
  const d=o.data.occurred?.start??o.data.occurred??o.created
  return (typeof d==='string'?d:o.created).slice(0,7)
}

// Reserve room for older questions, concrete clue hits and contrasting
// passages instead of letting recent entries fill all sixteen slots.
export function rankRecords(records,source,hints,semantic=[]){
  const query=fields(source),lexical=scored(records,query)
  const expanded=clueHits(records,query,hints)
  const selected=new Map()
  const months=new Set([month(source)])
  const add=(rows,count,diverse=false)=>{
    for(const row of rows){
      if(selected.size>=16||count===0)break
      const key=month(row.obj)
      if(selected.has(row.obj.id)||diverse&&months.has(key))continue
      selected.set(row.obj.id,row)
      months.add(key)
      count--
    }
  }
  add(expanded,4)
  add(semantic,4)
  add(lexical,5)
  const contrast=/反而|却|没能|没法|不再|仍然|例外|但是|意外|相反|并不|还是没|没用|\b(?:but|instead|failed|never)\b/i
  add(lexical.filter(({obj})=>contrast.test(fields(obj).slice(0,1200))),1)
  add(lexical,2,true)
  const byTime=[...records].sort(newest).map(obj=>({obj}))
  const questions=byTime.filter(({obj})=>/[？?]|想知道|怎样|如何|为什么|能不能/.test(fields(obj).slice(0,800)))
  add(questions,2,true)
  if(!questions.some(({obj})=>selected.has(obj.id)))add(questions,1)
  add(byTime,2)
  add([...expanded,...lexical,...byTime],16)
  return [...selected.values()]
}
