"""Run identical temporary SQLite libraries in alternating fresh processes."""
from pathlib import Path
import argparse
import json
import subprocess
import statistics as stats

p=argparse.ArgumentParser()
p.add_argument('previous',type=Path)
p.add_argument('--records',type=int,default=50000)
p.add_argument('--rounds',type=int,default=3)
opts=p.parse_args()
root=Path(__file__).resolve().parents[1]
dest=root/'evidence/assistant-next'
paths={'before':str(opts.previous.resolve()),'current':'current'}
samples={k:[] for k in paths}
order=[]
for i in range(opts.rounds):
    for name in (list(paths) if i%2==0 else list(paths)[::-1]):
        raw=subprocess.check_output(['node','--expose-gc','--no-warnings','tests/library-scale.mjs',paths[name],str(opts.records)],cwd=root,timeout=360)
        sample=json.loads(raw)
        samples[name].append(sample)
        assert sample['workload']==samples['before'][0]['workload']
        order.append(name)
        print(name,i+1,sample['writeMs'],sample['reopenMs'],sample['heapIncreaseMiB'],flush=True)
        (dest/('library-'+name+'.json')).write_bytes(raw)
def summarize(rows):
    summary={k:stats.median(r[k] for r in rows) for k in ['writeMs','fileMiB','reopenMs','heapIncreaseMiB','rssMiB','purgeMs']}
    for name in ['history','search','latestRead','idleSync']:
        summary[name]={k:stats.median(r[name][k] for r in rows) for k in ['p50Ms','p95Ms']}
    return summary
result={'order':order,'samples':samples,'medians':{name:summarize(rows) for name,rows in samples.items()}}
(dest/'library-paired.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf8')
print(json.dumps(result['medians'],indent=2))
