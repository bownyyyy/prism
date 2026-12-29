// ISO arithmetic is done on local calendar fields. Convert each selected
// occurrence back to an instant so that clock changes do not shift the slot.
const day=86400000
const formatters=new Map()
export const windowMs=300000
function wall(ms,zone){
  if(!formatters.has(zone)){
    if(formatters.size>=64)formatters.clear()
    formatters.set(zone,new Intl.DateTimeFormat('en-US',{timeZone:zone,hourCycle:'h23',year:'numeric',
      month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',fractionalSecondDigits:3}))
  }
  const p=Object.fromEntries(formatters.get(zone).formatToParts(ms).map(({type,value})=>[type,value]))
  return Date.UTC(+p.year,p.month-1,+p.day,+p.hour,+p.minute,+p.second,+p.fractionalSecond)
}
function instant(local,zone){
  const offsets=new Set([-day,0,day].map(delta=>wall(local+delta,zone)-local-delta))
  // A repeated hour has a single logical occurrence, at the first instant.
  return [...offsets].map(offset=>local-offset).filter(at=>wall(at,zone)===local).sort((a,b)=>a-b)[0]
}
export function latestWindow(d,now){
  const at=Date.parse(d.at)
  if(!d.enabled||!(now>=at))return
  if(!d.repeat||d.repeat==='once')return {key:d.at,due:at}
  const zone=d.zone??'UTC',start=wall(at,zone),current=wall(now,zone)
  const step=d.repeat==='weekly'?day*7:day
  const days=Math.floor(current/day)-Math.floor(start/day)
  let timestamp=start+Math.floor(days*day/step)*step
  for(let i=0;i<2&&timestamp>=start;i++,timestamp-=step){
    const key=new Date(timestamp).toISOString().slice(0,10)
    const due=timestamp===start?at:instant(timestamp,zone)
    if(due===undefined&&current>=timestamp)return {key,reason:'skipped_local_time'}
    if(due<=now)return {key,due}
  }
}
export function occurrence(d,now){
  if(d.expiresAt&&Date.parse(d.expiresAt)<=now)return null
  const window=latestWindow(d,now)
  return window&&now-window.due<windowMs?window.key:null
}
