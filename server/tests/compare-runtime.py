"""Run paired local server samples with alternating order, no model or network."""
import argparse
import json
import os
from pathlib import Path
from statistics import median
import subprocess

root=Path(__file__).resolve().parents[1]
cli=argparse.ArgumentParser()
cli.add_argument('previous',type=Path,help='extracted previous Prism server directory with dependencies installed')
args=cli.parse_args()
roots={'before':args.previous.resolve(),'after':root}
env={k:v for k,v in os.environ.items() if not k.startswith(('PRISM_','PG','OPENAI_'))}
env['NODE_NO_WARNINGS']='1'
samples={k:[] for k in roots}
for n in range(5):
    for version in (list(roots) if n%2==0 else list(roots)[::-1]):
        path=roots[version]
        assert (path/'core/database.mjs').is_file()
        out=subprocess.check_output(['node','--expose-gc','tests/runtime-scale.mjs',str(path)],cwd=root,env=env,timeout=90)
        sample=json.loads(out)
        samples[version].append(sample)
        assert sample['workload']==samples['before'][0]['workload']
        print(version,n+1,sample['chat'],flush=True)

def summary(rows):
    static=['reopenMs','heapIncreaseMiB','fileMiB','leaseRevisions']
    values={k:median(row[k] for row in rows) for k in static}
    for k in ['chat','search','idleTick','schedule']:
        values[k]={p:median(row[k][p] for row in rows) for p in ['p50Ms','p95Ms']}
    return values

result={'rounds':5,'order':'AB, BA, AB, BA, AB','summary':'median of each per-process statistic',
        'medians':{k:summary(rows) for k,rows in samples.items()},'samples':samples}
print(json.dumps(result['medians'],indent=2))
(root/'evidence/assistant-next/scale-paired.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
