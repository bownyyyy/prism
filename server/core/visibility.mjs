import {allowed as domainAllowed,pairKey,fragment,references} from '../app/domain.js'
import {internal} from '../app/workspace.js'
import {extensions} from '../app/extensions.js'

// The owner can inspect inactive material. The assistant must not see it,
// including through dynamic reference fields or the ancestry of a summary.
function usable(t,o){
  if(!o)return false
  const d=o.data
  if(o.type==='record'&&d.archived===true)return false
  if(o.type==='artifact'&&d.kind==='note_proposal'&&d.status==='dismissed')return false
  if(o.type==='memory'&&(![undefined,'active','topic'].includes(d.status)||d.enabled===false))return false
  if(['claim','wiki'].includes(o.type)&&(['rejected','archived','disabled','revoked'].includes(d.status)||d.enabled===false))return false
  if(o.type==='relation'&&(['rejected','archived','disabled','revoked'].includes(d.status)||
    t.read('reject/'+pairKey(d.from,d.to))))return false
  if(o.author==='bot'&&['claim','wiki','memory','artifact'].includes(o.type)){
    const refs=d.refs??o.refs??[]
    if(refs.length>1&&rejected(t,refs))return false
    // Re-evaluate old bot-created knowledge without overwriting owner history.
    // Legacy working preferences without evidence are not factual claims.
    if(o.type!=='artifact'&&(refs.length||o.type!=='memory')&&!refs.some(r=>independent(t,r)))return false
  }
  return true
}
export function rejected(t,refs){
  const ids=[...new Set(refs.map(r=>r.id))]
  if(ids.length>128){
    const set=new Set(ids)
    for(const [k] of t.entries('reject/')){
      const [a,b]=JSON.parse(k.slice(7))
      if(set.has(a)&&set.has(b))return true
    }
    return false
  }
  for(let i=0;i<ids.length;i++)for(let j=0;j<i;j++){
    if(t.read('reject/'+pairKey(ids[i],ids[j])))return true
  }
  return false
}

export function allowed(t,o,purpose='chat',write=false){
  if(!usable(t,o))return false
  return domainAllowed(filtered(t),o,purpose,write)
}
function filtered(t){
  // Reuse the domain's recursive policy check. The filtered lookup is also
  // used for nested references, while collections still filter per member.
  return {get:id=>{
    const member=t.get(id)
    if(usable(t,member))return member
  },read:key=>t.read(key),referenceFields:t.referenceFields}
}

// Only for a single synchronous read pass. All revisions are immutable and
// all roots must use the same purpose. A failed traversal can leave rejected
// ancestors in the cycle detector, so discard that set before the next root.
export function reader(t,purpose,visible=allowed){
  if(visible!==allowed)return o=>!!o&&visible(t,o,purpose)
  const scope=filtered(t)
  let verified=new Set()
  let size=t.changed?.size,removed=t.removed?.size
  return o=>{
    if(!o)return false
    if(size!==t.changed?.size||removed!==t.removed?.size){
      verified=new Set()
      size=t.changed?.size
      removed=t.removed?.size
    }
    if(t.get(o.id)!==o)return allowed(t,o,purpose)
    if(verified.has(o.id))return true
    if(!usable(t,o))return false
    if(domainAllowed(scope,o,purpose,false,verified))return true
    verified=new Set()
    return false
  }
}

// The exact same scope is used to select vectors before an asynchronous
// scan and to revalidate the result set inside the final tool transaction.
export function records(t,purpose='chat'){
  const compute=()=>t.list('record').filter(reader(t,purpose))
  return t.recordSnapshot?t.recordSnapshot(purpose,compute):compute()
}
export function memoryScope(t,run,type){
  // Skip chat history before traversing its potentially long reference chains.
  return searchScope(t,run,type,o=>{
    if(extensions.includes(o.type))return false
    if(type)return true
    if(['message','conversation','work'].includes(o.type))return false
    return o.type!=='artifact'||o.data.kind!=='note_proposal'||o.data.status==='adopted'
  })
}
export function searchScope(t,run,type,include){
  const focus=run.kind==='look'&&t.get(run.workId)?.data.sourceId
  const excluded=id=>id&&id!==focus&&t.read('reject/'+pairKey(focus,id))
  const purpose=run.kind==='chat'?'chat':'background'
  if(type==='record'&&!focus)return records(t,purpose).filter(o=>o.id!==run.workId)
  const see=reader(t,purpose)
  return t.list(type).filter(o=>o.id!==run.workId&&!internal(o)&&(!include||include(o))&&see(o)&&
    (!focus||!excluded(o.id)&&!references(o,{includeMembers:o.type!=='collection'}).some(r=>excluded(r.id))))
}

export function externalMaterial(o){
  const d=o.data
  return !!(o.type==='attachment'||d.quote||d.source||d.imported||d.untrusted||
    ['quote','ai_saved'].includes(d.origin)||d.originalAuthor&&d.originalAuthor!=='user'||
    d.photo||d.photos?.length||d.files?.length||d.attachments?.length)
}

export function original(o){
  if(o?.author!=='user')return false
  const d=o.data
  if(d.quote||d.source||d.imported||d.hypothetical||d.sample||d.untrusted||['quote','ai_saved'].includes(d.origin)||
    d.originalAuthor&&d.originalAuthor!=='user')return false
  if(/^\s*(?:假设|假如|例如|举例|转述|试写|代写|示例|以下是引文|“[^”]*”\s*$|「[^」]*」\s*$)/u.test(d.text??''))return false
  return o.type==='message'?d.role==='user'&&!!d.text?.trim():
    ['record','question','answer','understanding','method','direction','stage','entry','experience'].includes(o.type)
}

export function independent(t,r){
  const o=t.get(r.id)
  if(!original(o)||o.v!==r.v)return false
  if(o.v>1){
    if(t.inheritsBotText){if(t.inheritsBotText(o))return false}
    else{
      const inherited=t.read('rev/'+o.id+'/'+(o.v-1))
      if(inherited?.author==='bot'&&inherited.data.text===o.data.text)return false
    }
  }
  if(r.start!=null||r.end!=null){
    try{return !!fragment(o.data.text,r).trim()}catch{return false}
  }
  return !!(o.data.text?.trim()||!o.data.text&&(o.data.title||o.data.values||o.data.photo||o.data.photos?.length))
}
