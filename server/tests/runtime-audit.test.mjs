import test from 'node:test'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'

// Use the unmodified 1.2 diagnostic so both releases exercise identical requests.
const report=JSON.parse(execFileSync(process.execPath,[fileURLToPath(new URL('./runtime-audit.mjs',import.meta.url))],{encoding:'utf8'}))

test('改口带回先前提交的回执，旧结果没有发布',()=>{
  for(const key of ['receiptsBeforeAmend','amendedInputReceipts','amendedToolReceipts','workReceipts','savedArtifacts'])assert.equal(report[key],1,key)
  assert.equal(report.staleAssistantResponses,0)
  assert.equal(report.afterAmend,'paused')
})
test('缺失文档与回复不能完成',()=>{
  assert.deepEqual(report.emptyTurn,{status:'paused',receipts:0,replies:0,artifacts:0})
})
test('停用记忆对检索和原件读取同时生效',()=>{
  assert.deepEqual(report.archivedMemory,{listed:false,readable:false})
})
test('助手自己猜测的内容不能独立支撑 Wiki',()=>assert.equal(report.assistantOnlyWiki,'denied'))
test('关系和日程的第二页不重复，跨午夜占用次日',()=>{
  assert.equal(report.overnightOnSecondDay,1)
  for(const key of ['follow_links','get_day_context'])assert.deepEqual(report[key],{available:17,cursor:16,firstPage:16,uniqueAcrossTwoPages:17})
})
test('移入回收站的等待对象不会无限等候',()=>assert.equal(report.afterRemovedWaitTarget100Days,'paused'))
