import {check,validateExtension,isId,active} from './extensions.js'
import {ref} from './domain.js'

function convert(x,type) {
  if(x==null)return x
  if(type==='text' && ['boolean','number','string'].includes(typeof x))return String(x)
  if(type==='number' && typeof x==='string' && x.trim() && Number.isFinite(Number(x)))return Number(x)
  if(type==='boolean'&&['true','false'].includes(x))return x==='true'
  if(type==='date'&&typeof x==='string'&&Number.isFinite(Date.parse(x)))return new Date(x).toISOString()
  return x
}
export function migrationPlan(t,id,fields,mapping={}) {
  const schema=t.get(id)
  check(schema?.type==='schema'&&active(schema),'请先选择启用的资料类型')
  const current=schema.data
  const same=JSON.stringify(current.fields)===JSON.stringify(fields)
  const target={...schema,data:{...current,fields},v:schema.v+Number(!same)}
  check(Object.entries(mapping).every(([k,v])=>isId(k)&&isId(v)&&fields.some(f=>f.id===v)),'请核对新旧字段')
  validateExtension(t,target,schema,true)
  const bound=t.list('collection').filter(o=>o.data.schemaId===schema.id).map(o=>o.id)
  for(const view of t.list('view').filter(o=>active(o)&&bound.includes(o.data.collectionId))) {
    check([...(view.data.fields??[]),view.data.group].filter(Boolean).every(k=>fields.some(f=>f.id===k)),
      '视图「'+view.data.title+'」仍在用旧字段，请先调整视图')
  }
  const rows=t.list('entry').filter(o=>o.data.schemaId===id&&o.data.schemaVersion!==target.v)
  const candidates=[],blocked=[]
  const context={get:key=>key===id?target:t.get(key)}
  for(const row of rows){
    try{
      const values=Object.create(null)
      for(const [key,x] of Object.entries(row.data.values)){
        const to=Object.hasOwn(mapping,key)?mapping[key]:key
        const f=fields.find(f=>f.id===to)
        check(f && !Object.hasOwn(values,to),'缺少无损映射')
        values[to]=Array.isArray(x)&&f.multiple ? x.map(y=>convert(y,f.type)) : convert(x,f.type)
      }
      const data={...row.data,values,schemaVersion:target.v}
      validateExtension(context,{...row,data},row)
      candidates.push({type:'entry',data,id:row.id,expected:row.v,refs:row.refs})
    }catch {blocked.push(ref(row))}
  }
  return {id,version:schema.v,fields,mapping,convertible:candidates.length,blocked:blocked.length,total:rows.length,
    prior:rows.map(ref),target,candidates,same}
}
export function migrationBatch(t,preview) {
  const plan=migrationPlan(t,preview.id,preview.fields,preview.mapping)
  check(plan.version===preview.version && JSON.stringify(plan.prior)===JSON.stringify(preview.prior),
    '资料有变化，请重新核对后再转换','conflict')
  const items=plan.candidates.slice(0,25)
  const result={converted:items.length,remaining:plan.convertible-items.length,blocked:plan.blocked,version:plan.target.v}
  if(!plan.same)items.unshift({id:plan.id,type:'schema',data:plan.target.data,expected:plan.version,migration:true})
  return {items,result}
}
