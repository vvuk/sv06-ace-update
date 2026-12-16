# Map kernel source files to the CONFIG_ options that build them, by walking Kbuild Makefiles.
import sys, os, re
from functools import lru_cache
src = sys.argv[1]
def mk(d):
    for n in ('Makefile','Kbuild'):
        p=os.path.join(src,d,n)
        if os.path.exists(p):
            t=open(p,errors='replace').read().replace('\\\n',' ')
            return t.split('\n')
    return []
@lru_cache(None)
def resolve(d, obj):
    """configs needed for d/obj (obj like 'foo.o' or 'sub/')"""
    out=set(); found=False
    for line in mk(d):
        m=re.match(r'\s*([\w\-\$\(\)]+)\s*[:+]?=\s*(.*)',line)
        if not m: continue
        lhs,rhs=m.group(1),m.group(2).split()
        if obj not in rhs: continue
        found=True
        c=re.match(r'obj-\$\((CONFIG_\w+)\)',lhs)
        if c: out.add(c.group(1)); out|=dirconf(d); continue
        if lhs in ('obj-y','lib-y','core-y'): out|=dirconf(d); continue
        c=re.match(r'([\w\-]+?)-(y|objs|\$\((CONFIG_\w+)\))$',lhs)
        if c:
            if c.group(3): out.add(c.group(3))
            if c.group(1)!='obj' and c.group(1)+'.o'!=obj: out|=resolve(d, c.group(1)+'.o')
            elif c.group(1)+'.o'==obj: out|=dirconf(d)
    return frozenset(out) if found else frozenset(['?'+d+'/'+obj])
@lru_cache(None)
def dirconf(d):
    if d in ('drivers','fs','net','kernel','mm','lib','crypto','block','security','sound') or '/' not in d: return frozenset()
    parent,base=d.rsplit('/',1)
    return resolve(parent, base+'/')
cnt={}
for f in sys.stdin:
    f=f.strip(); d,b=f.rsplit('/',1)
    for c in resolve(d, b[:-2]+'.o'): cnt[c]=cnt.get(c,0)+1
for c,n in sorted(cnt.items(), key=lambda x:-x[1]): print(n,c)
