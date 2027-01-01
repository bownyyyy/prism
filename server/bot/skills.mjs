import {active} from '../app/extensions.js'
import {rank} from './recall.mjs'

export const builtinSkills=Object.freeze([
  {
    id:'prism:skill:record-design',version:1,title:'记录本设计',
    whenToUse:'新建记录本、设计或调整字段时。沿用已有模板追加一条记录时跳过。',
    text:`先确认一条记录代表什么。用 discover 查已有记录本，再用 describe 读取集合及关联 schema 的字段和版本。只想记一条时用原结构写 entry，值放 values，带 schemaId 和 schemaVersion。不要为每天新建模板。
确需新建时，用 apply_change 先建 schema，再建绑定 schemaId 的 collection，最后按用途建一个 view。空表不写入示例。独立记录本需隔离数据，复用设计时可复制字段定义，避免共享 schemaId 导致记录混在一起。未要求改版就保留原模板和历史数据。
字段用短名称，每项只记录一个有用事实。可以推导的值不重复问。只有缺少就无法成立的字段才设 required。数字用 number，单位放 unit，日期用 date。不得假设重量、次数、进度或休息状态。
互斥状态用一个 enum 和简短 options。同类且可同时选择的值用一个 enum，设 multiple:true，values 中用数组保存。只有每项都需区分“否”和“未填写”时才设独立 boolean，未填写不等于 false。
例如只需训练打卡时，用日期、状态和选填的训练部位。部位多选，休息时可不填。若用户按组追踪重量，则按组设计动作、重量和次数。仅在本人明确提供这些事实时填入。`
  },
  {
    id:'prism:skill:view-design',version:1,title:'视图选择',
    whenToUse:'创建或调整视图，或用户希望换一种方式查看记录时。',
    text:`先查已有 view 和 collection，核对 schema 的字段。能直接使用时给出已有入口。本人明确指定布局时优先满足。其他情况先给一个最符合日常操作的视图。
按日打卡或回看哪天记录了用 calendar，需要日期字段。对比多项数据用 table，快速翻看短记录用 list，按状态推进可用 board，确有可比较数值且用户关心趋势时用 chart。不要为凑齐图表生成数据。
提交 view 时用实际 collectionId、简短 title 和 kind。fields 只选当前 schema 存在且与目的相关的字段编号。避免重复标题、装饰标签、示例统计和大段说明。没有改动原始数据的请求时只调整展示。`
  },
  {
    id:'prism:skill:interaction-design',version:1,title:'交互提问',
    whenToUse:'准备通过 request_wait 向本人询问缺失的决定或设计选择表单时。',
    text:`先看本人原话、当前记录和已确认的偏好。能继续就直接完成。只有答案会改变结果且不能安全判断时才暂停。
每次只突出一个决定。互斥选项用 single，可同时成立用 multi，明确的二元问题用 toggle。优先给两三个易区分的短选项，必要时允许自己填写。未知事实不预选，不把未回答当成否。
把必须一起决定的问题合在一张短表单中。避免要求本人配置字段类型、挑布局或阅读重复解释。最后只说明确实保存了什么，审批、授权和采纳仍遵守原有流程。`
  }
].map(Object.freeze))

export const builtinIndex=builtinSkills.map(({id,version,whenToUse})=>
  id+' v'+version+' '+whenToUse).join('\n')

export function availableSkill(o,disabled){
  return active(o)&&!o.id.startsWith('prism:skill:')&&!disabled.includes('describe')&&!disabled.includes(o.id)
}

export function personalHints(t,source,can,disabled,remember){
  if(disabled.includes('discover')||disabled.includes('describe'))return []
  const query=source?.data.text?.replace(/今天|昨天|明天|记录本?|帮我|一下|分享|\b(?:today|yesterday|tomorrow|please|record|log)\b/giu,' ').trim()
  if(!query)return []
  const candidates=t.list('skill').filter(o=>availableSkill(o,disabled)&&can(o)&&
    typeof o.data.whenToUse==='string'&&o.data.whenToUse.trim())
  const index=candidates.map(({id,updated,data})=>({id,updated,
    data:{title:data.title,whenToUse:data.whenToUse.slice(0,500)}}))
  return rank(index,query).slice(0,3).map(({id,data})=>{
    const o=remember(t.get(id))
    return {id,version:o.v,title:data.title,whenToUse:data.whenToUse}
  })
}
