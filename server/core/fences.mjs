import {appendFileSync,writeFileSync,readFileSync,existsSync,renameSync} from 'node:fs'
import {createHash,randomUUID} from 'node:crypto'
import {check,isId} from '../app/extensions.js'

const hash=line=>createHash('sha256').update(line+'\n').digest('hex')
const validTime=value=>typeof value==='string'&&Number.isFinite(Date.parse(value))&&new Date(value).toISOString()===value
const vaultId=value=>typeof value==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(value)
const fail='删除记录缺失、截断或损坏，请从独立副本恢复完整记录与最新检查点'
export const restoreLock=file=>file+'.restoring'
export function assertCheckpoint(head) {
  check(head?.version===2 && vaultId(head.vault) && Number.isSafeInteger(head.seq) && head.seq>=0 &&
    typeof head.hash==='string' && /^[a-f0-9]{64}$/.test(head.hash),fail)
}
export function checkpointAt(journal,checkpoint){
  assertCheckpoint(checkpoint)
  check(journal.head.vault===checkpoint.vault,'删除记录与备份属于不同的个人库')
  check(journal.head.seq>=checkpoint.seq && journal.hashes[checkpoint.seq]===checkpoint.hash,
    '删除记录比备份或数据库检查点更旧，或记录已分叉')
}

// The sidecar detects a clean cut at a line boundary. The independent DB and
// authenticated backup checkpoints detect a rollback of both files together.
export function inspectJournal(lines,head){
  assertCheckpoint(head)
  check(typeof lines==='string'&&lines.endsWith('\n'),fail)
  const encoded=lines.slice(0,-1).split('\n')
  check(encoded.length===head.seq+1,fail)
  const hashes=[],records=[]
  for(const [seq,line] of encoded.entries()){
    const row=JSON.parse(line)
    check(row.version===2 && row.vault===head.vault && row.seq===seq && validTime(row.at) &&
      row.prev===(seq===0?null:hashes[seq-1]) && (seq===0?row.id===undefined:isId(row.id)),fail)
    hashes.push(hash(line))
    if(seq)records.push(row)
  }
  check(hashes.at(-1)===head.hash,fail)
  return {lines,head,records,hashes}
}

export function readJournal(file) {
  const head=JSON.parse(readFileSync(file+'.head','utf8'))
  return inspectJournal(readFileSync(file,'utf8'),head)
}
function append(file,vault,id,previous){
  const seq=previous?previous.seq+1:0
  const line=JSON.stringify({version:2,vault,seq,at:new Date().toISOString(),id,prev:previous?.hash??null})
  const head={version:2,vault,seq,hash:hash(line)}
  appendFileSync(file,line+'\n',{flag:previous?'a':'wx',mode:0o640,flush:true})
  const temp=file+'.head.'+randomUUID()
  writeFileSync(temp,JSON.stringify(head)+'\n',{flag:'wx',mode:0o640,flush:true})
  renameSync(temp,file+'.head')
  return head
}
export function replayFences(t,journal) {
  check(journal.head.vault===t.read('vault'),'删除记录属于其他个人库')
  const prior=t.read('fenceHead')
  if(prior)checkpointAt(journal,prior)
  const pending=journal.records.filter(({id})=>!t.read('purge/'+id))
  t.primeErasures?.(pending.map(r=>r.id))
  for(const {id} of pending)if(!t.read('purge/'+id))t.cascade(id)
  t.set('fenceHead',journal.head)
}
export function connectFences(t,file) {
  if(!file)return
  check(!existsSync(restoreLock(file)),'恢复尚未完成，核心服务拒绝启动')
  if(!existsSync(file)){
    check(!t.read('fenceHead')&&!existsSync(file+'.head')&&!t.read('cursor')&&!t.entries('purge/').next().value,fail)
    append(file,t.read('vault'))
  }
  replayFences(t,readJournal(file))
}
export function writeFence(t,id,file=process.env.PRISM_FENCES){
  if(!file)return
  check(!existsSync(restoreLock(file))&&isId(id),fail)
  const journal=readJournal(file)
  const prior=t.read('fenceHead')
  check(prior?.seq===journal.head.seq&&journal.head.vault===t.read('vault'),fail)
  checkpointAt(journal,prior)
  t.set('fenceHead',append(file,journal.head.vault,id,journal.head))
}
