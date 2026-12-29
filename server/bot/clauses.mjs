import {explicitSlots} from '../app/domain.js'

// Only the current capture can confer authority. A model may select an anchor,
// but cannot supply the title, target, time or scope of the resulting entry.
export function captureClauses(source,now){
  const d=source?.data
  if(source?.type!=='record'||source.v!==1||source.author!=='user'||source.deleted||source.local||
    !d.text||d.just||d.quote||d.source||d.occurred||d.imported||d.originalAuthor||d.photo||d.photos?.length||
    d.files?.length||source.refs?.length||d.refs?.length||d.text.length>3000)return []
  const expressed=Date.parse(d.expressed??source.created)
  if(!Number.isFinite(expressed)||expressed!==Date.parse(source.created)||now-expressed>=86400000||expressed>now+30000)return []
  if(/[“”「」『』"'?？]|取消|撤回|算了|先别|别记|不必|不要|不用|作废|改天|暂不|举例|例如|假如|如果|可能|也许|试试|更正|说错|只记着|摘录|转发|提醒我|https?:/u.test(d.text))return []
  const timed=new Set(explicitSlots(source,new Date(expressed)).map(x=>x.sourceClause))
  const items=[]
  for(const match of d.text.matchAll(/[^。！？!?；;\n]+[。！？!?；;]?/gu)){
    const start=Array.from(d.text.slice(0,match.index)).length,end=start+Array.from(match[0]).length
    const sourceClause=[source.id,source.v,start,end].join(':')
    if(timed.has(sourceClause)){
      items.push({type:'action',start,end,sourceClause,offline:true})
      continue
    }
    const sentence=match[0].trim().replace(/[。！!；;]$/u,'').trim()
    const entry=sentence.match(/^(?:请)?(?:帮我|给我|替我)?(?:加到|加入|添加|记入|列入|记下|新增|设为|记录)?(?:我的)?(待办事项|待办|近期要办|长期方向|长期目标)\s*[：:]\s*(.+)$/u)
    if(!entry || /[吗呢么]|好不好|要不要|可不可以|能不能|能否|还是|还没决定|再考虑|先不|^不|^没/u.test(entry[2]))continue
    const type=entry[1].startsWith('长期')?'direction':'action'
    items.push({type,title:entry[2].trim(),start,end,sourceClause})
  }
  return items
}
