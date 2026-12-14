import json,glob,numpy as np
rows=[]
import sys
for run in (sys.argv[1:] or ['.']): # 引数：teams_YYYY.json のあるフォルダ（zz_long_ability_test.dart が書き出す）
    for f in sorted(glob.glob(run+'/teams_*.json')):
        y=int(f[-9:-5])
        try: T=json.load(open(f,encoding='utf-8'))
        except Exception: continue
        for t in T:
            lu={e['playerId'] for e in t['lineup']}
            for p in t['players']:
                if p.get('isPitcher'): continue
                s=p.get('seasonStats') or {}
                g=lambda k:s.get(k,0)
                ab=g('atBats'); pa=ab+g('walks')+g('hbp')+g('sacFlies')+g('sacBunts')+g('sacrifices')
                ys=p.get('yearStart') or {}
                a=lambda k:(p.get(k,50)+ys.get(k,p.get(k,50)))/2
                rows.append(dict(run=run,y=y,team=t['id'],id=p['id'],reg=p['id'] in lu,pa=pa,ab=ab,h=g('hits'),hr=g('homeRuns'),so=g('strikeouts'),bb=g('walks'),sf=g('sacFlies'),d2=g('doubles'),d3=g('triples'),
                  meet=a('contactLeft')*.28+a('contactRight')*.72,power=a('power'),eye=a('eye'),run_=a('run'),tr=a('trajectoryVal'),ht=p.get('height',180),bats=p.get('bats','R'),pos=p.get('mainPos'),age=p.get('age')))
json.dump(rows,open('rows.json','w',encoding='utf-8'),ensure_ascii=False)
print(len(rows),sorted({(r['run'],r['y']) for r in rows}))
A=lambda R,k:np.array([r[k] for r in R],float)
def desc(n,x): print(f"{n}: n{len(x)} 平均{x.mean():.3f} SD{x.std():.3f} 歪度{((x-x.mean())**3).mean()/x.std()**3:.2f} 5%{np.percentile(x,5):.3f} 25%{np.percentile(x,25):.3f} 50%{np.median(x):.3f} 75%{np.percentile(x,75):.3f} 95%{np.percentile(x,95):.3f} 最小{x.min():.3f} 最大{x.max():.3f}")
Q=[r for r in rows if r['pa']>=443]
for r in rows:
    if r['ab']>0:
        r['avg']=r['h']/r['ab']; r['hr620']=r['hr']/r['pa']*620; r['k']=r['so']/r['pa']; r['bbp']=r['bb']/r['pa']; d=r['ab']-r['so']-r['hr']+r['sf']; r['babip']=(r['h']-r['hr'])/d if d>0 else 0; r['iso']=(r['d2']+2*r['d3']+3*r['hr'])/r['ab']
for k in ('meet','power','tr','eye','run_','avg','hr620','babip','k','bbp','iso'): desc(k,A(Q,k))
ks=['meet','power','tr','eye','run_','ht','age','avg','hr620','babip','k','bbp','iso']
C=np.corrcoef(np.array([A(Q,k) for k in ks])); print('相関       '+' '.join(f'{k:>6}' for k in ks))
for i,k in enumerate(ks): print(f'{k:>8}',' '.join(f'{v:6.2f}' for v in C[i]))
def reg(y,xs,R):
    w=np.sqrt(A(R,'pa')); X=np.array([np.ones(len(R))]+[A(R,x)-A(R,x).mean() for x in xs]).T; b,_,_,_=np.linalg.lstsq(X*w[:,None],A(R,y)*w,rcond=None)
    e=A(R,y)-X@b; s2=(w**2*e**2).sum()/(len(R)-X.shape[1]); se=np.sqrt(np.diag(np.linalg.inv((X*w[:,None]).T@(X*w[:,None])))*s2)
    r2=1-(w**2*e**2).sum()/(w**2*(A(R,y)-np.average(A(R,y),weights=w**2))**2).sum(); print(f'{y} R2 {r2:.2f} '+' '.join(f'{x}:{v*10:+.4f}±{s*10:.4f}/10' for x,v,s in zip(xs,b[1:],se[1:]))); return e
xs=['meet','power','eye','run_','tr']
for y in ('avg','hr620','babip','k'):
    e=reg(y,xs,Q)
    for r,v in zip(Q,e): r['e_'+y]=v
def grp(key,f):
    d={}
    for r in Q: d.setdefault(f(r),[]).append(r)
    for k in sorted(d,key=str):
        R=d[k]; 
        if len(R)<8: continue
        print(f"  {key} {k}: n{len(R)} ミ{A(R,'meet').mean():.0f} パ{A(R,'power').mean():.0f} 打率{A(R,'avg').mean():.3f} 残差{A(R,'e_avg').mean()*1000:+.1f}厘±{A(R,'e_avg').std()/len(R)**.5*1000:.1f} 本{A(R,'hr620').mean():.1f} 残差{A(R,'e_hr620').mean():+.1f}±{A(R,'e_hr620').std()/len(R)**.5:.1f}")
grp('左右',lambda r:r['bats']); grp('位置',lambda r:r['pos']); grp('球団',lambda r:r['team']); grp('身長',lambda r:min(190,max(170,int(r['ht']//5*5)))); grp('弾道',lambda r:int(r['tr']//15*15))
print('--- 段階別（100打席以上を打席で重み付け）')
R1=[r for r in rows if r['pa']>=100]
for k in ('meet','power'):
    for lo in range(45,100,5):
        R=[r for r in R1 if lo<=r[k]<lo+5]
        if len(R)>=3: print(f"{k} {lo}-{lo+4} 人{len(R)} 打率{A(R,'h').sum()/A(R,'ab').sum():.3f} 本/620 {A(R,'hr').sum()/A(R,'pa').sum()*620:.1f} 三振{A(R,'so').sum()/A(R,'pa').sum()*100:.1f} もう片方{A(R,'power' if k=='meet' else 'meet').mean():.0f}")
print('--- ミート×パワー（打率 / 本620 / 人）')
for m0,m1 in ((0,65),(65,72),(72,80),(80,101)):
    print(f'ミ{m0}-{m1}',' | '.join((lambda R:f"{A(R,'h').sum()/A(R,'ab').sum():.3f}/{A(R,'hr').sum()/A(R,'pa').sum()*620:4.1f}/{len(R)}" if len(R)>2 else '-')([r for r in R1 if m0<=r['meet']<m1 and p0<=r['power']<p1]) for p0,p1 in ((0,65),(65,72),(72,80),(80,88),(88,101))))
json.dump(Q,open('q.json','w',encoding='utf-8'),ensure_ascii=False)
