import re,sys,collections
# the main thread's busy part of a `sample` file: inclusive by symbol, AOM's own first
lines=open(sys.argv[1],errors='replace').read().split('\n'); top=int(sys.argv[2])
out=[];on=False
for l in lines:
    if 'Main Thread' in l or 'com.apple.main-thread' in l:
        on=True
    elif on and re.match(r'^    \d+ Thread',l): break
    if on:
        m=re.match(r'^(    [+!:| ]*)(\d+) (.*)$',l)
        if m: out.append((len(m.group(1)),int(m.group(2)),m.group(3)))
if not out: print('no main thread'); print('\n'.join(lines[:60])); sys.exit()
def name(t): return re.sub(r'  \(in ([^)]*)\).*',r' <\1>',t)
total=out[0][1]; stack=[]; inc=collections.Counter(); wait=0; own=collections.Counter()
nodes=[(d,c,name(t)) for d,c,t in out]
for i,(d,c,n) in enumerate(nodes):
    while stack and stack[-1][0]>=d: stack.pop()
    if n not in [s[1] for s in stack]: inc[n]+=c
    if n.startswith('mach_msg2_trap') and any('ServiceMachPort' in s[1] for s in stack): wait+=c
    stack.append((d,n))
print('samples',total,'waiting',wait,'busy',total-wait)
def isown(n): return n.endswith('<AllOfMacOSPackageTests>') or 'AllOfMacOS' in n
k=0
print('--- AOM')
for n,c in inc.most_common():
    if isown(n) and c>=3: print('%6d %s'%(c,n[:210])); k+=1
    if k>=top: break
print('--- macOS')
k=0
for n,c in inc.most_common():
    if not isown(n): print('%6d %s'%(c,n[:170])); k+=1
    if k>=90: break
