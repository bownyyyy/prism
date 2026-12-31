// Isolated real prism-core. Both parties use the normal HTTP protocol and
// storage. Only initial model outputs and the later question are fixtures.
import {createInterface} from 'node:readline'
import {channel} from 'node:diagnostics_channel'

for (const k of Object.keys(process.env)) {
  if (/^(PRISM_|OPENAI_|CODEX_|PG)/.test(k)) delete process.env[k]
}
const {start}=await import('../../../server/core/service.mjs')
const write=value=>process.stdout.write(JSON.stringify(value)+'\n')
const changes=[]
let leaked=false
channel('http.server.request.start').subscribe(({request})=>{
  const parts=[]
  request.on('data',p=>parts.push(p))
  request.on('end',()=>{
    const raw=Buffer.concat(parts).toString('utf8')
    leaked ||= raw.includes('DRAFT_CANARY')
    for (const change of JSON.parse(raw || '{}').command?.changes ?? []) {
      changes.push({type:change.type,expected:change.expected,action:change.data?.action,
        version:change.data?.expected,compensates:change.compensates})
    }
  })
})
const runner={enabled:false,health:async()=>true,forget:async()=>{}}
const service=await start({sqlite:':memory:',host:'127.0.0.1',port:0,runner,
  runtimeOptions:{intervalMs:60000,lookDelay:86400000,backgroundMs:86400000,tidy:false}})
await service.db.tx(t=>{
  t.put('conversation',{title:'隔离任务'},'thread')
  t.put('message',{role:'user',conversationId:'thread',text:'准备一份分享稿'},'origin',{author:'user'})
  const data={conversationId:'thread',kind:'chat',goal:'准备分享稿',messageId:'origin',originMessageId:'origin'}
  t.put('work',{...data,status:'running'},'race',{workId:'race'})
  t.put('work',{...data,status:'waiting',question:'分享需要几分钟？'},'race',{workId:'race',expected:1})
  t.put('work',{...data,status:'waiting',question:'是否继续整理？'},'concurrent',{workId:'concurrent'})
  t.put('work',{...data,status:'completed',goal:'整理两篇记录'},'batch',{workId:'batch'})
  for (const id of ['one','two']) {
    t.put('record',{title:'记录'+id,text:'起初保存的原话'},id,{author:'user'})
    t.put('record',{title:'记录'+id,text:'整理后',added:'新增字段'},id,
      {author:'bot',expected:1,workId:'batch',operationId:'op-'+id})
  }
  t.put('record',{title:'关联原文',text:'当时的原话'},'note',{author:'user'})
  t.put('memory',{text:'请注明原文',status:'active',refs:[{id:'note',v:1}]},'preference',{author:'bot'})
  t.put('question',{title:'之前的问题',text:'后来呢？'},'root',{author:'user'})
  for (const id of ['media-edit', 'media-text']) {
    const prior={title:'原始标题',text:'原文',just:false,
      files:[{name:'原文.txt',url:'data:text/plain;base64,YWJj'}]}
    t.put('record',prior,id,{author:'user'})
    t.put('record',{...prior,text:'新版',
      ...(id==='media-edit'?{title:'标题改动',added:'新增标记',
        files:[{name:'新版.txt',url:'data:text/plain;base64,ZGVm'}]}:{})},id,
      {author:'bot',expected:1,operationId:'op-'+id})
  }
})
write({origin:service.origin,code:(await service.invite()).code})
const commands=createInterface({input:process.stdin,crlfDelay:Infinity})
try{
  for await(const line of commands){
    if(line==='close')break
    if(line==='update'){
      await service.db.tx(t=>{
        const w=t.get('race')
        t.put('work',{...w.data,question:'想留几分钟提问？'},w.id,{expected:w.v,workId:w.id})
      })
      write({ok:true})
    }else if(line==='report'){
      const report=await service.db.tx(t=>({
        replies:t.list('message').filter(m=>m.data.mode==='reply').length,
        one:t.get('one')?.data,two:t.get('two')?.data,
        undone:[...t.entries('log/')].filter(([,a])=>a.compensates).map(([,a])=>a.compensates),
        rejected:t.list('relation').filter(o=>o.data.status==='rejected').length,
      }))
      write({changes,leaked,...report})
    }else throw Error('Unexpected fixture command')
  }
} finally{
  commands.close()
  await service.close()
}
