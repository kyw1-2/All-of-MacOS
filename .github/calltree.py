import re,sys
# the main thread's call tree of a `sample` file, only what took at least <min> samples; chains of one child are folded
lines=open(sys.argv[1],errors='replace').read().split('\n'); least=int(sys.argv[2])
out=[];on=False
for l in lines:
    if 'Main Thread' in l or 'com.apple.main-thread' in l: on=True
    elif on and re.match(r'^    \d+ Thread',l): break
    if on:
        m=re.match(r'^(    [+!:| ]*)(\d+) (.*)$',l)
        if m: out.append([len(m.group(1)),int(m.group(2)),re.sub(r'  \(in ([^)]*)\).*',r' <\1>',m.group(3))])
kids={};stack=[];root=None
for i,(d,c,n) in enumerate(out):
    while stack and out[stack[-1]][0]>=d: stack.pop()
    if stack: kids.setdefault(stack[-1],[]).append(i)
    else: root=i if root is None else root
    stack.append(i)
count=[0]
def show(i,depth,last):
    d,c,n=out[i]; big=[k for k in kids.get(i,[]) if out[k][1]>=least]
    while len(big)==1 and out[big[0]][1]>=0.97*c and 'AllOfMacOS' not in n and not re.search(r'(layout|render|update|sizeThatFits|flush)',n,re.I):
        i=big[0]; d,c,n=out[i]; big=[k for k in kids.get(i,[]) if out[k][1]>=least]
    count[0]+=1
    if count[0]>700: return
    print('%s%d %s'%('.'*min(depth,60),c,n[:150]))
    for k in big: show(k,depth+1,n)
sys.setrecursionlimit(100000)
if root is not None: show(root,0,'')
