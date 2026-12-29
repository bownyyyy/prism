// Derived, process-local indexes. Mutations are published only after COMMIT.
// During a transaction, overlay changed heads before exposing a projection.
const pending=o=>o.type==='work'&&(['queued','running','waiting','reconciling'].includes(o.data.status)||
  o.data.automationId&&o.data.status==='paused')
const occurrence=o=>o.data.occurrence&&JSON.stringify([o.data.automationId??o.data.kind,o.data.occurrence])
const open=o=>o.type==='work'&&['waiting','paused','failed','reconciling'].includes(o.data.status)
const messages=o=>[o.data.messageId,o.data.resumeFrom?.priorMessageId].filter(Boolean)
const later=(current,w)=>!current||(w.data.sequence??0)>(current.data.sequence??0)?w:current
export function projections(workspace){
  const types=new Map(),active=new Set(),periods=new Map()
  const unfinished=new Set(),byMessage=new Map(),lastChat=new Map()
  function publish(o,old){
    if(old?.type==='work'){
      active.delete(old.id)
      unfinished.delete(old.id)
      for(const id of messages(old))if(byMessage.get(id)===old.id)byMessage.delete(id)
      if(o.deleted&&lastChat.get(old.data.conversationId)?.id===old.id)lastChat.delete(old.data.conversationId)
      const slot=occurrence(old)
      if(slot&&periods.get(slot)===old.id)periods.delete(slot)
    }
    if(o.deleted){types.get(o.type)?.delete(o.id);return}
    if(!types.has(o.type))types.set(o.type,new Set())
    types.get(o.type).add(o.id)
    if(o.type==='work'){
      if(pending(o))active.add(o.id)
      if(open(o))unfinished.add(o.id)
      if(o.data.kind==='chat'){
        for(const id of messages(o))byMessage.set(id,o.id)
        const chat=o.data.conversationId,tail=lastChat.get(chat)
        if(!old||tail)lastChat.set(chat,tail?.id===o.id?o:later(tail,o))
      }
      const slot=occurrence(o)
      if(slot)periods.set(slot,o.id)
    }
  }
  for(const o of workspace.heads.values())publish(o)
  function attach(t){
    const all=t.list
    function overlay(ids,test){
      const items=[]
      for(const id of ids??[])if(!t.heads.has(id))items.push(workspace.heads.get(id))
      for(const o of t.heads.values())if(!o.deleted&&test(o))items.push(o)
      return items
    }
    t.list=type=>type?overlay(types.get(type),o=>o.type===type):all()
    t.activeWorks=()=>overlay(active,pending)
    t.unfinished=()=>overlay(unfinished,open)
    t.workForMessage=id=>{
      const key=byMessage.get(id)
      if(key&&!t.heads.has(key))return t.get(key)
      for(const o of t.heads.values())if(o.type==='work'&&!o.deleted&&messages(o).includes(id))return o
    }
    t.chatTail=id=>{
      const stored=lastChat.get(id)
      let result=stored&&t.get(stored.id)
      const candidates=result?t.heads.values():t.list('work')
      for(const o of candidates)if(!o.deleted&&o.type==='work'&&o.data.kind==='chat'&&o.data.conversationId===id)
        result=later(result,o)
      return result
    }
    t.hasOccurrence=(scope,key)=>{
      const slot=JSON.stringify([scope,key]),id=periods.get(slot)
      if(id&&!t.heads.has(id))return true
      for(const o of t.heads.values())if(o.type==='work'&&!o.deleted&&occurrence(o)===slot)return true
      return false
    }
  }
  return {attach,publish}
}
