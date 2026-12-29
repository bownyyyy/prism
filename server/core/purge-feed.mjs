import {createHash} from 'node:crypto'
import {internal} from '../app/workspace.js'

// Deletions must reach a returning device before any later content page.
// The client commits its checkpoint and the local erasures atomically. A
// checkpoint only acknowledges this exact prefix, never a device identity.
const limit=512
export function purgeFeed(db){
  const byKey=new Map(),markers=[],stamps=['']
  const vault=db.rows.get('vault')
  function append(tomb){
    const at=markers.push(tomb)
    const serial=[vault,stamps[at-1],tomb.id,tomb.v,tomb.type,tomb.updated]
    stamps.push(at+'.'+createHash('sha256').update(JSON.stringify(serial)).digest('base64url'))
  }
  function rebuild(){
    markers.length=0
    stamps.length=1
    if(!byKey.size)return
    const rest=new Set(byKey.keys())
    // Current heads load in committed cursor order on both SQL adapters.
    // If storage was restored in a different order, any divergent prefix
    // is replayed. Even a legacy marker without a head must be delivered.
    for(const o of db.heads.values())if(o.purged&&rest.delete('purge/'+o.id))append(byKey.get('purge/'+o.id))
    for(const k of [...rest].sort())append(byKey.get(k))
  }
  for(const [k,o] of db.rows)if(k.startsWith('purge/')&&!internal(o))byKey.set(k,o)
  rebuild()
  function publish(t){
    let reset=false
    for(const k of t.removed)if(k.startsWith('purge/')&&byKey.delete(k))reset=true
    for(const [k,o] of t.changed){
      if(!k.startsWith('purge/'))continue
      if(byKey.has(k))reset=true
      if(internal(o))byKey.delete(k)
      else{
        byKey.set(k,o)
        if(!reset)append(o)
      }
    }
    if(reset)rebuild()
  }
  function page(after){
    if(typeof after!=='string')return {purges:[...byKey.values()]}
    const n=after.length<=64?Number.parseInt(after,10):NaN
    const start=n>0&&n<=markers.length&&stamps[n]===after?n:0
    const end=Math.min(start+limit,markers.length)
    return {purges:markers.slice(start,end),purgeAfter:stamps[end],morePurges:end<markers.length}
  }
  return {publish,page}
}
