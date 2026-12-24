"""9.4 Copy Table: a model of TableLayout.swift to try rules on without a Mac.
The rules here are newer than the Swift ones (columns(), a title alone in its line); 40 of 40 on ten tables.
Run: python3 docs/handoff-9.4/table_layout_sim.py
"""
import random
def w(t): return sum(12.5 if ord(c)>0x2e80 else (4 if c in ' ,.' else 8) for c in t)
def med(v):
    v=sorted(v); n=len(v); return 0 if not n else (v[n//2] if n%2 else (v[n//2-1]+v[n//2])/2)
class S:
    def __init__(s,t,x0,y0,x1,y1): s.t,s.x0,s.y0,s.x1,s.y1=t,x0,y0,x1,y1
    mx=property(lambda s:(s.x0+s.x1)/2); my=property(lambda s:(s.y0+s.y1)/2); h=property(lambda s:s.y1-s.y0); wd=property(lambda s:s.x1-s.x0)
def draw(cells,widths,heights,centred=False,jit=0.6,seed=1):
    r=random.Random(seed); out=[]
    for (row,col,cs,rs,t) in cells:
        if not t: continue
        x=sum(widths[:col]); y=sum(heights[:row]); W=sum(widths[col:col+cs]); H=sum(heights[row:row+rs])
        ls=t.split('\n'); pitch=16; top=y+H/2-pitch*len(ls)/2
        for i,l in enumerate(ls):
            ww=w(l)
            if centred or cs>1: xx=x+W/2-ww/2
            elif l[0].isdigit(): xx=x+W-8-ww
            else: xx=x+8
            j=lambda: r.uniform(-jit,jit)
            out.append(S(l,xx+j(),top+i*pitch+2+j(),xx+ww+j(),top+i*pitch+14+j()))
    return out
def vlines(segs):
    lines=[];bands=[]
    for s in sorted(segs,key=lambda s:s.my):
        if bands and max(0,min(bands[-1][1],s.y1)-max(bands[-1][0],s.y0))>=0.5*min(bands[-1][1]-bands[-1][0],s.h):
            lines[-1].append(s); bands[-1]=(min(bands[-1][0],s.y0),max(bands[-1][1],s.y1))
        else: lines.append([s]); bands.append((s.y0,s.y1))
    return [sorted(l,key=lambda s:s.x0) for l in lines]
def ov(c,s): return min(c[1],s.x1)-max(c[0],s.x0)
def columns(segs):
    lines=vlines(segs)
    def spans(s,own): return any(i!=own and sum(1 for o in l if s.x0<o.mx<s.x1)>1 for i,l in enumerate(lines))
    shared=[[s for s in l if not spans(s,i)] for i,l in enumerate(lines)]
    order=sorted(range(len(shared)),key=lambda i:(-len(shared[i]),i))
    if not order or len(shared[order[0]])<2: return []
    cols=[[s.x0,s.x1] for s in shared[order[0]]]
    left=[]
    for i in order[1:]:
        for s in shared[i]:
            over=[k for k,c in enumerate(cols) if ov(c,s)>0]
            if len(over)==1:
                k=over[0]; cols[k]=[min(cols[k][0],s.x0),max(cols[k][1],s.x1)]
            elif not over: left.append(s)
    # a column the fullest line has no cell in: at least two others agree on it
    left=[s for s in left if not any(ov(c,s)>0 for c in cols)]
    left.sort(key=lambda s:s.x0)
    groups=[]
    for s in left:
        if groups and s.x0<groups[-1][0][1]: groups[-1][0][1]=max(groups[-1][0][1],s.x1); groups[-1][1]+=1
        else: groups.append([[s.x0,s.x1],1])
    cols=[(c,True) for c in cols]+[(g,False) for g,n in groups if n>1]
    cols.sort()
    where=[{i for i,l in enumerate(shared) if any(ov(c,s)>0 for s in l)} for c,_ in cols]
    # The head at the left of a column and its numbers at the right look like two: neighbours that no row has both of are one.
    n=len(cols); best=[(0,0.0,None)]*(n+2)
    for i in range(n-1,-1,-1):
        best[i]=best[i+1][:2]+(False,)
        if i+1<n and cols[i][1]!=cols[i+1][1] and not where[i]&where[i+1]:
            p,d,_=best[i+2]; cand=(p+1,d+cols[i+1][0][0]-cols[i][0][1])
            if cand[0]>best[i][0] or (cand[0]==best[i][0] and cand[1]<best[i][1]): best[i]=cand+(True,)
    out=[];i=0
    while i<n:
        if best[i][2]: out.append([cols[i][0][0],cols[i+1][0][1]]); i+=2
        else: out.append(cols[i][0]); i+=1
    return out
def colof(s,cols):
    over=[k for k,c in enumerate(cols) if ov(c,s)>min(s.wd,c[1]-c[0])*0.5]
    if over: return over[0]
    any_=[k for k,c in enumerate(cols) if ov(c,s)>0]
    if any_: return max(any_,key=lambda k:ov(cols[k],s))
    before=[k for k,c in enumerate(cols) if (c[0]+c[1])/2<=s.mx]
    return before[-1] if before else 0
def rows(segs):
    cols=columns(segs)
    if len(cols)<2: return [[' '.join(s.t for s in l)] for l in vlines(segs)]
    h=med([s.h for s in segs])
    full=[(min(s.y0 for s in l),max(s.y1 for s in l)) for l in vlines(segs) if len(l)>1]
    gaps=[b[0]-a[1] for a,b in zip(full,full[1:]) if b[0]-a[1]>0]
    close=min(h*0.6,(med(gaps) if gaps else h)*0.6)
    alone={id(l[0]) for l in vlines(segs) if len(l)==1 and sum(1 for c in cols if ov(c,l[0])>0)>1}
    cells=[]
    for k in range(len(cols)):
        own=[s for s in segs if (0 if id(s) in alone else colof(s,cols))==k]
        for l in vlines(own):
            y0,y1=min(s.y0 for s in l),max(s.y1 for s in l); t=' '.join(s.t for s in l)
            if cells and cells[-1]['c']==k and y0-cells[-1]['y1']<close: cells[-1]['t'].append(t); cells[-1]['y1']=max(y1,cells[-1]['y1'])
            else: cells.append(dict(c=k,y0=y0,y1=y1,t=[t]))
    bands=[]
    for c in sorted(cells,key=lambda c:(-(len(c['t'])),c['y0'])):
        m=(c['y0']+c['y1'])/2
        b=next((b for b in bands if b[0]<=m<=b[1] and not any(o['c']==c['c'] for o in b[2])),None)
        if b: b[2].append(c)
        else: bands.append([c['y0'],c['y1'],[c]])
    bands.sort(key=lambda b:b[0])
    mids=[(b[0]+b[1])/2 for b in bands]; steps=[b-a for a,b in zip(mids,mids[1:])]; step=max(steps or [0])
    res=[]
    for i,b in enumerate(bands):
        if 0<i<len(bands)-1 and steps[i-1]<step*0.7 and steps[i]<step*0.7 and res and all(not any(o['c']==c['c'] for o in res[-1]) for c in b[2]): res[-1]+=b[2]
        else: res.append(list(b[2]))
    return [['\n'.join('\n'.join(c['t']) for c in sorted([c for c in b if c['c']==k],key=lambda c:c['y0'])) for k in range(len(cols))] for b in res]
def plain(rs): return [(r,c,1,1,t) for r,row in enumerate(rs) for c,t in enumerate(row)]
T={}
sales=[["품목","1월","2월","3월","비고"],["노트북","1,200","","1,350","행사"],["모니터","","840","910",""],["키보드","310","295","","재고 부족"],["마우스","150","160","175",""]]
T['ruled']=(plain(sales),[110,80,80,80,110],[30]*5,False,sales)
T['excel tight']=(plain(sales),[70,60,60,60,80],[19]*5,False,sales)
web=[["이름","학과","학번","점수"],["김민수","컴퓨터과학부","2021920001","92"],["이서연","","2022920014","88"],["박지훈","통계학과","","95"],["최유진","경영학부","2020910033",""],["정하늘","국어국문학과","2023920101","79"]]
T['web']=(plain(web),[90,130,120,70],[30]*6,False,web)
m=[(0,0,1,2,"구분"),(0,1,2,1,"상반기"),(0,3,2,1,"하반기"),(1,1,1,1,"계획"),(1,2,1,1,"실적"),(1,3,1,1,"계획"),(1,4,1,1,"실적")]+[(r+2,c,1,1,t) for r,row in enumerate([["서울","120","118","130",""],["부산","80","","85","90"],["대구","","61","66","64"],["합계","200","179","281","154"]]) for c,t in enumerate(row)]
T['merged']=(m,[90]*5,[30]*6,True,[["구분","상반기","","하반기",""],["","계획","실적","계획","실적"],["서울","120","118","130",""],["부산","80","","85","90"],["대구","","61","66","64"],["합계","200","179","281","154"]])
long=[["항목","내용","담당","기한"],["회의 준비","발표 자료 정리와\n회의실 예약","김하나","12월 28일"],["예산안","","이두리","1월 5일"],["보고서","초안을 작성하고\n검토를 요청","","1월 12일"],["점검","서버 상태 확인","박세찬",""]]
T['two lines']=(plain(long),[100,170,90,100],[30,50,30,50,30],False,long)
tt=[["교시","월","화","수","목","금"],["1교시","","자료구조","","자료구조",""],["2교시","운영체제","","확률통계","","영어회화"],["3교시","운영체제","","","세미나",""],["4교시","","데이터베이스","","","캡스톤"]]
T['timetable']=(plain(tt),[70]+[110]*5,[30]*5,True,tt)
nohead=[["","가","나",""],["다","","라","마"],["","바","","사"],["아","자","",""]]
T['no full row']=(plain(nohead),[60]*4,[28]*4,False,nohead)
titled=[(0,0,4,1,"2026년 4분기 부서별 실적 정리표")]+[(r+1,c,1,1,t) for r,row in enumerate(web[:4]) for c,t in enumerate(row)]
T['title']=(titled,[90,130,120,70],[30]*5,False,[["2026년 4분기 부서별 실적 정리표","","",""]]+web[:4])
num=[["항목","수량","금액"],["사과","3","12,000"],["배","","9,500"],["감","12",""],["귤","150","4,000"]]
T['wide numbers']=(plain(num),[160,160,160],[28]*5,False,num)
wrap=[["과목","설명"],["수학","미적분과\n선형대수를\n다룹니다"],["영어","읽기"],["국어","쓰기와\n말하기"]]
T['two columns']=(plain(wrap),[90,150],[30,62,30,46],False,wrap)
if __name__=='__main__':
    for n,(cells,ws,hs,ce,exp) in T.items():
        good=0
        for seed in range(40):
            got=rows(draw(cells,ws,hs,ce,seed=seed)); good+=got==exp
        print(n,good,'/40')
        if good<40:
            for r in got: print('   ',r)
