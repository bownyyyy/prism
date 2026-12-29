// Only the storage adapter creates references. A client-provided URL, path,
// object or digest can never be used to read an existing binary.
import {createHash} from 'node:crypto'
import {check} from '../app/extensions.js'

const hash=b=>createHash('sha256').update(b).digest('hex')
class Media {
  constructor(prefix,id,size){Object.assign(this,{prefix,id,size})}
}

function mapMedia(data,replace){
  const d={...data}
  if(d.photo!=null)d.photo=replace(d.photo,'photo')
  if(Array.isArray(d.photos))d.photos=d.photos.map((x,i)=>replace(x,'photos/'+i))
  if(Array.isArray(d.files))d.files=d.files.map((f,i)=>f?.url!=null?{...f,url:replace(f.url,'files/'+i)}:f)
  return d
}
const hasMedia=o=>o?.data&&(o.data.photo||o.data.photos?.length||o.data.files?.length)
export function pack(o,binaries){
  if(!hasMedia(o))return {record:o,head:o,ids:[]}
  const slots={}
  const data=mapMedia(o.data,(value,slot)=>{
    if(value instanceof Media){slots[slot]=value;return null}
    if(typeof value!=='string'||!value.startsWith('data:'))return value
    const prefix=/^data:[a-zA-Z0-9./+_-]*;base64,/.exec(value)?.[0]
    if(!prefix||prefix.length>256)return value
    const text=value.slice(prefix.length),bytes=Buffer.from(text,'base64')
    // Legacy noncanonical data URLs round-trip unchanged.
    if(!bytes.length||bytes.toString('base64')!==text)return value
    const id=hash(bytes)
    binaries.set(id,bytes)
    slots[slot]=new Media(prefix,id,bytes.length)
    return null
  })
  const ids=[...new Set(Object.values(slots).map(x=>x.id))]
  if(!ids.length)return {record:o,head:o,ids}
  const record={...o,data,mediaV1:slots}
  return {record,head:unpack(record),ids}
}
export function unpack(row){
  if(!row?.mediaV1)return row
  const {mediaV1:slots,...o}=row
  // Retain array positions even when references replaced their data with null.
  const d={...o.data}
  for(const [slot,{prefix,id,size}] of Object.entries(slots)){
    check(/^[a-f0-9]{64}$/.test(id)&&Number.isSafeInteger(size)&&size>0&&
      /^data:[a-zA-Z0-9./+_-]*;base64,$/.test(prefix),'附件索引损坏')
    const value=new Media(prefix,id,size)
    if(slot==='photo')d.photo=value
    else{
      const [field,n]=slot.split('/')
      check(/^(photos|files)\/\d+$/.test(slot)&&Array.isArray(d[field])&&Number(n)<d[field].length,'附件位置无效')
      if(d[field]===o.data[field])d[field]=d[field].slice()
      d[field][n]=field==='photos'?value:{...d[field][n],url:value}
    }
  }
  return {...o,data:d}
}
export function mediaIds(o){
  const ids=[]
  if(hasMedia(o))mapMedia(o.data,value=>{if(value instanceof Media)ids.push(value.id);return value})
  return ids
}
export function materialize(o,blobs){
  if(!hasMedia(o))return o
  const data=mapMedia(o.data,value=>{
    if(!(value instanceof Media))return value
    const bytes=blobs.get(value.id)
    check(bytes&&bytes.length===value.size&&hash(bytes)===value.id,'附件缺失或校验失败','storage')
    return value.prefix+Buffer.from(bytes).toString('base64')
  })
  return {...o,data}
}
// Optional mobile projection. No content address or URL crosses this
// boundary. Existing clients still request the complete immutable feed.
export function compactable(o){
  return !!o?.mediaV1&&['record','message','attachment','artifact'].includes(o.type)
}
export function compactMedia(o){
  if(!o||!['record','message','attachment','artifact'].includes(o.type)||!mediaIds(o).length)return o
  const {photo,photos,files,...data}=o.data
  return {...o,data,deferred:{images:Number(!!photo)+(photos?.length??0),files:files?.length??0}}
}
export function transferBytes(row){
  let size=Buffer.byteLength(JSON.stringify(row))
  for(const {size:n} of Object.values(row.mediaV1??{}))size+=4*Math.ceil(n/3)
  return size
}
