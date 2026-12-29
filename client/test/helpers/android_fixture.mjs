// Independent primitive and SQLite driver for the Vault.java binary fixture.
// Only synthetic data and temporary keys are exchanged with the test over pipes.
import {DatabaseSync} from 'node:sqlite'
import {createCipheriv,createHash,randomBytes} from 'node:crypto'
import {readFileSync} from 'node:fs'

const {path,entries,mode,wrapping}=JSON.parse(readFileSync(0,'utf8'))
const db=new DatabaseSync(path)
db.exec('CREATE TABLE kv(scope TEXT NOT NULL,k TEXT NOT NULL,i INTEGER NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(scope,k,i))')
const put=db.prepare('INSERT INTO kv VALUES(?,?,?,?)')
const key=randomBytes(32)
function encrypt(raw,purpose,bytes){
  const nonce=randomBytes(12)
  const cipher=createCipheriv('aes-256-gcm',raw,nonce)
  cipher.setAAD(Buffer.from(purpose,'utf8'))
  return Buffer.concat([nonce,cipher.update(bytes),cipher.final(),cipher.getAuthTag()])
}
let largest=0
for(const [scope,id,value] of entries){
  const k=createHash('sha256').update(scope+'/'+id).digest('base64')
  const bad=scope==='native' && id==='local/private'
  const row=JSON.stringify([bad&&mode==='digest'?'substituted':id,JSON.stringify(value)])
  const encrypted=encrypt(key,scope+'/'+k,Buffer.from(row,'utf8'))
  if(bad&&mode==='tag') encrypted[encrypted.length-1]^=1
  const block=512*1024
  const count=Math.ceil(encrypted.length/block)
  largest=Math.max(count,largest)
  // Real chunks, deliberately inserted backwards to exercise ORDER BY i.
  for(let i=count-1;i>=0;i--){
    if (bad&&mode==='missing'&&i===1)continue
    put.run(scope,k,i,encrypted.subarray(i*block,(i+1)*block))
  }
}
db.close()
const sealed=encrypt(Buffer.from(wrapping,'base64'),'prism.generation.local.v1',key)
key.fill(0)
process.stdout.write(JSON.stringify({sealed:sealed.toString('base64'),largest}))
