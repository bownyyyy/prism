// Run on the trusted Docker host. No Docker socket, DB password, or private key in core.
import {readJournal,checkpointAt,restoreLock} from '../core/fences.mjs'
import {spawn,execFileSync} from 'node:child_process'
import {once} from 'node:events'
import {pipeline} from 'node:stream/promises'
import {Writable} from 'node:stream'
import {createCipheriv,createDecipheriv,randomBytes,publicEncrypt,privateDecrypt} from 'node:crypto'
import {writeFile,open,readFile,stat,rename,mkdir,copyFile,readdir,unlink} from 'node:fs/promises'
import {createReadStream,createWriteStream,existsSync} from 'node:fs'
import {resolve,join} from 'node:path'

const [op='backup',file,privatePath]=process.argv.slice(2)
const dir=resolve('.local/backups'), magic=Buffer.from('PRISM02\n'),journalFile=resolve('.local/fences/deleted.jsonl'),checkpointSize=256
const sql=['compose','exec','-T','database']
const dbargs=['-U','prism','-d','prism']
const docker=(...args)=>execFileSync('docker',['compose',...args],{encoding:'utf8'}).trim()
async function checkExit(child){
  const [status]=await once(child,'exit')
  if(status!==0)throw Error('PostgreSQL command exited '+status)
}
await mkdir(dir,{recursive:true,mode:0o700})
if(op==='backup'){
  const key=randomBytes(32),iv=randomBytes(12)
  const encrypted=publicEncrypt({key:await readFile('.secrets/backup.pub'),oaepHash:'sha256'},key)
  const cipher=createCipheriv('aes-256-gcm',key,iv)
  const journal=readJournal(journalFile)
  const dbHead=JSON.parse(docker('exec','-T','database','psql',...dbargs,'-Atc',"SELECT value FROM prism_rows WHERE key='fenceHead'"))
  checkpointAt(journal,dbHead)
  const marker=Buffer.from(JSON.stringify(journal.head).padEnd(checkpointSize,' '))
  if(marker.length!==checkpointSize)throw Error('检查点大小不符')
  const header=Buffer.concat([magic,iv,encrypted,marker])
  cipher.setAAD(header)
  const path=join(dir,new Date().toISOString().replaceAll(':','-')+'.prismbak')
  const output=createWriteStream(path+'.partial',{mode:0o600,flags:'wx'})
  output.write(header)
  const dump=spawn('docker',[...sql,'pg_dump',...dbargs,'-Fc','--no-owner','--no-acl'],{stdio:['ignore','pipe','inherit']})
  await Promise.all([checkExit(dump),pipeline(dump.stdout,cipher,output,{end:false})])
  output.end(cipher.getAuthTag())
  await once(output,'close')
  await rename(path+'.partial',path)
  console.log(path)
  const dest=process.env.PRISM_SECOND_COPY
  if(dest){
    if(resolve(dest)===dir)throw Error('需要另一处备份目录')
    await stat(dest)
    await copyFile(path,join(dest,path.slice(dir.length+1)))
    const latest=readJournal(journalFile)
    checkpointAt(latest,journal.head)
    for(const [file,contents] of [['deleted.jsonl',latest.lines],['deleted.jsonl.head',JSON.stringify(latest.head)]]){
      const out=join(dest,file)
      await writeFile(out+'.partial',contents,{mode:0o600})
      await rename(out+'.partial',out)
    }
    console.log('第二份已写入指定目录，请另查介质位置与可恢复性')
  }else console.warn('目前只有本机备份。请另存密文和最新删除记录。')
  const keep=Number(process.env.PRISM_KEEP??30)
  if(Number.isInteger(keep)&&keep>=2) {
    const files=(await readdir(dir)).filter(x=>/^\d{4}-\d\d-\d\dT[\d.-]+Z\.prismbak$/.test(x)).sort()
    for(const old of files.slice(0,-keep))await unlink(join(dir,old))
  }
}else if(op==='restore'||op==='verify'){
  if(!privatePath||!file)throw Error('restore|verify BACKUP PRIVATE_KEY')
  const fd=await open(file,'r'),{size}=await fd.stat()
  const header=Buffer.alloc(magic.length+12+384+checkpointSize),tag=Buffer.alloc(16)
  await fd.read(header,0,header.length,0)
  await fd.read(tag,0,16,size-16)
  if(!header.subarray(0,magic.length).equals(magic))throw Error('无法识别备份')
  const key=privateDecrypt({key:await readFile(privatePath),oaepHash:'sha256'},header.subarray(magic.length+12,-checkpointSize))
  const decrypt=dest=>{
    const reader=fd.createReadStream({autoClose:false,start:header.length,end:size-17})
    const d=createDecipheriv('aes-256-gcm',key,header.subarray(magic.length,magic.length+12))
    d.setAAD(header);d.setAuthTag(tag)
    return pipeline(reader,d,dest)
  }
  // Verify all ciphertext before allowing pg_restore to see any of it.
  await decrypt(new Writable({write(c,enc,next){next()}}))
  console.log('备份认证通过')
  if(op==='restore'){
    const checkpoint=JSON.parse(header.subarray(-checkpointSize).toString('utf8'))
    checkpointAt(readJournal(journalFile),checkpoint)
    if(docker('ps','--status','running','-q','core'))throw Error('请使用独立空库，不允许覆盖运行中的服务')
    const count=docker('exec','-T','database','psql',...dbargs,'-Atc',"SELECT count(*) FROM pg_tables WHERE schemaname='public'")
    if(count!=='0')throw Error('恢复目标必须为空库')
    const lock=restoreLock(journalFile)
    await writeFile(lock,'恢复尚未完成，禁止启动。\n',{flag:'wx',mode:0o600})
    const restore=spawn('docker',[...sql,'pg_restore',...dbargs,'--single-transaction','--no-owner','--no-acl','--exit-on-error'],{stdio:['pipe','inherit','inherit']})
    await Promise.all([checkExit(restore),decrypt(restore.stdin)])
    docker('run','--rm','--no-deps','-T','core','node','core/recover.mjs')
    await unlink(lock)
    console.log('恢复与授权清理完成。请先配对空白设备并核对资料。')
  }
  await fd.close()
}else throw Error('backup | verify | restore')
