import {store} from './store.js'
import {ui,narrow,types,summary,refs,el,div,para,note,icon,act,soft,flex,input,matches,dateText} from './ui.js'

// Project only explicit links between visible objects. No guess from keywords or proximity.
const kinds={related_to:'相关',references:'引用',answers:'回答',supports:'支持',contradicts:'反例',
  inspired_by:'启发',part_of:'包含',continues:'延续',supersedes:'修订',contributes_to:'帮助'}
const typesOnMap=new Set(['record','wiki','question','answer','understanding','experience','method','topic','claim','entry','message','artifact','action','direction'])
function index(){
  const all=store.list()
  const objects=new Map(all.filter(o=>typesOnMap.has(o.type)).map(o=>[o.id,o]))
  const links=new Map()
  function link(a,b,label,inverse=label){
    if(a===b||!objects.has(a)||!objects.has(b))return
    for(const [x,y,s] of [[a,b,label],[b,a,inverse]]){
      if(!links.has(x))links.set(x,new Map())
      links.get(x).set(y,s)
    }
  }
  for(const [id,o] of objects){
    for(const ref of refs(o)){
      if(!ref.v||objects.get(ref.id)?.v===ref.v)link(id,ref.id,'来源','引用此页')
    }
    if(o.type==='topic')for(const member of o.data.members||[])link(id,member,'包含','所属主题')
    if(o.data.topicId)link(id,o.data.topicId,'所属主题','收录')
    if(o.data.questionId)link(id,o.data.questionId,'对应问题','回答')
  }
  for(const {type,data} of all)if(type==='relation'&&data.status==='accepted'){
    const label=kinds[data.kind]||'关联'
    link(data.from,data.to,label,data.kind==='related_to'?label:'被'+label)
  }
  return {objects,links}
}

function svgEdge(x,y,a,b){
  const line=document.createElementNS('http://www.w3.org/2000/svg','line')
  for(const [k,v] of Object.entries({x1:x,y1:y,x2:a,y2:b}))line.setAttribute(k,v+'%')
  return line
}
export function wikiMap(items){
  const {objects,links}=index()
  const {args}=ui
  const count=o=>links.get(o.id)?.size||0
  const root=items.reduce((a,b)=>count(a)>=count(b)?a:b)
  const box=div('wiki-browser')
  const search=input('搜索 Wiki',args.filter,'search')
  const view=div('wiki-view')
  const compact=narrow.matches||document.documentElement.dataset.large==='true'
  const limit=compact?4:6
  const hasGraph=!!count(root)
  const toggle=act('',()=>{
    args.list=!args.list
    args.filter=search.value=''
    draw()
  },'btn soft')
  const show=(o)=>{
    if(!count(o)){ui.open(o);return}
    args.focus=o.id
    args.list=false
    args.offset=0
    args.filter=search.value=''
    draw()
    view.querySelector('.map-focus')?.focus({preventScroll:true})
  }
  search.oninput=()=>{args.filter=search.value;args.list=!!search.value;draw()}
  function draw(){
    const selected=objects.get(args.focus)
    const focus=selected&&count(selected)?selected:root
    const list=args.list||!hasGraph
    toggle.hidden=!hasGraph
    toggle.textContent=list?'关系图':'全部页面'
    view.replaceChildren()
    if(list){
      const results=items.filter(o=>matches(o,search.value))
      if(!results.length)view.append(note('未找到相关页面。'))
      const rows=div('library-list')
      let offset=0
      const more=soft('加载更多',next)
      function next(){
        for(const o of results.slice(offset,offset+30)){
          rows.append(act([para(summary(o),'title'),note(dateText(o.created)+' · '+count(o)+' 个联系'),
            o.data.exception&&para('例外　'+o.data.exception)],()=>show(o),'library-item'))
        }
        offset+=30
        more.hidden=offset>=results.length
      }
      next()
      view.append(rows,more)
      return
    }
    const neighbors=[...links.get(focus.id)]
    const offset=args.offset<neighbors.length?args.offset:0
    const visible=neighbors.slice(offset,offset+limit)
    const positions=compact?[[50,14],[50,86],[16,50],[84,50]]:
      [[22,16],[78,84],[78,16],[22,84],[16,50],[84,50]]
    const svg=document.createElementNS('http://www.w3.org/2000/svg','svg')
    svg.setAttribute('aria-hidden','true')
    const map=div({class:'wiki-map'+(compact?' compact':''),role:'group','aria-label':'关系图'},svg)
    function node(o,label,x,y,center){
      const name=summary(o)
      const b=act([note(label+' · '+types[o.type]),el('span','',name)],()=>center?ui.open(o):show(o),
        'map-node '+(center?'map-focus':o.type==='record'?'map-source':'map-related'),{
          title:name,'aria-label':(center?'打开':'聚焦')+' '+name+'，'+label
        })
      b.style.left=x+'%'
      b.style.top=y+'%'
      map.append(b)
    }
    node(focus,focus.author==='bot'?'Prism':'本人',50,50,true)
    visible.forEach(([id,label],i)=>{
      const [x,y]=positions[i]
      for(let j=0;j<i;j++)if(links.get(id)?.has(visible[j][0])){
        const edge=svgEdge(x,y,...positions[j])
        edge.setAttribute('stroke-dasharray','4 5')
        edge.setAttribute('opacity','.58')
        svg.append(edge)
      }
      svg.append(svgEdge(50,50,x,y))
      node(objects.get(id),label,x,y,false)
    })
    const move=n=>{args.offset=offset+n;draw()}
    const controls=flex(focus.id!==root.id&&act('返回中心',()=>show(root)),
      neighbors.length>limit&&[act('上一组',()=>move(-limit),'btn plain',{disabled:offset===0}),
        note((offset+1)+'–'+(offset+visible.length)+' / '+neighbors.length),
        act('下一组',()=>move(limit),'btn plain',{disabled:offset+limit>=neighbors.length})])
    const detail=div('wiki-detail',div('split',para(summary(focus),'title'),soft('打开原文',()=>ui.open(focus))),
      focus.data.title&&focus.data.text&&para(focus.data.text,'own line-clamp'),
      focus.data.exception&&para('例外　'+focus.data.exception))
    view.append(map,controls,detail)
  }
  box.append(div('wiki-search',div('find',icon('search'),search),toggle),view)
  draw()
  return box
}
