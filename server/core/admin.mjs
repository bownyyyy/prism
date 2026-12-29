import {readFileSync} from 'node:fs'
const [op='invite',id]=process.argv.slice(2)
if(!['invite','revoke','devices','fences'].includes(op))throw new Error('invite | devices | revoke ID | fences')
const token=readFileSync(process.env.PRISM_ADMIN_FILE,'utf8').trim()
const r=await fetch('http://127.0.0.1:7421/api/'+op,{method:'POST',body:JSON.stringify({id}),
  headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'}})
if(!r.ok)throw new Error('请确认服务已启动并使用正确的管理员密钥')
console.log(JSON.stringify(await r.json()))
