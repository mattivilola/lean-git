"""Optimized delimiter indexing in memory. No third-party dependencies."""
import os, subprocess as sp, statistics, random
from pathlib import Path
os.chdir(Path(__file__).resolve().parents[1])
Path('.build').mkdir(exist_ok=True)
sp.run(['swiftc','-O','-module-cache-path','.build/ModuleCache','Benchmarks/scan.swift','-o','.build/swiftscan'],check=True)
sp.run(['rustc','-O','Benchmarks/scan.rs','-o','.build/rustscan'],check=True)
def history(n):
    return b''.join(('%040x\0%040x\0Alex Miller\x001700000000\0Review and integrate branch number %d\0'%(i,i+1,i)).encode() for i in range(n))
rng=random.Random(22)
lines=[rng.choice([b' ',b'+',b'-'])+b'x'*rng.randint(5,140)+b'\n' for _ in range(5000)]
diff=b''.join(lines)*60
for name,data,sep in [('200 rows',history(200),0),('10k rows',history(10000),0),
                      ('100 KiB diff',diff[:102400],10),('20 MiB diff',diff[:20971520],10)]:
    result=None
    for binary in ['swiftscan','rustscan']:
        rows=sp.check_output(['.build/'+binary,str(sep)],input=data).splitlines()[5:]
        durations=[]
        for row in rows:
            ns,count,total=map(int,row.split())
            if result is None: result=(data.count(bytes([sep])),sum(i for i,c in enumerate(data) if c==sep))
            assert (count,total)==result
            durations.append(ns/1e6)
        print(name,binary,'median %.4f ms p95 %.4f ms'%(statistics.median(durations),sorted(durations)[28]))
