// Fixed self-hosted E1 endpoint. This must never become a URL derived from a
// model call, a workspace row, or a device request.
import {createHash} from 'node:crypto'
import {setImmediate as yieldCpu} from 'node:timers/promises'

export const dimensions=1024
export const model='e1:06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439:segments-v2:int8'
export function localEmbedding(endpoint='http://prism-embedding:8080'){
  if(endpoint!=='http://prism-embedding:8080'&&!/^http:\/\/127\.0\.0\.1:\d{1,5}$/.test(endpoint))
    throw Error('本地检索地址无效')
  return async (input,signal)=>{
    if(!Array.isArray(input)||!input.length||input.length>8||
       input.some(s=>typeof s!=='string'||!s.trim()||Buffer.byteLength(s)>4096))throw Error('检索片段无效')
    const res=await fetch(endpoint+'/v1/embeddings',{method:'POST',redirect:'error',credentials:'omit',
      headers:{'Content-Type':'application/json'},body:JSON.stringify({model:'E1',input,encoding_format:'float'}),
      signal:signal?AbortSignal.any([signal,AbortSignal.timeout(125000)]):AbortSignal.timeout(125000)})
    if(!res.ok){await res.body?.cancel();throw Error('语义服务未就绪')}
    let bytes=0
    const chunks=[]
    for await(const part of res.body){
      bytes+=part.length
      if(bytes>65536*input.length)throw Error('向量响应过长')
      chunks.push(part)
    }
    const reply=JSON.parse(Buffer.concat(chunks).toString('utf8'))
    if(reply.model!=='E1'||!Array.isArray(reply.data)||reply.data.length!==input.length)throw Error('语义响应不完整')
    return reply.data.sort((a,b)=>a.index-b.index).map(({index,embedding},i)=>{
      if(index!==i)throw Error('向量次序无效')
      return quantize(embedding)
    })
  }
}

// Independent symmetric quantization per chunk. Keep reciprocal length so
// each match needs one integer dot product and two scalar multiplications.
export function quantize(numbers){
  if(!Array.isArray(numbers)||numbers.length!==dimensions)throw Error('向量维数无效')
  let max=0,norm=0
  for(const v of numbers){
    if(!Number.isFinite(v))throw Error('向量数值无效')
    norm+=v*v
    max=Math.max(max,Math.abs(v))
  }
  if(Math.abs(norm-1)>.02)throw Error('向量未归一化')
  return vector(Int8Array.from(numbers,x=>Math.round(x*127/max)))
}
function vector(values){
  if(values.length!==dimensions)throw Error('索引长度无效')
  let sum=0
  for(const v of values)sum+=v*v
  if(sum===0)throw Error('空向量')
  return {values,scale:1/Math.sqrt(sum)}
}
export function encoded(v){
  return Buffer.from(v.values.buffer,v.values.byteOffset,v.values.byteLength).toString('base64')
}
export function decoded(base64){
  if(typeof base64!=='string'||base64.length!==1368||!base64.endsWith('=='))throw Error('索引编码无效')
  const buf=Buffer.from(base64,'base64')
  return vector(new Int8Array(buf.buffer,buf.byteOffset,buf.byteLength))
}
export function cosine(a,b){
  const x=a.values,y=b.values
  let dot=0
  for(let i=0;i<dimensions;i++)dot+=x[i]*y[i]
  return dot*a.scale*b.scale
}
export const signature=s=>createHash('sha256').update(s).digest('hex')

// The byte bound also limits worst-case byte-fallback tokenization. Overlap
// preserves evidence near a boundary. Indices refer to Unicode code points.
function* split(text){
  let from=0,start=0
  while(from<text.length){
    let until=from,end=start,bytes=0,cut=0,boundary=0
    while(until<text.length){
      const cp=text.codePointAt(until)
      const size=cp<128?1:cp<2048?2:cp<65536?3:4
      if(bytes+size>460)break
      bytes+=size
      until+=cp>65535?2:1
      end++
      if(bytes>=300&&'。？！.!?\n'.includes(text[until-1])){cut=until;boundary=end}
    }
    if(cut&&until<text.length){until=cut;end=boundary}
    yield {from,until,start,end}
    if(until===text.length)break
    from=until
    start=end
    for(let i=0;i<18;i++){
      const c=text.charCodeAt(--from)
      if(c>=0xdc00&&c<=0xdfff&&from>0&&(text.charCodeAt(from-1)&0xfc00)===0xd800)from--
      start--
    }
  }
}
function select(text,spans,limit){
  if(!Number.isSafeInteger(limit)||limit<1)throw Error('片段数量无效')
  const count=Math.min(limit,spans.length),parts=[]
  // Keep the beginning and conclusion, sample the rest uniformly. No
  // giant Array.from(text), even for a multi-megabyte imported document.
  for(let i=0;i<count;i++){
    const at=count===1?0:Math.round(i*(spans.length-1)/(count-1))
    const {from,until,start,end}=spans[at]
    parts.push({start,end,text:text.slice(from,until)})
  }
  return {parts,partial:count<spans.length}
}
export function pieces(text,limit=32){
  return select(text,Array.from(split(text)).filter(p=>text.slice(p.from,p.until).trim()),limit)
}
export async function indexPieces(text,signal){
  if(text.length<32768)return pieces(text)
  const spans=[]
  let next=performance.now()+5
  for(const p of split(text)){
    if(text.slice(p.from,p.until).trim())spans.push(p)
    if(performance.now()>=next){
      await yieldCpu()
      signal?.throwIfAborted()
      next=performance.now()+5
    }
  }
  return select(text,spans,32)
}
export function queryText(text){
  // A bare noun has no retrieval intent and may describe a language or
  // category instead of a personal experience. Use the same neutral question
  // for all short noun phrases, leaving actual questions and identifiers alone.
  if(/^[A-Za-z][A-Za-z' -]{0,27}$/.test(text)&&text.split(/\s+/).length<=3)
    return 'What did I write about '+text+'?'
  if(/^\p{Script=Han}{1,5}$/u.test(text))return '我之前写过哪些和'+text+'有关的事？'
  let result='Instruct: Retrieve personal notes that could help answer the question, including contrary experiences.\nQuery: '
  let size=Buffer.byteLength(result)
  for(const c of text){
    size+=Buffer.byteLength(c)
    if(size>470)break
    result+=c
  }
  return result
}
