"""Fresh-process SQLite reopen, with an optional trusted pre-change server tarball."""
import argparse
import hashlib
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import tarfile
import tempfile

ROOT=Path(__file__).resolve().parents[1]
PREVIOUS='ef2549cfb8367994b2416f63298fe54198c044c71af79375cbfaa8a70f261fe0'
SEED=r"""
import {database} from './core/database.mjs'
import {signature,model} from './core/local-embedding.mjs'
const n=Number(process.env.N)
const db=await database({sqlite:process.env.FILE})
try{
  for(let i=0;i<n;i+=500)await db.tx(t=>{
    for(let k=i;k<Math.min(i+500,n);k++){
      const id='qa:'+k,text='合成手记 '+k
      const data=Buffer.alloc(1024)
      data[k%1024]=127;data[(k+1)%1024]=k%126+1
      t.put('record',{text},id,{author:'user'})
      t.set('vector/'+id,{model,v:1,sig:signature(text),partial:false,
         parts:[{start:0,end:text.length,bytes:data.toString('base64')}]})
    }
  })
}finally{await db.close()}
"""
READ=r"""
import {database} from './core/database.mjs'
import assert from 'node:assert/strict'
const n=Number(process.env.N)
let calls=0
global.gc()
const began=performance.now()
const db=await database({sqlite:process.env.FILE,embedding:{embed:async()=>{calls++;throw Error('unexpected inference')}}})
try{
  const ms=Math.round(performance.now()-began)
  assert.equal(db.semantic.status().ready,n)
  assert.equal(calls,0)
  const peak=process.resourceUsage().maxRSS
  global.gc()
  const now=process.memoryUsage()
  const round=x=>Math.round(x*100)/100
  const mib=b=>round(b/1048576)
  const obj={node:process.version,ms,peakRssMiB:round(peak/1024),postGcRssMiB:mib(now.rss),
      heapMiB:mib(now.heapUsed),arraysMiB:mib(now.arrayBuffers),active:db.semantic.status().ready,calls}
  await db.tx(t=>{
    const last=t.read('vector/qa:'+(n-1))
    assert.equal(last.parts[0].vector.values[(n-1)%1024],127)
    assert.equal(Buffer.from(JSON.parse(JSON.stringify(last)).parts[0].bytes,'base64').length,1024)
  })
  console.log(JSON.stringify(obj))
}finally{await db.close()}
"""


def evaluate(previous,n):
    with tempfile.TemporaryDirectory(prefix='prism-vector-open-') as tmp:
        base=Path(tmp)
        roots={'current':ROOT}
        if previous:
            assert hashlib.sha256(previous.read_bytes()).hexdigest()==PREVIOUS
            with tarfile.open(previous) as archive:
                archive.extractall(base,filter='data')
            roots={'previous':base/'prism',**roots}
        env={k:v for k,v in os.environ.items() if not k.startswith(('PRISM_','OPENAI_','PG','NODE_OPTIONS'))}
        env.update(N=str(n),FILE=str(base/'synthetic.db'))

        def execute(root,script):
            return subprocess.check_output(['node','--no-warnings','--expose-gc','--input-type=module','-e',script],
                        env=env,cwd=root,timeout=240,encoding='utf8')

        execute(ROOT,SEED)
        rows={key:[] for key in roots}
        for i in range(3):
            for key in (list(roots) if i%2==0 else list(reversed(roots))):
                result=json.loads(execute(roots[key],READ))
                rows[key].append(result)
        stats={key:{k:median(item[k] for item in values) for k in
                   ('ms','peakRssMiB','postGcRssMiB','heapMiB','arraysMiB')} for key,values in rows.items()}
        return dict(previousArchive=PREVIOUS if previous else None,synthetic=True,notes=n,
            method='Fixed SQLite file, one precomputed 1024-dimension int8 vector per note. Each open in a new Node process. Process peak RSS through open, then explicit GC. No inference, no OS cache flush.',
            samples=rows,median=stats)


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--previous',type=Path)
    parser.add_argument('--notes',type=int,default=100000)
    opts=parser.parse_args()
    assert 1000<=opts.notes<=200000
    print(json.dumps(evaluate(opts.previous,opts.notes),indent=2))
