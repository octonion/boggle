import subprocess,time,re,random,statistics,json,hashlib,platform
from pathlib import Path
base=Path(__file__).resolve().parent
rows=[]
for trial in range(3):
    modes=['dfs','relaxed','generate'];random.Random(78+trial).shuffle(modes)
    hashes={}
    for mode in modes:
        p=subprocess.run([str(base/'kernels'),str(base/'cmu_words.txt'),mode,'100000','42'],stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=True)
        text=p.stderr.decode(); seconds=float(re.search(r'seconds=([0-9.]+)',text)[1])
        h=hashlib.sha256(p.stdout).hexdigest()
        rows.append(dict(trial=trial+1,mode=mode,seconds=seconds,sha256=h,diagnostics=text.strip()))
        if mode!='generate':hashes[mode]=h
        print(rows[-1],flush=True)
    assert hashes['dfs']==hashes['relaxed']
out={'cpu':'Intel Xeon Platinum 8370C, virtualized','compiler':'GCC 14.2.0','flags':'-O3 -std=c++17 -pthread -march=znver3','dictionary':'CMU-derived, 117087 accepted words; not repository TWL06','boards_per_trial':100000,'seed':42,'workers':1,'trials':rows,'medians':{m:statistics.median(r['seconds'] for r in rows if r['mode']==m) for m in ['dfs','relaxed','generate']}}
(base/'measurements.json').write_text(json.dumps(out,indent=2)+'\n')
print('MEDIANS',out['medians'])
