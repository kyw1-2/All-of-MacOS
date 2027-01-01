import re,sys,collections
# the main thread's part of a `sample` file as a tree: what takes less than a share is left out, straight runs are one line
lines=open(sys.argv[1],errors='replace').read().split('\n'); limit=int(sys.argv[2]) if len(sys.argv)>2 else 260
out=[];on=False
for l in lines:
    if 'Main Thread' in l or 'com.apple.main-thread' in l: on=True
    elif on and re.match(r'^    \d+ Thread',l): break
    if on:
        m=re.match(r'^(    [+!:| ]*)(\d+) (.*)$',l)
        if m: out.append((len(m.group(1)),int(m.group(2)),re.sub(r'  \(in ([^)]*)\).*',r' <\1>',m.group(3))))
if not out: print('no main thread'); print('\n'.join(lines[:40])); sys.exit()
total=out[0][1]
# nodes
root=None; stack=[]; nodes=[]
class N: pass
for d,c,t in out:
    n=N(); n.d=d; n.c=c; n.t=t; n.k=[]
    while stack and stack[-1].d>=d: stack.pop()
    if stack: stack[-1].k.append(n)
    else: root=root or n
    stack.append(n); nodes.append(n)
wait=sum(n.c for n in nodes if n.t.startswith('mach_msg2_trap'))
print('samples',total,'waiting',wait,'busy',total-wait)
floor=max(3,(total-wait)*0.02); count=0
skip=re.compile(r'XCT|xctest|dyld|__invoking|NSInvocation')
def show(n,level):
    global count
    chain=[n]
    while True:
        big=[k for k in chain[-1].k if k.c>=floor]
        if len(big)==1 and big[0].c>=chain[-1].c*0.93: chain.append(big[0])
        else: break
    names=[x.t for x in chain if not skip.search(x.t)]
    if names:
        keep=names if len(names)<=5 else names[:2]+['…']+names[-3:]
        print('%s%d %s'%('  '*level,n.c,' > '.join(x[:95] for x in keep))); count+=1
    if count>limit: return
    for k in sorted(chain[-1].k,key=lambda k:-k.c):
        if k.c>=floor and not k.t.startswith('__CFRunLoopServiceMachPort'): show(k,level+1)
show(root,0)
inc=collections.Counter()
def walk(n,seen):
    new=n.t not in seen
    if new: inc[n.t]+=n.c; seen=seen|{n.t}
    for k in n.k: walk(k,seen)
sys.setrecursionlimit(100000); walk(root,frozenset())
print('--- by name')
k=0
for t,c in inc.most_common():
    if skip.search(t) or c<floor/2: continue
    print('%6d %s'%(c,t[:170])); k+=1
    if k>220: break
