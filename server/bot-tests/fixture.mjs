import {randomUUID} from 'node:crypto'
import {database} from '../core/database.mjs'
import {invoke,policy,visible} from '../core/gateway.mjs'
import {createRuntime} from '../bot/runtime.mjs'

export const ask=(input,name,args={})=>input.onTool({name,args,callId:randomUUID()})
export const draft=(input,patch={})=>ask(input,'apply_change',{type:'artifact',data:{title:'样章',kind:'document',text:'有正文的样章',...patch}})
export async function fixture(ctx,handler,options={}){
  const db=await database({sqlite:':memory:'}),{tx}=db
  const turns=[],events=[],forgotten=[],errors=[]
  let now=Date.parse('2026-12-27T08:00:00Z')
  const runner={enabled:true,forget:async id=>forgotten.push(id),turn:async input=>{
    turns.push(input)
    return await handler?.(input,turns.length)??{text:'收到'}
  }}
  const rt=createRuntime({tx,invoke,policy,visible,runner,clock:()=>now,emit:e=>events.push(e),report:e=>errors.push(e),lookDelay:0,...options})
  ctx.after(async()=>{await rt.stop();await db.close();assertNoFailures()})
  function assertNoFailures(){
    if(errors.includes('run_failed'))throw Error(errors.join())
  }
  const put=(type,data,id,author='user',opts={})=>tx(t=>t.put(type,data,id,{author,...opts}))
  const chat=await put('conversation',{title:'隔离空间'})
  const send=(text,extra={})=>tx(t=>rt.accept(t,t.put('message',{zone:'UTC',role:'user',conversationId:chat.id,text,...extra},undefined,{author:'user'})))
  const control=(w,action,text)=>tx(t=>rt.accept(t,{type:'control',data:{workId:w.id,expected:w.v,action,text}}))
  return {db,rt,turns,events,forgotten,errors,chat,tx,put,send,control,now:()=>now,advance:ms=>now+=ms,
    run:async()=>{await rt.tick();await rt.idle();assertNoFailures()},get:id=>tx(t=>t.get(id)),list:type=>tx(t=>t.list(type)),
    log:op=>tx(t=>Array.from(t.entries('log/'),([,e])=>e).filter(e=>e.operation===op))}
}
