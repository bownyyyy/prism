// The server and both clients use exactly the same declarative component vocabulary.
export const components = 'list table gallery timeline calendar board map graph document compare chart form'.split(' ')
export const extensions = 'schema collection view skill tool plugin automation'.split(' ')
export const active = o => !!o && !o.deleted && (o.data.status ?? 'active') === 'active'
export const skillLimits = Object.freeze({title:120,whenToUse:500,text:12000})
export const check = (ok, message, code='invalid', meta) => {
  if (!ok) throw Object.assign(new Error(message), {code, ...(meta ?? {})})
}
export const isId = s => typeof s === 'string' && /^[a-zA-Z0-9_:.-]{1,190}$/.test(s) &&
  !['__proto__','prototype','constructor'].includes(s)
export const value = (o, key) => o.data.values?.[key] ?? o.data[key]

export function matches(o, collection) {
  const {members=[],schemaId,query:q} = collection.data
  if (members.includes(o.id)) return true
  if ((!schemaId && !q) || (schemaId && schemaId !== o.data.schemaId) || (q?.type && o.type !== q.type)) return false
  return Object.entries(q?.where ?? {}).every(([k,x]) => value(o,k) === x)
}

export function queryCollection(objects, collection) {
  if (!active(collection)) return []
  const {sort='updated',desc=true} = collection.data.query ?? {}
  const key = o => value(o,sort) ?? o[sort] ?? ''
  return objects.filter(o=>o.id!==collection.id && matches(o,collection))
    .sort((a,b)=> (desc?-1:1)*String(key(a)).localeCompare(String(key(b)),'zh-CN',{numeric:true}) || a.id.localeCompare(b.id))
}

export function dependencies(o) {
  const d=o.data
  return [...new Set([...(d.dependencies ?? []),d.schemaId,d.collectionId].filter(Boolean))]
}

const scalar = {
  text: x=>typeof x==='string', number:Number.isFinite, boolean:x=>typeof x==='boolean',
  date:x=>typeof x==='string' && Number.isFinite(Date.parse(x)),
  ref:(x,f,t)=>isId(x) && !!t.get(x) && (!f.target || t.get(x).type===f.target),
  enum:(x,f)=>f.options.includes(x),media:x=>typeof x==='string' && /^data:[^,]+;base64,/.test(x)
}

export function validateExtension(t,o,previous,migration=false) {
  const {data:d,id,type}=o
  if (type==='entry') {
    const schema=t.get(d.schemaId)
    check(schema?.type==='schema' && active(schema),'这个类型已经停用')
    check(d.schemaVersion===schema.v,'结构已经更新，原内容还在，请核对后保存','conflict')
    check(d.values && Object.keys(d.values).every(k=>schema.data.fields.some(f=>f.id===k)),'有字段没有定义')
    for (const f of schema.data.fields) {
      const x=d.values[f.id]
      if (x==null || x==='') {check(!f.required,'请填写'+f.label);continue}
      const items=f.multiple?x:[x]
      check(Array.isArray(items) && items.length<=100 && (!f.required || items.length) &&
        items.every(i=>scalar[f.type](i,f,t)),'请核对'+f.label)
    }
    return
  }
  if (!extensions.includes(type)) return
  const catalog=t.list().filter(e=>extensions.includes(e.type) && e.id!==id)
  check(['active','disabled','archived','quarantined','draft','sleeping'].includes(d.status ?? 'active'),'请核对扩展状态')
  if(type==='skill'){
    for(const [key,max] of Object.entries(skillLimits)){
      const content=d[key]
      if(key==='whenToUse'&&content==null||previous&&previous.data[key]===content)continue
      check(typeof content==='string'&&content.trim()&&content.length<=max&&!content.includes('\0'),
        '请核对技能名称、使用场景和正文','invalid',{reason:'invalid_skill',field:'data.'+key,
          hint:'请提供不超过 '+max+' 个字符的文字',retryable:true})
    }
    if(!previous||previous.data.title!==d.title){
      const name=d.title.trim().toLowerCase()
      check(!catalog.some(e=>e.type==='skill'&&e.data.title?.trim?.().toLowerCase()===name),'已有同名技能')
    }
  }
  if (!active(o)) {
    check(!catalog.some(e=>active(e) && dependencies(e).includes(id)),'还有其他功能在用，请先停用它们')
    return
  }
  check(Array.isArray(d.dependencies ?? []) && (d.dependencies?.length ?? 0)<=32,'请核对依赖')
  const seen=new Set()
  function visit(e) {
    for (const key of dependencies(e)) {
      check(key!==id,'扩展不能循环依赖')
      if (seen.has(key)) continue
      const dep=t.get(key)
      check(active(dep) && extensions.includes(dep.type),'缺少启用的依赖')
      seen.add(key); visit(dep)
    }
  }
  visit(o)
  if (type!=='automation') {
    check(typeof d.title==='string' && d.title.trim(),'请写下名称')
    check(!catalog.some(e=>e.type===type && active(e) && e.data.title.trim()===d.title.trim()),'已存在同名功能，请复用或修改它')
  }
  if(type==='schema') {
    check(Array.isArray(d.fields) && d.fields.length<=128 && new Set(d.fields.map(f=>f.id)).size===d.fields.length,'请核对字段编号')
    for (const f of d.fields) {
      check(isId(f.id) && f.label && Object.hasOwn(scalar,f.type),'请核对字段定义')
      if(f.type==='enum') check(Array.isArray(f.options) && f.options.length && f.options.every(x=>typeof x==='string'),'请补充选项')
    }
    for(const rel of d.relations??[]){
      check(isId(rel.kind) && !['part_of','related_to','supports','contradicts','answers','references','derived_from'].includes(rel.kind),'不能更改内置关系')
      check(!rel.to || t.get(rel.to)?.type==='schema','请先定义目标类型')
      check(!rel.cardinality||['one','many'].includes(rel.cardinality),'请核对关联数量')
    }
    if (previous && !migration && t.list('entry').some(e=>e.data.schemaId===id)) {
      for(const f of previous.data.fields) {
        const next=d.fields.find(x=>x.id===f.id)
        check(next && next.type===f.type && !!next.multiple===!!f.multiple &&
          (!next.required || f.required) && (f.options??[]).every(x=>next.options?.includes(x)),
          '还有资料在用这些字段，请先转换旧值')
      }
      check(!d.fields.some(f=>f.required && !previous.data.fields.some(x=>x.id===f.id)),'已有资料，请先增加可选字段')
    }
  }
  if(type==='view') {
    const c=t.get(d.collectionId)
    check(c?.type==='collection' && components.includes(d.kind),'请核对集合与展示方式')
    const schema=t.get(c.data.schemaId)
    if (schema) check((d.fields??[]).every(k=>schema.data.fields.some(f=>f.id===k)),'展示字段已变化')
    check((d.actions??[]).every(x=>['read','edit','complete'].includes(x)),'不支持这个操作')
  }
  if (type==='collection') {
    check(!d.schemaId || t.get(d.schemaId)?.type==='schema','请核对类型')
    check(!d.query || Object.keys(d.query).every(k=>['type','where','sort','desc'].includes(k)),'请使用支持的查询条件')
    check(!d.members || Array.isArray(d.members) && d.members.every(isId),'请核对集合成员')
  }
  if(type==='plugin'||type==='tool') {
    check(typeof d.code==='string' && d.code.length<=32768 && Object.hasOwn(d,'sample'),'请提供计算代码和测试输入')
    check(!d.network && !d.permissions?.length,'计算扩展不能访问主机或网络')
  }
  if(type==='automation' && d.enabled) {
    check(typeof d.text==='string' && d.text.trim() && Number.isFinite(Date.parse(d.at)) && ['once','daily','weekly'].includes(d.repeat??'once'),'请核对委托和触发时间')
    if(d.slot)check(d.slot.title?.trim()&&Number.isInteger(d.slot.minutes)&&d.slot.minutes>=5&&d.slot.minutes<=480&&
      Number.isInteger(d.slot.delay)&&d.slot.delay>=5&&d.slot.delay<=1440,'请核对事项、时间和时长')
    if(d.expiresAt)check(Date.parse(d.expiresAt)>Date.parse(d.at),'委托到期时间需要晚于首次执行')
    try {new Intl.DateTimeFormat('en',{timeZone:d.zone})} catch {check(false,'请核对时区')}
  }
}
