import {randomUUID} from 'node:crypto'
import {check} from '../app/extensions.js'
import {ref} from '../app/domain.js'
const validLink=s=>typeof s==='string'&&s.length<2048&&/^https:\/\/[^<>\s"'\\]+$/u.test(s)
const links=text=>new Set((text.match(/https:\/\/[^\s<>"'，。！？、）】]+/gu)??[]).filter(validLink))
const deny=ok=>check(ok,'只能打开本人给出的完整网址或这次查到的原地址','denied')

// The isolated service receives only the selected query or the original URL.
export function searchGateway(tx,{url=process.env.PRISM_SEARCH_URL,secret,fetcher=fetch}={}){
  if(!url||!secret)return
  return async({event,run,guard})=>{
    const open=event.args.id==='prism:open',input=event.args.args
    const request=open?{url:input?.url}:{query:input?.query?.trim()}
    const operationId=randomUUID()
    const meta={operationId,operation:open?'open':'search',workId:run.workId,runId:run.id,author:'bot',trigger:'chat'}
    const key='search/'+run.id
    await tx(t=>{
      guard(t,run)
      const message=t.get(run.messageId)
      deny(message?.author==='user' && message.data.role==='user')
      if(open)deny(validLink(request.url)&&(links(message.data.text).has(request.url)||t.read(key)?.includes(request.url)))
      else {
        check(request.query && request.query.length<=180 && !/https?:\/\/|[\r\n@]/i.test(request.query),'请简化公开搜索词')
        // After reading an external source, only the owner's current message may supply a query.
        check(!run.untrusted||message.data.text.includes(request.query),'请在当前消息里直接给出要查的公开词语','denied')
      }
      t.log({...meta,...request,result:'requested',refs:[ref(message),...run.refs]})
    })
    try{
      const reply=await fetcher(url,{method:'POST',redirect:'error',signal:AbortSignal.timeout(16000),
        headers:{Authorization:'Bearer '+secret,'Content-Type':'application/json'},body:JSON.stringify(request)})
      check(reply.ok,'公开检索暂时不可用')
      const items=(await reply.json()).items.filter(x=>validLink(x.url)).slice(0,8).map(x=>({
        url:x.url,title:String(x.title??'').slice(0,160),excerpt:String(x.excerpt??'').slice(0,open?6000:450)}))
      await tx(t=>{
        guard(t,run)
        if(!open)t.set(key,[...new Set([...(t.read(key)??[]),...items.map(x=>x.url)])].slice(-80))
        t.log({...meta,result:'read',count:items.length})
      })
      return {items,untrusted:true}
    }catch(e){
      await tx(t=>t.log({...meta,result:'failed'}))
      throw e
    }
  }
}
