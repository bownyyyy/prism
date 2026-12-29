import {native,call} from './native.js'
import {store} from './store.js'
import {textRange} from './domain.js'

export const ui = {page:'today', args:{}, render(){}, go(){}, open(){}, ask(){}, capture(){}}
export const narrow = matchMedia('(max-width:759px)')
export const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
export const pad = n => String(n).padStart(2,'0')
export const dateKey = t => {
  const d = new Date(t)
  return [d.getFullYear(),pad(d.getMonth()+1),pad(d.getDate())].join('-')
}
export const time = t => t ? [new Date(t).getHours(),new Date(t).getMinutes()].map(pad).join(':') : ''
export const when = t => t ? new Date(t).toLocaleString('zh-CN',{month:'long',day:'numeric',hour:'2-digit',minute:'2-digit'}) : ''
export const dateText = t => t ? new Date(t).toLocaleDateString('zh-CN',{year:'numeric',month:'long',day:'numeric'}) : ''
export const localTime = t => t ? dateKey(t)+'T'+time(t) : ''
export const iso = v => v ? new Date(v).toISOString() : undefined
export const dayPlus = (t,n) => {const d=new Date(t); d.setDate(d.getDate()+n); return d}
export const cn = n => n < 10 ? '〇一二三四五六七八九'[n] : (n<20?'':cn(Math.floor(n/10)))+'十'+(n%10?cn(n%10):'')
export const dateName = d => cn(d.getMonth()+1)+'月'+cn(d.getDate())+'日'
export const ref = o => ({id:o.id,v:o.v})
export const refs = o => o?.refs?.length ? o.refs : (o?.data.refs||[])
export const titleOf = o => String(o?.data.title || o?.data.text?.trim().split('\n',1)[0] || o?.data.files?.[0]?.name || (o?.data.photo?'照片':types[o?.type] || '未命名'))
export const summary = o => textRange(titleOf(o),0,52).text
export const types = {
  record:'手记',action:'事项',direction:'一直想做',stage:'阶段',reminder:'提醒',question:'疑问',answer:'回答',method:'我的办法',
  understanding:'我的理解',experience:'经历',topic:'主题',relation:'联系',wiki:'个人 Wiki',claim:'观察',memory:'协作记忆',soul:'相处方式',
  policy:'使用范围',schema:'资料类型',entry:'资料',collection:'集合',view:'视图',skill:'技能',tool:'工具',plugin:'插件',
  automation:'持续委托',conversation:'话题',message:'消息',work:'交办',artifact:'成果',attachment:'附件'
}
export const extensionTypes = ['schema','collection','view','skill','tool','plugin','automation']
export const enabled = o => !!o && (!o.data.status || o.data.status==='active')
export const related = (o, kind) => store.list('relation').filter(r => ['candidate','accepted'].includes(r.data.status) && (!kind||r.data.kind===kind) && [r.data.from,r.data.to].includes(o.id))
export function resolve(r){
  if(!r) return
  const o=store.get(r.id)
  if(!o || o.deleted) return
  return !r.v || o.v===r.v ? o : store.history(r.id).find(x=>x.v===r.v && !x.deleted)
}
export function excerpt(r){
  const o=resolve(r)
  if(!o) return ''
  return Array.from(o.data.text||titleOf(o)).slice(r.start??0,r.end??undefined).join('')
}

// All model and user output enters the DOM as text. No HTML, JS or styles from definitions.
export function el(tag,props,...children){
  const n=document.createElement(tag)
  if(typeof props==='string') n.className=props
  else for(const [k,v] of Object.entries(props||{})){
    if(v==null || v===false) continue
    if(k.startsWith('on')) n.addEventListener(k.slice(2),v)
    else if(k==='class') n.className=v
    else if(k==='value') n.value=v
    else n.setAttribute(k,v===true?'':String(v))
  }
  n.append(...children.flat(Infinity).filter(x=>x!=null && x!==false))
  return n
}
export const div = (cls,...items) => el('div',cls,...items)
export const para = (s,cls='own') => el('p',cls,s)
export const note = s => para(s,'note')
export const flex = (...items) => div('flex',...items)
export const stack = (...items) => div('stack',...items)
export function icon(name){
  const ns='http://www.w3.org/2000/svg', svg=document.createElementNS(ns,'svg'), use=document.createElementNS(ns,'use')
  svg.setAttribute('class',name==='prism'?'prism':'i')
  svg.setAttribute('aria-hidden','true')
  use.setAttribute('href','#'+name)
  svg.append(use)
  return svg
}
export const by = (label='Prism') => div('by',icon('prism'),label)
let toastTimer
export function toast(message,timeout=4500){
  const box=document.getElementById('notice')
  ;(document.querySelector('dialog[open]:last-of-type')||document.body).append(box)
  box.hidden=false
  box.textContent=String(message)
  clearTimeout(toastTimer)
  toastTimer=setTimeout(()=>{box.hidden=true},timeout)
}
export function fail(error){
  toast(error?.message || '没能完成这一步，请再试一次。',7000)
}
export function act(label,fn,cls='btn plain',attrs={}){
  const b=el('button',{type:'button',class:cls,...attrs},label)
  let busy=false
  b.addEventListener('click',async e=>{
    if(busy)return
    busy=true
    try{await fn(e,b)}
    catch(err){fail(err)}
    finally{busy=false}
  })
  return b
}
export const ib=(name,label,fn,cls='icon-btn')=>act(icon(name),fn,cls,{'aria-label':label,title:label})
export const soft=(s,fn)=>act(s,fn,'btn soft')
export const main=(s,fn)=>act(s,fn,'btn main')
export const input=(label,value='',type='text',attrs={})=>el('input',{type,'aria-label':label,placeholder:label,value:value??'',...attrs})
export const area=(label,value='',attrs={})=>el('textarea',{'aria-label':label,placeholder:label,value:value??'',rows:4,...attrs})
export const field=(label,node)=>el('label','field',el('span','note',label),node)
export const check=(label,checked=false)=>el('label','check',el('input',{type:'checkbox',checked}),label)
export const selected=box=>box.querySelector('input').checked
export function select(label,options,value){
  const select=el('select',{'aria-label':label},Object.entries(options).map(([k,v])=>el('option',{value:k},v)))
  if(value!=null)select.value=value
  return select
}
export const choices=(label,list,value,none='不选')=>select(label,{'':none,...Object.fromEntries(list.map(o=>[o.id,summary(o)]))},value)
export function tabs(options,current,change){
  return div({class:'tabs',role:'tablist'},Object.entries(options).map(([id,label])=>act(label,()=>change(id),'',{'aria-selected':String(id===current),role:'tab'})))
}
export function dialog(title='',cls=''){
  const d=el('dialog',{class:cls,'aria-label':title||'详情'})
  d.closePanel=()=>{if(d.open)d.close()}
  d.addEventListener('close',()=>{
    const n=d.querySelector('#notice')
    if(n)document.body.append(n)
    d.inert=true
    d.setAttribute('aria-hidden','true')
    d.cleanup?.()
    // Let the native top layer handle focus immediately. Retire the inert surface
    // after the opacity transition, including cancellation and reduced motion.
    const fading=d.getAnimations?.().find(a=>a.transitionProperty==='opacity')
    if(fading)fading.finished.then(()=>d.remove(),()=>d.remove())
    else d.remove()
  })
  d.addEventListener('click',e=>{
    if(e.target!==d)return
    const r=d.getBoundingClientRect()
    if(e.clientX<r.left || e.clientX>r.right || e.clientY<r.top || e.clientY>r.bottom)d.close()
  })
  if(title)d.append(div('dialog-head',el('h2','title',title),ib('x','收起',d.closePanel)))
  document.body.append(d)
  d.showModal()
  return d
}
export function menu(title,entries){
  const d=dialog(title,'menu')
  d.append(...entries.filter(Boolean).map(([label,fn,cls])=>act(label,()=>{d.close();return fn()},'nav '+(cls||''))))
  return d
}
export function confirm(title,body,label,fn){
  const d=dialog(title)
  d.append(para(body),flex(soft('先放着',d.closePanel),main(label,async()=>{await fn();d.close()})))
}
export function editForm(title,fields,fn,label='留下'){
  const d=dialog(title)
  const f=el('form','stack',fields,el('button',{class:'btn main',type:'submit'},label))
  let busy=false
  f.addEventListener('submit',async e=>{
    e.preventDefault()
    if(busy)return
    busy=true
    try{await fn(); d.close()}
    catch(err){fail(err)}
    finally{busy=false}
  })
  d.append(f)
  return d
}
export function choose(title,list,fn,active=[]){
  const d=dialog(title), q=input('查找', '', 'search'), box=stack()
  d.append(field('查找',q),box)
  function redraw(){
    const items=list.filter(o=>matches(o,q.value))
    box.replaceChildren(...items.map(o=>act([div('grow',summary(o),note(types[o.type]+'　'+dateText(o.created))),active.includes(o.id)&&icon('check')],async()=>{await fn(o);d.close()},'nav')))
    if(!items.length)box.append(note('没有找到。'))
  }
  q.oninput=redraw
  redraw()
  q.focus()
}
export function matches(o,word){
  return [o.data.text,o.data.title,o.data.source,...(o.data.files||[]).map(f=>f.name)].join(' ').normalize('NFKC').toLowerCase().includes(word.trim().normalize('NFKC').toLowerCase())
}
export async function update(o,changes){
  return store.save(o.type,{...o.data,...changes},o.id,{expected:o.v,local:o.local,refs:o.refs})
}
export function drop(o,after){
  confirm('移到回收站？','可以在活动里撤销。','移到回收站',async()=>{await store.remove(o.id);after?.()})
}
export function sources(o){
  return refs(o).map(r=>resolve(r)&&act([note(dateText(resolve(r).created)),para(excerpt(r).slice(0,180),'quote')],()=>ui.open(resolve(r)),'src')).filter(Boolean)
}
export function textVersions(o){
  const d=dialog('历次修改')
  for(const x of store.history(o.id)){
    d.append(el('details','details',el('summary','',when(x.updated)+'　'+(x.author==='bot'?'Prism':'本人')+'　版本 '+x.v),description(x),x.v!==o.v&&extensionTypes.includes(o.type)&&soft('退回这一版',async()=>{await store.rollback(o.id,x.v);d.close()})))
  }
}
export function description(o){
  if(!o || o.deleted) return note('已移除')
  const text=JSON.stringify(o.data,(_,v)=>typeof v==='string'&&v.startsWith('data:')?'（附件）':v,2)
  return el('pre','payload',text)
}
export function photo(url,alt='照片'){
  if(typeof url!=='string'||!/^data:image\/(jpeg|png|gif|webp|avif);base64,/i.test(url))return null
  return el('img',{class:'photo',src:url,alt,loading:'lazy',decoding:'async'})
}
export function enlarge(url){
  const img=photo(url)
  if(!img)return
  const d=dialog('照片','zoom')
  d.append(img)
}
export function picture(url){
  const img=photo(url)
  return img && act(img,()=>enlarge(url),'picture',{'aria-label':'查看照片'})
}
export function pickFile(fn,accept=''){
  const file=el('input',{type:'file',accept})
  file.onchange=async()=>{
    if(!file.files.length)return
    try{
      const f=file.files[0]
      if(f.size>8*1024*1024)throw Error('这个文件大于 8 MB，请选小一点的文件。')
      const url=await new Promise((ok,no)=>{
        const r=new FileReader()
        r.onload=()=>ok(r.result)
        r.onerror=()=>no(Error('没读到文件，原件还在。'))
        r.readAsDataURL(f)
      })
      await fn(url,f.name)
    }catch(err){fail(err)}
  }
  file.click()
}
export const pickPhoto=fn=>pickFile(async url=>{
  if(!photo(url)) throw Error('这张照片暂时打不开，请选 JPG、PNG、GIF、WebP 或 AVIF。')
  await fn(url)
},'image/jpeg,image/png,image/gif,image/webp,image/avif')

export function attachments(data){
  return (data.files||[]).map(file=>{
    if(!/^data:[a-zA-Z0-9./+_-]*;base64,/.test(file.url))return note(file.name)
    return act([icon('clip'),String(file.name)],()=>{
      if(native)return call('saveFile',{name:file.name||'附件',data:file.url})
      const link=el('a',{href:file.url,download:file.name||'附件'})
      link.click()
    },'btn soft')
  })
}
export function download(name,data){
  const blob=new Blob([JSON.stringify(data,null,2)],{type:'application/json'})
  if(native)return new Promise((ok,no)=>{
    const reader=new FileReader()
    reader.onload=()=>call('saveFile',{name,data:reader.result}).then(ok,no)
    reader.onerror=()=>no(reader.error)
    reader.readAsDataURL(blob)
  })
  const url=URL.createObjectURL(blob)
  el('a',{href:url,download:name}).click()
  setTimeout(()=>URL.revokeObjectURL(url),60000)
}

