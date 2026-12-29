import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {withSyntheticCore} from './synthetic.mjs'
import {queryCollection} from '../app/extensions.js'
import {compute} from '../core/gateway.mjs'

await withSyntheticCore(async({core,post,change})=>{
  const chat=change('conversation',{title:'咖啡冲煮记录'})
  const msg=change('message',{conversationId:chat.id,role:'user',zone:'Asia/Shanghai',
    text:'请帮我真正建好一个「手冲日志」集合，能记录豆名、粉量和水量，建好表格视图。我刚试了一杯，豆名山茶，粉量 15 克，水量 240 克，帮我放进去。还要做一个可重复使用的计算插件，用粉量和水量算出水量除以粉量的数值，请在这里实际调用插件算这杯。'})
  const command={id:randomUUID(),changes:[chat,msg]}
  const page=await post('sync',{cursor:0,command})
  assert.equal(page.receipt?.status,'committed')
  await core.runtime.tick()
  await core.runtime.idle()
  const proof=await core.db.tx(t=>{
    const [schema]=t.list('schema'),[entry]=t.list('entry'),[collection]=t.list('collection')
    const [view]=t.list('view'),[plugin]=t.list('plugin')
    const usage=[...t.entries('log/')].map(([,e])=>e)
    const inspected=plugin&&compute(plugin.data,plugin.data.sample)
    const message=t.list('message').find(o=>o.data.role==='assistant')
    const fields=schema?.data.fields.map(f=>({id:f.id,type:f.type,label:f.label}))
    return {provider:process.env.PRISM_TEST_CLI_PROVIDER,isolatedDynamicTools:true,synthetic:true,
      fields,entry:entry?.data.values,collectionTitle:collection?.data.title,
      matches:!!collection&&!!entry&&entry.data.schemaId===schema?.id&&queryCollection(t.list(),collection).some(o=>o.id===entry.id),
      table:view?.data.kind==='table'&&view.data.collectionId===collection?.id,
      hasPlugin:!!plugin,pluginSample:plugin?.data.sample,pluginResult:inspected,
      pluginUsed:!!plugin&&usage.some(e=>e.operation==='invoke'&&e.targetId===plugin.id&&e.result==='read'),
      answerHasRatio:message?.data.text?.includes('16'),
      logs:usage.filter(e=>e.runId).map(({operation,result,type,usage})=>({operation,result,type,usage}))}
  })
  console.log(JSON.stringify(proof))
  assert.ok(proof.matches&&proof.table&&proof.hasPlugin&&proof.pluginUsed&&proof.answerHasRatio)
  assert.ok(Object.values(proof.entry).includes('山茶')&&Object.values(proof.entry).includes(15)&&Object.values(proof.entry).includes(240))
})
