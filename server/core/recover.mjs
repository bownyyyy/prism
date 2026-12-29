import {database} from './database.mjs'
import {replayFences,readJournal} from './fences.mjs'
import {update} from '../bot/work.mjs'
const db=await database()
try {
  await db.tx(t=>{
    replayFences(t,readJournal(process.env.PRISM_FENCES))
    for(const prefix of ['token/','device/','invite/'])for(const [k] of t.entries(prefix))t.drop(k)
    for(const w of t.list('work'))if(!['completed','cancelled','reconciling'].includes(w.data.status))
      update(t,w,{status:'paused',runId:null,reason:'恢复后请重新核对'})
    t.purgePrivate()
    for(const a of t.list('automation'))if(a.data.enabled)t.put(a.type,{...a.data,enabled:false},a.id)
    for(const r of t.list('reminder'))if(['pending','scheduled','cancelling'].includes(r.data.status))
      t.put(r.type,{...r.data,status:'unknown'},r.id)
    const current=t.get('policy')?.data??{}
    const rules=[...(current.rules??[]).filter(r=>!r.recovery),{mode:'denied',recovery:true}]
    t.put('policy',{...current,rules,background:false},'policy',{author:'system'})
    t.set('generation',(t.read('generation')??1)+1)
    t.log({operation:'restore',author:'system'})
  })
}finally{await db.close()}
