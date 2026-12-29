import {store} from './store.js'
import {ui,types,summary,when,el,div,para,note,soft,act,stack,flex,input,select,field,dialog,description} from './ui.js'

const fieldKinds={text:'文字',number:'数字',boolean:'是或否',date:'日期',ref:'引用',media:'媒体',enum:'选项'}
export function migration(schema){
  const d=dialog('转换已有资料','broad')
  const result=stack()
  const rows=schema.data.fields.map(f=>{
    const id=input('新编号',f.id)
    const label=input('新名称',f.label)
    const fixed=f.multiple||['enum','media','ref'].includes(f.type)
    const type=select('新类型',fixed?{[f.type]:fieldKinds[f.type]}:{text:'文字',number:'数字',boolean:'是或否',date:'日期'},f.type)
    const row=stack(para(f.label+'　'+fieldKinds[f.type],'sec'),div('pair',field('新编号',id),field('新名称',label)),field('新类型',type))
    row.oninput=()=>result.replaceChildren()
    return {f,id,label,type,row}
  })
  function preview(){
    const fields=rows.map(({f,id,label,type})=>({...f,id:id.value.trim(),label:label.value.trim(),type:type.value}))
    const mapping=Object.fromEntries(rows.filter(x=>x.id.value.trim()!==x.f.id).map(x=>[x.f.id,x.id.value.trim()]))
    const base=store.get(schema.id)
    if(!base||base.v!==schema.v)throw Error('资料类型已变化，请重新打开。')
    function inspect(){
      const plan=store.previewMigration(schema.id,fields,mapping)
      const summary='共 '+plan.total+' 项，能转换 '+plan.convertible+' 项，保留原版 '+plan.blocked+' 项。'
      const apply=async()=>{
        const {converted,blocked,remaining}=await store.migrate(plan)
        result.replaceChildren(note('已转换 '+converted+' 项。暂时无法转换的 '+blocked+' 项仍保留原版。'))
        if(remaining>0)result.append(soft('预览下一批',inspect))
      }
      result.replaceChildren(para(summary),soft('应用这一批',apply))
      result.scrollIntoView({block:'nearest'})
    }
    inspect()
  }
  d.append(note('原值保留在历次修改中。一次最多转换 25 项，未能转换的资料保留原版。'),...rows.map(x=>x.row),soft('预览转换',preview),result)
}

const operations={
  schedule:'预约日程',create:'新增',remove:'移除',update:'修改',undo:'撤销',purge:'彻底删除',pair:'配对设备',revoke:'吊销设备',sync:'同步资料',restore:'恢复资料',
  'codex.start':'开始处理','codex.finish':'结束本轮处理','codex.stop':'停止处理',
  get_work:'查看交办',request_wait:'登记等待条件',checkpoint:'记下进展',record_decision:'核对手记中的交代',
  discover:'查找可用功能',describe:'查看功能说明',invoke:'使用扩展',compute:'运行计算',
  apply_change:'处理修改',get_day_context:'查阅日程',read_evidence:'核对原文',search_memory:'查找资料',follow_links:'查看关联',
  open:'打开网址',search:'公开搜索',migration:'转换已有资料',migrate:'转换已有资料'
}
const reasons={owner:'本人决定',workspace:'个人空间的整理权限',automation:'持续委托',chat:'对话',look:'整理手记',tidy:'整理记忆'}
export const authors={user:'本人',bot:'Prism',system:'系统'}
const results={committed:'已记录',read:'已读取',failed:'没有完成',denied:'已拒绝',conflict:'有其他修改',ok:'已核对',invalid:'条件不满足',extension:'扩展检查未通过',
  running:'开始执行',waiting:'正在等待',completed:'已完成',cancelled:'已取消',requested:'已请求',expired:'已过期',duplicate:'已处理过',queued:'已接收',paused:'已暂停'}
export const friendly=x=>!x?'':authors[x]||results[x]||reasons[x]||(/^[\w.:-]+$/.test(x)?'其他':String(x||''))
function revision(o){
  if(!o||o.deleted)return note('无')
  const a=o.data
  return stack(note('版本 '+o.v+'　'+when(o.updated)),a.title&&!a.firstLineTitle&&para(a.title,'sec'),a.text&&para(a.text),a.start&&note(when(a.start)+(a.end?' 到 '+when(a.end):'')),
    a.done!=null&&note(a.done?'已完成':'还没做完'),a.status&&note(friendly(a.status)),a.photo&&note('含照片'),
    el('details','details',el('summary','note','查看全部字段'),description(o)))
}
function usage(u){
  const fields=[['inputTokens','输入'],['cachedInputTokens','其中缓存'],['outputTokens','输出'],['totalTokens','合计']]
  const tokens=fields.filter(([k])=>Number.isFinite(u[k])).map(([k,label])=>label+' '+u[k]).join('，')
  return note([u.model,tokens?'Token　'+tokens:'用量未知',Number.isFinite(u.toolCalls)&&'使用工具 '+u.toolCalls+' 次',Number.isFinite(u.elapsedMs)&&(u.elapsedMs/1000).toFixed(1)+' 秒'].filter(Boolean).join('　'))
}
export function eventLine(e,time){
  const t=store.get(e.targetId)
  const name=t&&(t.data.title||t.data.text||t.data.goal)?summary(t):''
  const title=[authors[e.author]||'系统',(operations[e.operation]||'处理请求')+(types[e.type]||''),name].filter(Boolean).join('　')
  const details=el('details','event',el('summary','',el('span','note num',time(e.at)),el('span','',title)))
  details.ontoggle=()=>{
    if(!details.open||details.childElementCount>1)return
    const history=e.targetId?store.history(e.targetId):[]
    const before=history.find(o=>o.v===e.before),after=history.find(o=>o.v===e.after)
    const why=[friendly(e.result),friendly(e.basis),e.trigger!==e.author&&friendly(e.trigger)].filter(Boolean)
    const links=(e.refs||[]).map(r=>store.get(r.id)).filter(Boolean)
    const source=after?.data?.sourceId&&store.get(after.data.sourceId)
    if(source&&!links.some(o=>o.id===source.id))links.push(source)
    details.append(stack(note([...new Set(why)].join('　')),
      e.query&&para('搜索词　'+e.query),e.url&&para('网址　'+e.url),
      e.count!=null&&note('读到 '+e.count+' 项'),
      (before||after)&&div('pair',stack(note('之前'),revision(before)),stack(note('之后'),revision(after))),
      e.usage&&usage(e.usage),
      links.map(x=>act('原件　'+summary(x),()=>ui.open(x),'text-link')),
      el('details','details',el('summary','note','查看原始回执'),description({data:e})),
      flex(t&&act('打开资料',()=>ui.open(t)),e.undoable&&soft('撤销',()=>store.undo(e.operationId)))))
  }
  return details
}

