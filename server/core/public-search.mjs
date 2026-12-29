// Runs in a separate container, with no vault mount, database route or inference key.
import {createServer} from 'node:http'
import {request} from 'node:https'
import {lookup} from 'node:dns/promises'
import {readFileSync} from 'node:fs'
import {isIP,BlockList} from 'node:net'
import {pathToFileURL} from 'node:url'
const nonPublic=new BlockList()
for(const range of ['0.0.0.0/8','10.0.0.0/8','100.64.0.0/10','127.0.0.0/8','169.254.0.0/16','172.16.0.0/12','192.0.0.0/24','192.0.2.0/24','192.88.99.0/24','192.168.0.0/16','198.18.0.0/15','198.51.100.0/24','203.0.113.0/24','224.0.0.0/3']){
  const [ip,prefix]=range.split('/')
  nonPublic.addSubnet(ip,+prefix)
}
export function validRecipient(url,allowed,ip){
  return url.protocol==='https:'&&!url.port&&!url.username&&!url.password&&!isIP(url.hostname)&&allowed.includes(url.hostname)
    &&isIP(ip)===4&&!nonPublic.check(ip)
}
async function open(raw,allowed){
  const target=new URL(raw)
  if(!allowed.includes(target.hostname))throw Error('unapproved')
  const {address}=await lookup(target.hostname,{family:4})
  if(!validRecipient(target,allowed,address))throw Error('unapproved')
  const response=await new Promise((resolve,reject)=>{
    const req=request(target,{method:'GET',agent:false,family:4,lookup:(_host,_opts,done)=>done(null,address,4),
      signal:AbortSignal.timeout(10000),headers:{Accept:'text/plain,text/html','User-Agent':'Prism/1'}},resolve)
    req.on('error',reject)
    req.end()
  })
  if(response.statusCode!==200||!/^text\/(plain|html)/.test(response.headers['content-type']??'')){
    response.destroy()
    throw Error('not text')
  }
  const chunks=[]
  let size=0
  for await(const c of response){
    if((size+=c.length)>1024*1024)break
    chunks.push(c)
  }
  const body=Buffer.concat(chunks).toString('utf8').replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,' ').replace(/<[^>]{0,1000}>/g,' ').replace(/\s+/g,' ')
  return [{url:raw,title:target.hostname,excerpt:body.slice(0,6000)}]
}
async function search(query){
  const target=new URL(process.env.PRISM_SEARX_ENDPOINT)
  if(target.protocol!=='https:')throw Error()
  target.searchParams.set('q',query)
  target.searchParams.set('format','json')
  const res=await fetch(target,{signal:AbortSignal.timeout(12000),redirect:'error'})
  if(!res.ok)throw Error()
  const chunks=[]
  let bytes=0
  for await(const c of res.body){
    if((bytes+=c.length)>2*1024*1024)throw Error()
    chunks.push(c)
  }
  return JSON.parse(Buffer.concat(chunks).toString('utf8')).results.slice(0,8).map(({url,title,content})=>({url,title,excerpt:content}))
}
if(import.meta.url===pathToFileURL(process.argv[1]).href){
  const secret=readFileSync(process.env.PRISM_SEARCH_SECRET_FILE,'utf8').trim()
  const domains=process.env.PRISM_WEB_DOMAINS?.split(',').map(s=>s.trim().toLowerCase())??[]
  if(secret.length<32)throw Error('缺少内部搜索凭据')
  createServer(async(req,res)=>{
    if(req.method!=='POST'||req.headers.authorization!=='Bearer '+secret){res.writeHead(403);res.end();return}
    try{
      let body=''
      for await(const c of req){body+=c;if(body.length>4096)throw Error()}
      const {query,url}=JSON.parse(body)
      const items=url?await open(url,domains):await search(query)
      res.writeHead(200,{'Content-Type':'application/json'})
      res.end(JSON.stringify({items}))
    }catch{res.writeHead(502);res.end()}
  }).listen(8322,'0.0.0.0')
}
