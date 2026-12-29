import {wikiMap} from './wiki-map.js'
import {store} from './store.js'
import {value,components} from './extensions.js'
import {ui,narrow,when,dateText,dateKey,types,titleOf,summary,ref,el,div,para,note,icon,by,act,soft,ib,dialog,menu,field,input,area,select,choices,editForm,choose,flex,stack,update,check,selected,textVersions,drop,picture,photo,pickPhoto,tabs,sources,enabled} from './ui.js'
import {editKnowledge,capture} from './notes.js'

const kinds={list:'列表',table:'表格',gallery:'画廊',timeline:'时间线',calendar:'日历',board:'看板',map:'地图',graph:'关系图',document:'文档',compare:'并读',chart:'图表',form:'表单'}
const addMember=(o,items)=>choose('放进'+summary(o),items,x=>{
  const members=o.data.members||[]
  return update(o,{members:members.includes(x.id)?members.filter(k=>k!==x.id):[...members,x.id]})
},o.data.members)
const displayable=parent=>store.list().filter(o=>o.id!==parent.id&&!!o.local===!!parent.local&&
  ['record','experience','question','answer','direction','method','understanding','entry','artifact','action'].includes(o.type))

const categories={topic:'主题',collection:'集合',wiki:'个人 Wiki',question:'疑问',experience:'经历',method:'我的办法',understanding:'我的理解',claim:'观察',answer:'回答'}
const starts={
  topic:'新建主题', collection:'新建集合', wiki:'写一页 Wiki', question:'写下疑问',
  experience:'记一段经历', method:'记下办法', understanding:'写下我的理解', claim:'打开对话', answer:'写下回答'
}
function firstStep(text,label,action,other){
  return div('first-step',text&&para(text),flex(soft(label,action),other))
}
function memberActions(parent,items){
  const draft=store.draft('record:in:'+parent.id)
  const write=()=>capture(null,{parent})
  const chooseExisting=()=>addMember(parent,items)
  const label=draft?'继续写手记':'写一篇手记'
  const manage='放进'+types[parent.type]
  return {write,chooseExisting,label,empty:()=>{
    const text=draft?'有未完成的草稿。':null
    if(items.length&&!draft)return firstStep(text,manage,chooseExisting,act(label,write))
    return firstStep(text,label,write,items.length?act(manage,chooseExisting):null)
  }}
}
function createAnswer(){
  const questions=store.list('question')
  if(!questions.length)return editKnowledge('answer')
  const d=dialog('想回答哪一个问题？')
  d.append(act('单独写下回答',()=>{d.close();editKnowledge('answer')}))
  for(const o of questions)d.append(act([div('grow',para(summary(o)),note(dateText(o.created))),icon('right')],()=>{
    d.close()
    editKnowledge('answer',null,{questionId:o.id,refs:[ref(o)],local:o.local})
  },'nav'))
}
function categoryTabs(key){
  const large=document.documentElement.dataset.large==='true'
  const compact=narrow.matches||large
  const primary=['topic','collection','wiki']
  const keys=compact?[...new Set([...primary,key])]:Object.keys(categories)
  function select(type){
    ui.go('topic',{type})
    const active=document.querySelector('.category-bar [aria-selected="true"],.category-bar .category-picker')
    active?.focus({preventScroll:true})
  }
  if(large&&narrow.matches){
    const show=()=>menu('全部分类',Object.entries(categories).map(([k,label])=>[label,()=>select(k)]))
    return div('category-bar',act([icon('layers'),'全部分类'],show,'btn plain category-picker',{'aria-haspopup':'dialog'}))
  }
  const bar=tabs(Object.fromEntries(keys.map(k=>[k,categories[k]])),key,select)
  bar.setAttribute('aria-label','资料分类')
  for(const tab of bar.children)tab.tabIndex=tab.getAttribute('aria-selected')==='true'?0:-1
  bar.onkeydown=e=>{
    const i=keys.indexOf(key)
    const next={ArrowRight:(i+1)%keys.length,ArrowLeft:(i+keys.length-1)%keys.length,Home:0,End:keys.length-1}[e.key]
    if(Number.isInteger(next)){e.preventDefault();select(keys[next])}
  }
  const more=()=>menu('更多分类',Object.entries(categories).filter(([k])=>!primary.includes(k)).map(([k,label])=>[label,()=>select(k)]))
  return div('category-bar',bar,compact&&ib('more','更多分类',more))
}
function chapter(o){
  const {text,exception}=o.data
  return div('organized',stack(o.author==='bot'?by('Prism 整理'):note('我写的'),para(text),sources(o),act('查看来处',()=>ui.open(o))),exception&&stack(note('也有例外'),para(exception)))
}
function tile(o){
  const data=o.data
  const img=photo(data.photo)
  const content=img?el('figure','',img,el('figcaption','',para(summary(o),''),note(dateText(o.created)))):
    div('words',o.author==='bot'&&by(),para(data.text||titleOf(o),data.quote?'quote cite line-clamp':'own line-clamp'),note(data.source||dateText(o.created)))
  return act(content,()=>ui.open(o),'tile')
}
function topic(){
  const topic=store.get(ui.args.id)
  if(topic?.type==='topic'){
    const members=(topic.data.members||[]).map(id=>store.get(id)).filter(Boolean)
    const sections=['wiki','claim'].flatMap(t=>store.list(t)).filter(x=>x.data.topicId===topic.id)
    const items=displayable(topic)
    const actions=memberActions(topic,items)
    const options=()=>menu('主题',[
      [actions.label,actions.write],
      items.length&&['管理内容',actions.chooseExisting],
      ['修改主题',()=>editKnowledge('topic',topic)],
      ['写下我的理解',()=>editKnowledge('wiki',null,{topicId:topic.id,local:topic.local})],
      !topic.local&&['问 Prism',()=>ui.ask(topic)],
      ['历次修改',()=>textVersions(topic)],
      ['移到回收站',()=>drop(topic,()=>ui.go('topic'))]
    ])
    return div('wide scroll',div('head topic-head',div('lead',act([icon('back'),'全部主题'],()=>ui.go('topic'),'note topic-back'),el('h1','display',titleOf(topic)),para(topic.data.text)),ib('more','主题选项',options)),
      members.length?div('wall',members.map(tile)):actions.empty(),sections.map(chapter))
  }
  const key=Object.hasOwn(categories,ui.args.type)?ui.args.type:'topic'
  const items=store.list(key)
  const create=()=>{
    if(key==='collection')editCollection()
    else if(key==='claim')ui.go('chat')
    else if(key==='answer')createAnswer()
    else editKnowledge(key,null,{},o=>{if(key==='topic')ui.go('topic',{id:o.id})})
  }
  const open=key==='topic'||key==='collection'
  const label=starts[key]
  const records=key==='topic'&&!items.length?store.list('record').filter(o=>!o.local):[]
  const fromRecord=()=>choose('从手记里选',records,o=>editKnowledge('topic',null,{members:[o.id]},topic=>ui.open(topic)))
  return div('wide scroll library-page',div('head',el('h1','display',categories[key]),flex(act([icon('clock'),'时间线'],()=>ui.go('timeline')),key!=='claim'&&ib('plus','添加'+categories[key],create))),
    categoryTabs(key),
    !items.length?firstStep(null,label,create,records.length?act('从手记里选',fromRecord):null):
    key==='wiki'?wikiMap(items):
    open?div('wall',items.map(o=>{
      const cover=(o.data.members||[]).map(id=>store.get(id)?.data.photo).find(Boolean)
      return act([photo(cover),para(summary(o),'title'),note(o.data.text||dateText(o.created))],()=>ui.open(o),'topic-link')
    })):div('library-list',items.map(o=>act([o.author==='bot'&&by(),para(summary(o),'title'),note(dateText(o.created)),o.data.exception&&para('也有例外　'+o.data.exception)],()=>ui.open(o),'library-item'))))
}
function editCollection(o){
  const a=o?.data||{}
  const title=input('集合名称',a.title,'text',{required:true})
  const schema=choices('资料类型',store.list('schema').filter(enabled),a.schemaId,'手动放进集合')
  const color=select('颜色',{dawn:'清晨',noon:'白天',gold:'下午',dusk:'傍晚',night:'夜里'},a.color)
  editForm('集合',[field('名字',title),field('资料类型',schema),field('颜色',color)],async()=>{
    const data={title:title.value,schemaId:schema.value||undefined,color:color.value}
    const result=o?await update(o,data):await store.save('collection',data)
    ui.go('collection',{id:result.id})
  })
  title.focus()
}
function editView(c){
  const title=input('视图名','','text',{required:true}),kind=select('排列方式',kinds,'list')
  const fields=store.get(c.data.schemaId)?.data.fields||[]
  const group=select('分组',{'':'按类型',...Object.fromEntries(fields.map(f=>[f.id,f.label]))})
  editForm('新的视图',[field('名字',title),field('排列方式',kind),field('分组',group)],async()=>{
    const saved=await store.save('view',{title:title.value,kind:kind.value,collectionId:c.id,group:group.value||undefined})
    ui.go('collection',{id:c.id,viewId:saved.id})
  })
}
function element(f,v){
  let n,read
  if(f.type==='media'){
    const p=div('preview',photo(v))
    n=stack(p,flex(soft('选照片',()=>pickPhoto(url=>{v=url;p.replaceChildren(photo(v))})),act('移开',()=>{v=null;p.replaceChildren()})))
    read=()=>v
  }else if(f.type==='boolean'){
    n=select(f.label,{'':'还没填','true':'是','false':'否'},String(v??''))
    read=()=>n.value===''?undefined:n.value==='true'
  }else if(f.type==='ref'){
    n=choices(f.label,store.list(f.target).filter(x=>!x.local),v)
  }else if(f.type==='enum'){
    n=select(f.label,{'':'还没填',...Object.fromEntries(f.options.map(x=>[x,x]))},v)
  }else if(f.type==='date')n=input(f.label,v?.slice(0,10),'date')
  else if(f.type==='number'){
    n=input(f.label,v,'number',{step:'any'})
    read=()=>n.value===''?undefined:n.valueAsNumber
  }else n=input(f.label,v)
  return {node:n,value:read||(()=>n.value||undefined)}
}
function entryField(f,v){
  if(!f.multiple)return element(f,v)
  const fields=[]
  const body=stack()
  function append(initial){
    const x=element(f,initial)
    fields.push(x)
    const line=div('multiple',x.node,ib('x','移开这一项',()=>{line.remove();fields.splice(fields.indexOf(x),1)}))
    body.append(line)
  }
  for(const x of v||[])append(x)
  return {node:stack(body,act('再添一项',()=>append())),value:()=>fields.map(x=>x.value()).filter(x=>x!=null)}
}
export function entry(o,schema=store.get(o?.data.schemaId)){
  if(!enabled(schema)){
    if(o)textVersions(o)
    return
  }
  const data=o?.data||{},title=input('名字',data.title)
  const fields=schema.data.fields.map(f=>({...f,...entryField(f,data.values?.[f.id])}))
  const oldFields=Object.keys(data.values||{}).filter(id=>!fields.some(f=>f.id===id))
  if(oldFields.length){
    const d=dialog(titleOf(o))
    d.append(note('这份资料还在用旧版字段。原来的值都在，转换后再编辑。'))
    const prior=store.history(schema.id).find(x=>x.v===data.schemaVersion)
    for(const f of prior?.data.fields||[])d.append(stack(note(f.label),para(readable(o,f))))
    d.append(flex(soft('查看已有版本',()=>textVersions(o)),act('查看资料类型',()=>ui.go('extensions',{type:'schema'}))))
    return
  }
  function relate(definition){
    const rows=store.list('entry').filter(x=>x.id!==o.id&&(!definition.to||x.data.schemaId===definition.to))
    choose(definition.label||definition.kind,rows,async target=>{
      await store.save('relation',{from:o.id,to:target.id,kind:definition.kind,status:'accepted'})
      d.close()
    })
  }
  const relations=o?store.list('relation').filter(x=>x.data.status!=='rejected'&&[x.data.from,x.data.to].includes(o.id)):[]
  const related=relations.map(x=>{
    const other=store.get(x.data.from===o.id?x.data.to:x.data.from)
    if(!other)return false
    const def=schema.data.relations?.find(f=>f.kind===x.data.kind)
    return flex(act((def?.label||x.data.kind)+'　'+summary(other),()=>{d.close();ui.open(other)}),
      act('移开联系',async()=>{await update(x,{status:'rejected'});d.close()}))
  })
  let cover=data.photo
  const preview=div('preview',photo(cover))
  const d=editForm(schema.data.title,[field('名字',title),related,o&&(schema.data.relations||[]).map(def=>soft('关联　'+(def.label||def.kind),()=>relate(def))),...fields.map(f=>div('field',note(f.label+(f.required?'（必填）':'')),f.node)),preview,
    flex(act('选封面',()=>pickPhoto(url=>{cover=url;preview.replaceChildren(photo(url))})),act('移开封面',()=>{cover=null;preview.replaceChildren()}),
      o&&act('历次修改',()=>textVersions(o)),o&&act('移到回收站',()=>drop(o,d.closePanel)))],async()=>{
    const values={...data.values,...Object.fromEntries(fields.map(f=>[f.id,f.value()]))}
    const changed={schemaId:schema.id,schemaVersion:schema.v,title:title.value,photo:cover,values}
    if(o)await update(o,changed)
    else await store.save('entry',changed)
  })
}
const readable=(o,f)=>{
  const v=value(o,f.id)
  const show=x=>f.type==='ref'?summary(store.get(x)):f.type==='media'?'照片':typeof x==='boolean'?x?'是':'否':String(x??'')
  return (Array.isArray(v)?v:[v]).map(show).join('、')
}
function table(rows,fields){
  return div('table-wrap',el('table','',el('thead','',el('tr','',el('th','','名字'),fields.map(f=>el('th','',f.label)))),el('tbody','',rows.map(o=>el('tr','',el('td','',act(summary(o),()=>ui.open(o),'text-link')),fields.map(f=>el('td','',readable(o,f))))))))
}
function chart(rows,fields,group){
  const metric=fields.find(f=>f.type==='number'&&(!group||group===f.id))||fields.find(f=>f.type==='number')
  const entries=metric?rows.map(o=>[summary(o),Number(value(o,metric.id)||0)]):Object.entries(rows.reduce((m,o)=>{
    const key=String(value(o,group)||types[o.type]);m[key]=(m[key]||0)+1;return m
  },Object.create(null)))
  const max=Math.max(1,...entries.map(([,x])=>Math.abs(x)))
  return stack(note(metric?.label||'条数'),entries.map(([name,x])=>{
    const bar=el('i','bar')
    bar.style.width=Math.abs(x)*100/max+'%'
    return div('bars',name,bar,String(x))
  }))
}
function spatial(rows,kind){
  // Offline equirectangular coordinates. All labels and details stay local.
  const board=div('spatial '+kind)
  const points=new Map()
  rows.forEach((o,i)=>{
    let x,y
    if(kind==='map'){
      const lon=Number(value(o,'longitude')??value(o,'lng')),lat=Number(value(o,'latitude')??value(o,'lat'))
      if(!(Math.abs(lon)<=180&&Math.abs(lat)<=90))return
      x=(lon+180)/3.6;y=(90-lat)/1.8
    }else{
      const angle=i*2*Math.PI/rows.length
      x=50+38*Math.sin(angle);y=50+38*Math.cos(angle)
    }
    points.set(o.id,[x,y])
    const p=act(summary(o),()=>ui.open(o),'marker')
    p.style.left=x+'%';p.style.top=y+'%'
    board.append(p)
  })
  if(kind==='graph'){
    const ns='http://www.w3.org/2000/svg',svg=document.createElementNS(ns,'svg')
    for(const r of store.list('relation')){
      if(!['candidate','accepted'].includes(r.data.status))continue
      const a=points.get(r.data.from),b=points.get(r.data.to)
      if(!a||!b)continue
      const l=document.createElementNS(ns,'line')
      for(const [attr,v] of Object.entries({x1:a[0],y1:a[1],x2:b[0],y2:b[1]}))l.setAttribute(attr,v+'%')
      svg.append(l)
    }
    board.prepend(svg)
  }
  return points.size?stack(board,kind==='map'&&note('经度 −180° 到 180°，纬度从北向南。')):note('没有标出经纬度的资料。')
}
function renderCollection(c,v,rows){
  const schema=store.get(c.data.schemaId)
  const fields=(schema?.data.fields||[]).filter(f=>!v.fields?.length||v.fields.includes(f.id))
  const kind=components.includes(v.kind)?v.kind:'list'
  const date=o=>value(o,v.group)||value(o,'date')||o.data.start||o.created
  const open=o=>act([div('grow',para(summary(o),''),note(when(o.created))),icon('right')],()=>ui.open(o),'nav')
  if(kind==='form'&&enabled(schema))return stack(soft('填写'+summary(schema),()=>entry(null,schema)),rows.map(open))
  if(!rows.length){
    if(enabled(schema))return firstStep('按这份资料的格式填写，新内容会出现在集合里。','填写'+summary(schema),()=>entry(null,schema))
    return memberActions(c,displayable(c)).empty()
  }
  if(kind==='table')return table(rows,fields)
  if(kind==='gallery')return div('films',rows.map(o=>{
    const cover=photo(o.data.photo||value(o,'cover'))
    const caption=o.data.title&&o.data.text?o.data.text:cover?summary(o):fields.map(f=>readable(o,f)).filter(Boolean).join('　')
    return act([cover||div('cover',summary(o)),caption&&para(caption,'line-clamp'),note(dateText(o.created))],()=>ui.open(o),'film')
  }))
  if(kind==='chart')return chart(rows,fields,v.group)
  if(kind==='map'||kind==='graph')return stack(spatial(rows,kind),rows.map(open))
  if(kind==='compare'||kind==='document')return div(kind==='compare'?'pair compare':'paper',rows.map(o=>stack(act(summary(o),()=>ui.open(o),'title'),picture(o.data.photo),para(o.data.text),fields.map(f=>note(f.label+'　'+readable(o,f))))))
  if(kind==='board'||kind==='timeline'||kind==='calendar'){
    const groups=new Map()
    for(const o of rows){
      const when=date(o)
      const key=kind==='board'?String(value(o,v.group)||types[o.type]):Number.isFinite(Date.parse(when))?dateKey(when):'未知'
      if(!groups.has(key))groups.set(key,[])
      groups.get(key).push(o)
    }
    return div('groups '+kind,[...groups.keys()].sort().map(key=>stack(para(key,'sec'),groups.get(key).map(open))))
  }
  return stack(rows.map(o=>div('row',open(o),v.actions?.includes('complete')&&o.type==='action'&&soft(o.data.done?'撤销完成':'完成',()=>update(o,{done:!o.data.done})))))
}
function collection(){
  const c=store.get(ui.args.id)
  if(!enabled(c))return div('wide scroll',firstStep(c?'这个集合已停用，已有资料还在。':'这个集合已移开。',c?'管理集合':'查看全部集合',()=>c?ui.go('extensions',{type:'collection'}):ui.go('topic',{type:'collection'})))
  const views=store.list('view').filter(v=>enabled(v)&&v.data.collectionId===c.id)
  const v=views.find(x=>x.id===ui.args.viewId)||(!ui.args.kind&&views[0])
  const kind=ui.args.kind||'list'
  const tabsList={...Object.fromEntries(views.map(x=>[x.id,titleOf(x)]))}
  for(const k of ['list','gallery','timeline'])if(!views.some(x=>x.data.kind===k))tabsList['kind-'+k]=kinds[k]
  const schema=store.get(c.data.schemaId)
  const rows=store.query(c.id)
  const items=displayable(c)
  const actions=memberActions(c,items)
  const options=()=>menu('集合',[
    enabled(schema)&&['填写'+summary(schema),()=>entry(null,schema)],
    !enabled(schema)&&[actions.label,actions.write],
    items.length&&['管理内容',actions.chooseExisting],
    ['修改集合',()=>editCollection(c)],
    ['新的视图',()=>editView(c)],
    !c.local&&['问 Prism',()=>ui.ask(c)],
    ['历次修改',()=>textVersions(c)]
  ])
  return div('wide scroll',div('head',el('h1','display',titleOf(c)),flex(act((c.author==='bot'?'Prism ':'')+'建立于'+dateText(c.created)+'　查看经过',()=>ui.go('activity',{id:c.id})),ib('more','集合选项',options))),
    tabs(tabsList,v?.id||'kind-'+kind,id=>ui.go('collection',{id:c.id,...(id.startsWith('kind-')?{kind:id.slice(5)}:{viewId:id})})),
    renderCollection(c,v?.data||{kind},rows))
}
export const views={topic,collection}

