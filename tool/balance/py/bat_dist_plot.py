import json,numpy as np,random
Q=json.load(open('q.json',encoding='utf-8')); R1=[r for r in json.load(open('rows.json',encoding='utf-8')) if r['pa']>=100]
A=lambda R,k:np.array([r[k] for r in R],float)
W,H,L,B,T,Rr=340,230,40,34,10,10
def ax(x0,x1,y0,y1,xt,yt,fx,fy,xl,yl):
    X=lambda v:L+(v-x0)/(x1-x0)*(W-L-Rr); Y=lambda v:H-B-(v-y0)/(y1-y0)*(H-B-T); s=''
    for v in yt: s+=f'<line x1="{L}" x2="{W-Rr}" y1="{Y(v):.1f}" y2="{Y(v):.1f}" class="g"/><text x="{L-5}" y="{Y(v)+4:.1f}" text-anchor="end">{fy(v)}</text>'
    for v in xt: s+=f'<text x="{X(v):.1f}" y="{H-B+14}" text-anchor="middle">{fx(v)}</text>'
    s+=f'<text x="{(W+L)/2}" y="{H-3}" text-anchor="middle" class="al">{xl}</text>'
    return X,Y,s
a3=lambda v:f'{v:.3f}'.lstrip('0'); i0=lambda v:f'{v:.0f}'
def hist(k,edges,xt,fx,title,sub,xl):
    v=A(Q,k); c,_=np.histogram(v,edges); m=max(c); st=20 if m>60 else 10; yt=list(range(0,int(m//st+1)*st+1,st))
    X,Y,s=ax(edges[0],edges[-1],0,yt[-1],xt,yt,fx,i0,xl,'')
    for a,b,n in zip(edges,edges[1:],c):
        if n: s+=f'<rect x="{X(a)+1:.1f}" y="{Y(n):.1f}" width="{X(b)-X(a)-2:.1f}" height="{Y(0)-Y(n):.1f}" rx="2" class="b"><title>{fx(a)}〜{fx(b)}：{n}人</title></rect>'
    s+=f'<line x1="{X(v.mean()):.1f}" x2="{X(v.mean()):.1f}" y1="{T}" y2="{H-B}" class="m"/>'
    return f'<figure><h3>{title}</h3><p>{sub}</p><svg viewBox="0 0 {W} {H}" role="img" aria-label="{title}">{s}</svg></figure>'
def scat(kx,ky,x0,x1,y0,y1,xt,yt,fy,title,xl):
    x,y=A(Q,kx),A(Q,ky); r=np.corrcoef(x,y)[0,1]; b,a=np.polyfit(x,y,1)
    X,Y,s=ax(x0,x1,y0,y1,xt,yt,i0,fy,xl,'')
    s+=''.join(f'<circle cx="{X(p):.1f}" cy="{Y(q):.1f}" r="3" class="d"><title>ミート{d["meet"]:.0f} パワー{d["power"]:.0f} 打率{d["avg"]:.3f} {d["hr"]}本</title></circle>' for p,q,d in zip(x,y,Q))
    s+=f'<line x1="{X(x.min()):.1f}" y1="{Y(a+b*x.min()):.1f}" x2="{X(x.max()):.1f}" y2="{Y(a+b*x.max()):.1f}" class="f"/>'
    return f'<figure><h3>{title}</h3><p>相関係数 <b>{r:.2f}</b></p><svg viewBox="0 0 {W} {H}" role="img" aria-label="{title}">{s}</svg></figure>'
av,hr,mt,pw=A(Q,'avg'),A(Q,'hr'),A(Q,'meet'),A(Q,'power'); n=len(Q)
print(f'打率3割{(av>=.3).mean():.3f} 2割2分未満{(av<.22).mean():.3f} 30本{(hr>=30).mean():.3f} 5本以下{(hr<=5).mean():.3f} パ80+{(pw>=80).mean():.3f} ミ80+{(mt>=80).mean():.3f} パ90+{(pw>=90).mean():.3f}')
h=''.join([hist('meet',list(range(50,105,5)),range(50,101,10),i0,'ミート',f'平均{mt.mean():.0f}・ばらつき{mt.std():.0f}','ミート'),
 hist('power',list(range(50,105,5)),range(50,101,10),i0,'パワー',f'平均{pw.mean():.0f}・ばらつき{pw.std():.0f}','パワー'),
 hist('avg',[.16+.02*i for i in range(11)],[.16,.2,.24,.28,.32,.36],a3,'打率',f'平均{a3(av.mean())}・ばらつき{a3(av.std())}','打率'),
 hist('hr',list(range(0,65,5)),range(0,61,10),i0,'本塁打',f'平均{hr.mean():.0f}本・ばらつき{hr.std():.0f}本','本塁打（1シーズン）')])
yt=[.16,.2,.24,.28,.32,.36]
s=''.join([scat('meet','avg',50,100,.16,.37,range(50,101,10),yt,a3,'ミートと打率','ミート'),scat('power','avg',50,100,.16,.37,range(50,101,10),yt,a3,'パワーと打率','パワー'),
 scat('meet','hr',50,100,0,60,range(50,101,10),range(0,61,20),i0,'ミートと本塁打','ミート'),scat('power','hr',50,100,0,60,range(50,101,10),range(0,61,20),i0,'パワーと本塁打','パワー')])
ms=((0,65),(65,72),(72,80),(80,101)); ps=((0,65),(65,72),(72,80),(80,88),(88,101)); lab=lambda a,b:f'{b-1}以下' if a==0 else (f'{a}以上' if b>100 else f'{a}〜{b-1}')
t='<tr><th>ミート＼パワー</th>'+''.join(f'<th>{lab(*p)}</th>' for p in ps)+'</tr>'
for m in ms:
    t+=f'<tr><th>{lab(*m)}</th>'
    for p in ps:
        R=[r for r in R1 if m[0]<=r['meet']<m[1] and p[0]<=r['power']<p[1]]; v=A(R,'h').sum()/A(R,'ab').sum(); t+=f'<td style="--q:{max(0,min(1,(v-.2)/.1))*55+5:.0f}%">{a3(v)}<small>{A(R,"hr").sum()/A(R,"pa").sum()*620:.0f}本・{len(R)}人</small></td>'
    t+='</tr>'
css='''body{margin:0}.v{--s:#fff;--t:#191919;--u:#666;--g:#e6e6e6;--c:#257de0;--o:#f47230;background:var(--s);color:var(--t);font:14px/1.6 system-ui,"Yu Gothic UI",sans-serif;padding:20px;color-scheme:light}
@media(prefers-color-scheme:dark){.v{--s:#191919;--t:#efefef;--u:#9c9c9c;--g:#333;--c:#338ced;--o:#e76624;color-scheme:dark}}
.w{max-width:1000px;margin:auto}h1{font-size:20px;margin:0 0 4px}h2{font-size:16px;margin:26px 0 8px}h3{font-size:14px;margin:0}p{margin:0;color:var(--u)}p b{color:var(--t)}figure{margin:0}
.r{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,300px),1fr));gap:18px}.r2{grid-template-columns:repeat(auto-fit,minmax(min(100%,380px),1fr))}svg{width:100%;height:auto}svg text{font-size:11px;fill:var(--u)}.g{stroke:var(--g)}.b,.d{fill:var(--c)}.d{opacity:.45}.m{stroke:var(--t);stroke-dasharray:4 3}.f{stroke:var(--o);stroke-width:2.5}
.s{overflow-x:auto}table{border-collapse:separate;border-spacing:2px;min-width:520px;width:100%}th{font-weight:600;font-size:12px;text-align:center}td{text-align:center;padding:6px;background:color-mix(in srgb,var(--c) var(--q),var(--s));font-weight:600}td small{display:block;font-weight:400}'''
open('bat_dist.html','w',encoding='utf-8').write(f'<!DOCTYPE html><html lang="ja"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>打率・本塁打とミート・パワー</title><style>{css}</style><body><div class="v"><div class="w"><h1>打率はミートではなくパワーで決まっている</h1><p>最終設定で進めた2つのリーグの1〜3年目、規定打席（443打席）以上のべ{n}人。検証用のシミュレーション結果</p><h2>関係（オレンジは傾向の線）</h2><div class="r r2">{s}</div><h2>分布（点線は平均）</h2><div class="r r2">{h}</div><h2>ミート×パワー別の打率（100打席以上。小さい字は620打席あたりの本塁打と人数）</h2><div class="s"><table>{t}</table></div></div></div></body></html>')
