import {mkdirSync,writeFileSync,existsSync,chownSync,chmodSync} from 'node:fs'
import {randomBytes,generateKeyPairSync} from 'node:crypto'
for(const dir of ['.secrets','.local','.local/fences','.local/backups'])mkdirSync(dir,{recursive:true,mode:0o700})
if(process.getuid?.()===0)chownSync('.local/fences',1000,1000)
else if(process.getuid && process.getuid()!==1000)console.warn('请允许容器用户 1000 在 .local/fences 写入删除记录')
const create=(name,x)=>writeFileSync('.secrets/'+name,x,{mode:0o600,flag:'wx'})
for(const file of ['admin','postgres','runner','model','search']){
  if(!existsSync('.secrets/'+file))create(file,file==='model'?'':randomBytes(32).toString('base64url'))
  // Compose local secrets are read-only bind mounts. Protect their parent directory on the host.
  if(process.platform!=='win32')chmodSync('.secrets/'+file,0o444)
}
if(!existsSync('.secrets/backup.pub')){
  const {publicKey,privateKey}=generateKeyPairSync('rsa',{modulusLength:3072,publicKeyEncoding:{type:'spki',format:'pem'},privateKeyEncoding:{type:'pkcs8',format:'pem'}})
  create('recovery.pem',privateKey)
  create('backup.pub',publicKey)
  console.log('请把 .secrets/recovery.pem 移到独立离线介质，妥善保存。日常备份只需要公钥。')
}
