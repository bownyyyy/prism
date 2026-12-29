// One locked SQL connection. The wire format and row keys remain stable.
// Both adapters support current-head scans, bounded cursor reads, keyed
// history, content-addressed media and one atomic mutation of all tables.
import {readFileSync} from 'node:fs'
import {check} from '../app/extensions.js'
import {references} from '../app/domain.js'
import {pack,unpack,materialize,mediaIds,transferBytes,compactable} from './media.mjs'

const tables=`
CREATE TABLE IF NOT EXISTS prism_rows (key TEXT PRIMARY KEY, value JSONB NOT NULL, cursor BIGINT UNIQUE);
CREATE TABLE IF NOT EXISTS prism_storage (id INTEGER PRIMARY KEY, format INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS prism_media (hash TEXT PRIMARY KEY, bytes BYTEA NOT NULL);
CREATE TABLE IF NOT EXISTS prism_media_links (
  key TEXT REFERENCES prism_rows(key) ON DELETE CASCADE,
  hash TEXT REFERENCES prism_media(hash), PRIMARY KEY(key,hash));
CREATE INDEX IF NOT EXISTS prism_media_reverse ON prism_media_links(hash);
CREATE TABLE IF NOT EXISTS prism_edges (
  source TEXT NOT NULL, owner TEXT, key TEXT NOT NULL REFERENCES prism_rows(key) ON DELETE CASCADE,
  PRIMARY KEY(source,key));
CREATE INDEX IF NOT EXISTS prism_edge_keys ON prism_edges(key);
`
const hot="key NOT LIKE 'rev/%' AND key NOT LIKE 'log/%' AND key NOT LIKE 'command/%' AND key NOT LIKE 'applied/%'"
const pgId="split_part(key,'/',2)",pgV="split_part(key,'/',3)::bigint"
const localId="substr(key,5,instr(substr(key,5),'/')-1)",localV="CAST(substr(key,5+instr(substr(key,5),'/')) AS INTEGER)"
// A phone needs receipts for every work item, but only the recent general
// activity feed. Keep the newest 64 log positions plus all work-linked logs.
// Selection is by committed cursor, never the device-supplied wall clock.
const current=(id,v,work)=>` AND ((r.key LIKE 'log/%'${work?` AND (${work} IS NOT NULL OR
    r.cursor>=COALESCE((SELECT cursor FROM prism_rows WHERE key LIKE 'log/%' AND cursor IS NOT NULL
      ORDER BY cursor DESC LIMIT 1 OFFSET 63),0))`:''}) OR (r.key LIKE 'rev/%' AND NOT EXISTS
  (SELECT 1 FROM prism_rows n WHERE n.key LIKE 'rev/%' AND ${id.replaceAll('key','n.key')}=${id.replaceAll('key','r.key')}
   AND ${v.replaceAll('key','n.key')}>CASE WHEN r.key LIKE 'rev/%' THEN ${v.replaceAll('key','r.key')} END)))`
const pageLimit=compact=>compact?600:150
const graph=(objectId,seeds)=>`WITH RECURSIVE related(id) AS (
  ${seeds} UNION SELECT e.owner FROM prism_edges e JOIN related a ON a.id=e.source WHERE e.owner IS NOT NULL
) SELECT key,value,cursor FROM prism_rows WHERE key IN
  (SELECT e.key FROM prism_edges e JOIN related a ON a.id=e.source
   UNION SELECT key FROM prism_rows JOIN related ON ${objectId}=related.id WHERE key LIKE 'rev/%') ORDER BY cursor`
const format=1
const setFormat='INSERT INTO prism_storage(id,format) VALUES(1,?) ON CONFLICT(id) DO UPDATE SET format=excluded.format'
const rev=k=>k.startsWith('rev/')
export function cold(k){return k.startsWith('log/')||k.startsWith('command/')||k.startsWith('applied/')}
export function describe(k,value,at,binaries){
  if(rev(k)){
    const {record,head,ids}=pack(value,binaries)
    const sources=new Set(references(value).map(r=>r.id).filter(id=>typeof id==='string'))
    return {key:k,json:JSON.stringify(record),at,head,ids,owner:value.id,sources}
  }
  if(k.startsWith('log/')){
    const sources=new Set([value.targetId,...(value.refs??[]).map(r=>r.id)].filter(Boolean))
    return {key:k,json:JSON.stringify(value),at,sources}
  }
  return {key:k,json:JSON.stringify(value),at}
}
const changedKeys=(rows,deleted)=>[...deleted,...rows.filter(r=>r.sources).map(r=>r.key)]
const maxBytes=3*1024*1024
function fillPage(output,record,compact){
  const bytes=compact&&compactable(record.value)?Buffer.byteLength(JSON.stringify(record.value)):transferBytes(record.value)
  if(output.bytes+bytes>maxBytes&&output.rows.length)return false
  output.bytes+=bytes
  output.rows.push(record)
  return output.rows.length<pageLimit(compact)&&output.bytes<maxBytes
}

async function postgres(url){
  const {Client}=await import('pg')
  const db=new Client(url?{connectionString:url}:{password:process.env.PGPASSWORD_FILE?readFileSync(process.env.PGPASSWORD_FILE,'utf8').trim():process.env.PGPASSWORD})
  await db.connect()
  const query=(sql,args)=>db.query(sql,args)
  const rows=async(sql,args)=>(await query(sql,args)).rows
  try{
    check((await rows('SELECT pg_try_advisory_lock(73191227) AS held'))[0].held,'已有写入服务正在使用这个个人库')
    await query(tables)
    await query("CREATE INDEX IF NOT EXISTS prism_object ON prism_rows ((value->>'id'),(value->>'v')) WHERE key LIKE 'rev/%'")
    await query("CREATE INDEX IF NOT EXISTS prism_work ON prism_rows ((value->>'workId')) WHERE key LIKE 'log/%'")
    await query(`CREATE INDEX IF NOT EXISTS prism_heads ON prism_rows ((${pgId}),(${pgV}) DESC) WHERE key LIKE 'rev/%'`)
    async function scan(sql,add,step=128){
      await query('BEGIN READ ONLY')
      try{
        await query('DECLARE snapshot_rows NO SCROLL CURSOR FOR '+sql)
        scan:for(;;){
          const result=await rows('FETCH FORWARD '+step+' FROM snapshot_rows')
          for(const row of result)if(add(row)===false)break scan
          if(result.length<step)break
        }
        await query('COMMIT')
      }catch(e){await query('ROLLBACK');throw e}
    }
    async function batch(sql,tuples,suffix=''){
      for(let i=0;i<tuples.length;){
        const params=[],groups=[]
        let size=0
        while(i<tuples.length&&groups.length<384){
          const row=tuples[i]
          const bytes=row.reduce((n,item)=>n+(typeof item==='string'?Buffer.byteLength(item):item?.length??8),0)
          if(params.length&&size+bytes>1024*1024)break
          groups.push('('+row.map((_,j)=>'$'+(params.length+j+1)).join(',')+')')
          params.push(...row)
          size+=bytes
          i++
        }
        await query(sql+groups.join(',')+suffix,params)
      }
    }
    return {
      async load(add){
        // Sort references rather than historical JSON. Do not decode obsolete
        // body versions or archived activities in the application process.
        await scan(`SELECT key,value,cursor FROM prism_rows WHERE ${hot}
          UNION ALL SELECT r.key,r.value,r.cursor FROM prism_rows r JOIN
          (SELECT DISTINCT ON (${pgId}) key FROM prism_rows WHERE key LIKE 'rev/%' ORDER BY ${pgId},${pgV} DESC) h
          ON r.key=h.key ORDER BY cursor NULLS LAST`,add)
      },
      get:keys=>rows('SELECT key,value,cursor FROM prism_rows WHERE key=ANY($1::text[])',[keys]),
      prefix:s=>/^rev\/[A-Za-z0-9_:.-]+\/$/.test(s)?
        rows(`SELECT key,value,cursor FROM prism_rows WHERE key LIKE 'rev/%' AND ${pgId}=$1 ORDER BY cursor`,[s.slice(4,-1)]):
        rows('SELECT key,value,cursor FROM prism_rows WHERE starts_with(key,$1) ORDER BY cursor',[s]),
      graph:ids=>rows(graph(pgId,'SELECT unnest($1::text[])'),[ids]),
      internalKeys:ids=>rows(`SELECT key FROM prism_rows WHERE key LIKE 'rev/%' AND ${pgId}=ANY($1::text[])
        UNION SELECT key FROM prism_edges WHERE source=ANY($1::text[]) AND key LIKE 'log/%'`,[ids]),
      logs:id=>rows("SELECT key,value,cursor FROM prism_rows WHERE key LIKE 'log/%' AND value->>'workId'=$1 ORDER BY cursor",[id]),
      async page(after,compact,recent){
        const out={rows:[],bytes:0}
        // Cursor is validated as a nonnegative safe integer by the caller.
        await scan('SELECT key,value,cursor FROM prism_rows r WHERE cursor>'+after+(compact?current(pgId,pgV,recent&&"r.value->>'workId'"):'')+
          ' ORDER BY cursor LIMIT '+pageLimit(compact),row=>fillPage(out,row,compact),compact?96:32)
        return out.rows
      },
      async blobs(ids){
        if(!ids.length)return new Map()
        return new Map((await rows('SELECT hash,bytes FROM prism_media WHERE hash=ANY($1::text[])',[ids])).map(r=>[r.hash,r.bytes]))
      },
      async commit(writes,removed,blobs){
        const touched=changedKeys(writes,removed)
        await query('BEGIN')
        try{
          let old=[]
          if(touched.length){
            old=await rows('DELETE FROM prism_media_links WHERE key=ANY($1::text[]) RETURNING hash',[touched])
            await query('DELETE FROM prism_edges WHERE key=ANY($1::text[])',[touched])
          }
          if(removed.length)await query('DELETE FROM prism_rows WHERE key=ANY($1::text[])',[removed])
          await batch('INSERT INTO prism_rows(key,value,cursor) VALUES ',writes.filter(r=>!r.indexOnly).map(r=>[r.key,r.json,r.at]),
            ' ON CONFLICT(key) DO UPDATE SET value=excluded.value,cursor=excluded.cursor')
          await batch('INSERT INTO prism_media(hash,bytes) VALUES ',[...blobs],' ON CONFLICT(hash) DO NOTHING')
          await batch('INSERT INTO prism_media_links(key,hash) VALUES ',writes.flatMap(r=>(r.ids??[]).map(id=>[r.key,id])))
          await batch('INSERT INTO prism_edges(source,owner,key) VALUES ',writes.flatMap(r=>Array.from(r.sources??[],s=>[s,r.owner??null,r.key])))
          if(old.length)await query('DELETE FROM prism_media m WHERE hash=ANY($1::text[]) AND NOT EXISTS (SELECT 1 FROM prism_media_links l WHERE l.hash=m.hash)',[old.map(r=>r.hash)])
          await query('COMMIT')
        }catch(e){await query('ROLLBACK');throw e}
      },
      version:async()=>(await rows('SELECT format FROM prism_storage WHERE id=1'))[0]?.format??0,
      mark:v=>query(setFormat.replace('?','$1'),[v]),
      backfill:k=>rows(`WITH candidates AS MATERIALIZED (
        SELECT key,octet_length(value::text) AS bytes FROM prism_rows
         WHERE key>$1 AND (key LIKE 'rev/%' OR key LIKE 'log/%') ORDER BY key LIMIT 256
      ), bounded AS (
        SELECT key,coalesce(sum(bytes) OVER (ORDER BY key ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING),0) AS prior FROM candidates
      ) SELECT b.key,r.value,r.cursor FROM bounded b CROSS JOIN LATERAL
        (SELECT value,cursor FROM prism_rows WHERE key=b.key LIMIT 1) r WHERE b.prior<4194304 ORDER BY b.key`,[k]),
      media:()=>rows('SELECT key,value,cursor FROM prism_rows WHERE key IN (SELECT DISTINCT key FROM prism_media_links LIMIT 8)'),
      clear:()=>query("DELETE FROM prism_rows WHERE key LIKE 'vector/%'; DELETE FROM prism_edges;"),
      probe:()=>query('SELECT 1'),close:()=>db.end()
    }
  }catch(e){await db.end();throw e}
}

async function local(path){
  const {DatabaseSync}=await import('node:sqlite')
  const db=new DatabaseSync(path)
  db.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA secure_delete=ON; PRAGMA foreign_keys=ON;'+
    'PRAGMA cache_size=-32768; PRAGMA wal_autocheckpoint=4096;'+
    tables.replace('JSONB','TEXT').replace('BYTEA','BLOB'))
  db.exec(`CREATE INDEX IF NOT EXISTS prism_heads ON prism_rows (${localId},${localV} DESC) WHERE key LIKE 'rev/%'`)
  const insert=db.prepare('INSERT INTO prism_rows(key,value,cursor) VALUES (?,?,?) ON CONFLICT(key) DO NOTHING')
  const update=db.prepare('UPDATE prism_rows SET value=?,cursor=? WHERE key=?')
  const del=db.prepare('DELETE FROM prism_rows WHERE key=?')
  const old=db.prepare('SELECT hash FROM prism_media_links WHERE key=?')
  const unlink=db.prepare('DELETE FROM prism_media_links WHERE key=?')
  const clearEdges=db.prepare('DELETE FROM prism_edges WHERE key=?')
  const addEdge=db.prepare('INSERT INTO prism_edges(source,owner,key) VALUES (?,?,?)')
  const addLink=db.prepare('INSERT INTO prism_media_links(key,hash) VALUES (?,?)')
  const blob=db.prepare('INSERT OR IGNORE INTO prism_media(hash,bytes) VALUES (?,?)')
  const drop=db.prepare('DELETE FROM prism_media WHERE hash=? AND NOT EXISTS (SELECT 1 FROM prism_media_links WHERE hash=?)')
  const one=db.prepare('SELECT key,value,cursor FROM prism_rows WHERE key=?')
  const getBlob=db.prepare('SELECT bytes FROM prism_media WHERE hash=?')
  const parse=r=>({...r,value:JSON.parse(r.value)})
  const rows=(sql,...args)=>db.prepare(sql).all(...args).map(parse)
  return {
    load(add){
      for(const row of db.prepare(`SELECT key,value,cursor FROM prism_rows WHERE ${hot}`).iterate())add(parse(row))
      const heads=`SELECT key,value,cursor FROM prism_rows WHERE key IN (
        SELECT 'rev/'||${localId}||'/'||MAX(${localV}) FROM prism_rows WHERE key LIKE 'rev/%' GROUP BY ${localId}
      ) ORDER BY cursor`
      for(const row of db.prepare(heads).iterate())add(parse(row))
    },
    get:keys=>keys.map(k=>one.get(k)).filter(Boolean).map(parse),
    prefix:s=>rows('SELECT * FROM prism_rows WHERE key>=? AND key<? ORDER BY cursor',s,s+'\uffff'),
    graph:ids=>rows(graph(localId,'SELECT value FROM json_each(?)'),JSON.stringify(ids)),
    internalKeys:ids=>db.prepare(`SELECT key FROM prism_rows WHERE key LIKE 'rev/%' AND ${localId} IN (SELECT value FROM json_each(?))
        UNION SELECT key FROM prism_edges WHERE source IN (SELECT value FROM json_each(?)) AND key LIKE 'log/%'`).all(JSON.stringify(ids),JSON.stringify(ids)),
    logs:id=>rows("SELECT * FROM prism_rows WHERE key LIKE 'log/%' AND json_extract(value,'$.workId')=? ORDER BY cursor",id),
    page(after,compact,recent){
      const out={rows:[],bytes:0}
      for(const row of db.prepare('SELECT * FROM prism_rows r WHERE cursor>?'+(compact?current(localId,localV,recent&&"json_extract(r.value,'$.workId')"):'')+' ORDER BY cursor LIMIT '+pageLimit(compact)).iterate(after))
        if(!fillPage(out,parse(row),compact))break
      return out.rows
    },
    blobs(ids){return new Map(ids.map(id=>[id,getBlob.get(id)?.bytes]))},
    commit(writes,removed,blobs){
      db.exec('BEGIN IMMEDIATE')
      try{
        const hashes=new Set()
        function detach(k){
          if(rev(k)){
            for(const r of old.all(k))hashes.add(r.hash)
            unlink.run(k)
          }
          clearEdges.run(k)
        }
        for(const k of removed){if(rev(k))detach(k);del.run(k)}
        for(const [id,bytes] of blobs)blob.run(id,bytes)
        for(const r of writes){
          if(r.indexOnly)detach(r.key)
          else if(!insert.run(r.key,r.json,r.at).changes){
            if(r.sources)detach(r.key)
            update.run(r.json,r.at,r.key)
          }
          for(const id of r.ids??[])addLink.run(r.key,id)
          for(const source of r.sources??[])addEdge.run(source,r.owner??null,r.key)
        }
        for(const id of hashes)drop.run(id,id)
        db.exec('COMMIT')
      }catch(e){db.exec('ROLLBACK');throw e}
    },
    version:()=>db.prepare('SELECT format FROM prism_storage WHERE id=1').get()?.format??0,
    mark:v=>db.prepare(setFormat).run(v),
    backfill:k=>{
      const batch=[]
      let size=0
      for(const r of db.prepare("SELECT * FROM prism_rows WHERE key>? AND (key LIKE 'rev/%' OR key LIKE 'log/%') ORDER BY key LIMIT 256").iterate(k)){
        batch.push(parse(r));size+=Buffer.byteLength(r.value)
        if(size>=4194304)break
      }
      return batch
    },
    media:()=>rows('SELECT * FROM prism_rows WHERE key IN (SELECT DISTINCT key FROM prism_media_links LIMIT 8)'),
    clear:()=>db.exec("DELETE FROM prism_rows WHERE key LIKE 'vector/%'; DELETE FROM prism_edges;"),
    probe:()=>db.prepare('SELECT 1').get(),close:()=>db.close()
  }
}

export async function openStorage({sqlite,url},legacy=false){
  const driver=sqlite?await local(sqlite):await postgres(url)
  try{
    const version=await driver.version()
    check(version<=format,'资料库版本较新，请更新服务')
    if(legacy){
      // Offline downgrade. A restart, even after an interrupted conversion,
      // rebuilds links before accepting requests. Never advance the feed.
      await driver.mark(0)
      for(;;){
        const rows=await driver.media()
        if(!rows.length)break
        const writes=[]
        for(const {key,value,cursor} of rows){
          const o=unpack(value)
          const full=materialize(o,await driver.blobs(mediaIds(o)))
          writes.push({key,json:JSON.stringify(full),at:cursor,sources:new Set()})
        }
        await driver.commit(writes,[],new Map())
      }
      await driver.clear()
    }else if(version<format){
      let previous=''
      for(;;){
        const batch=await driver.backfill(previous)
        if(!batch.length)break
        const binaries=new Map()
        const writes=batch.map(r=>{
          const row=describe(r.key,rev(r.key)?unpack(r.value):r.value,r.cursor,binaries)
          // Text and log rows already have their canonical data and cursor.
          // Do not churn every heap tuple and all its indexes on migration.
          row.indexOnly=!row.ids?.length
          return row
        })
        await driver.commit(writes,[],binaries)
        previous=batch.at(-1).key
      }
      await driver.mark(format)
    }
    return driver
  }catch(e){await driver.close();throw e}
}
