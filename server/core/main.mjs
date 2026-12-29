import {mkdirSync,readFileSync} from 'node:fs'
import {start} from './service.mjs'
const local=process.argv.includes('--local')
if(local)mkdirSync('.local',{recursive:true})
const admin=process.env.PRISM_ADMIN_FILE?readFileSync(process.env.PRISM_ADMIN_FILE,'utf8').trim():undefined
const service=await start({sqlite:local?'.local/prism.sqlite':undefined,admin,host:local?'127.0.0.1':process.env.PRISM_BIND??'127.0.0.1',port:Number(process.env.PORT??7421)})
console.log('Prism listening',service.origin)
if(local)console.log('本机调试配对码，十分钟内有效',(await service.invite()).code)
for(const event of ['SIGTERM','SIGINT'])process.once(event,async()=>{await service.close();process.exit(0)})
