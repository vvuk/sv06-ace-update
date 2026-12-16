# Compare arm64 machine code of named functions between two kernel Images, masking PC-relative immediates.
# usage: cmpfuncs.py sovolImage sovolKallsyms ourImage ourSystem.map < names
import sys, struct
BASE=0xffffffc008000000
def load_map(p):
    syms=[]
    for l in open(p):
        f=l.split()
        if len(f)>=3 and f[1] in 'tTwW': syms.append((int(f[0],16),f[2]))
    syms.sort(); addr={}; size={}
    for i,(a,n) in enumerate(syms):
        if n in addr: addr[n]=None; continue   # ambiguous static name
        addr[n]=a
        nxt=next((b for b,_ in syms[i+1:] if b>a), a)
        size[n]=nxt-a
    return addr,size
def words(img,a,sz):
    o=a-BASE; return struct.unpack('<%dI'%(sz//4), img[o:o+sz])
def mask(w):
    if (w & 0x7c000000)==0x14000000: return w & 0xfc000000          # b / bl
    if (w & 0x1f000000)==0x10000000: return w & 0x9f00001f          # adr / adrp
    if (w & 0xff000010)==0x54000000: return w & 0xff00001f          # b.cond
    if (w & 0x7e000000)==0x34000000: return w & 0xff00001f          # cbz/cbnz
    if (w & 0x7e000000)==0x36000000: return w & 0xfff8001f          # tbz/tbnz
    if (w & 0x3b000000)==0x18000000: return w & 0xff00001f          # ldr literal
    if (w & 0xffc00000)==0x91000000: return w & 0xffc003ff          # add imm (lo12 of adrp pairs)
    return w
si=open(sys.argv[1],'rb').read(); sa,ss=load_map(sys.argv[2])
oi=open(sys.argv[3],'rb').read(); oa,os_=load_map(sys.argv[4])
same=diff=skip=0
for n in sys.stdin:
    n=n.strip()
    if not sa.get(n) or not oa.get(n): skip+=1; continue
    if ss[n]!=os_[n]: diff+=1; print('SIZE ',n,ss[n],os_[n]); continue
    a=[mask(w) for w in words(si,sa[n],ss[n])]; b=[mask(w) for w in words(oi,oa[n],os_[n])]
    nd=sum(x!=y for x,y in zip(a,b))
    if nd: diff+=1; print('CODE ',n,nd,'of',len(a))
    else: same+=1
print(f'identical={same} differ={diff} skipped={skip}')
