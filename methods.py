"""List Objective-C methods from FBSharedFramework arm64, build 1068430959 only."""
import sys,struct,mmap,re
f=open(sys.argv[1],'rb')
b=mmap.mmap(f.fileno(),0,access=mmap.ACCESS_READ)
def ptr(i):return struct.unpack_from('<Q',b,i)[0]&0xffffffff
def u(i):return struct.unpack_from('<I',b,i)[0]
def rel(i):return i+struct.unpack_from('<i',b,i)[0]
def s(i):
 end=b.find(b'\0',i,i+1024)
 return b[i:end].decode('utf8','replace') if end>=i else ''
off=32
for _ in range(u(16)):
 if u(off)==25:
  for j in range(u(off+64)):
   a=off+72+80*j
   if b[a:a+16]==b'__objc_classlist':start=u(a+48); size=ptr(a+40)
 off+=u(off+4)
for i in range(start,start+size,8):
 c=ptr(i)
 for sign in '-+':
  ro=ptr(c+32)&~7
  name=s(ptr(ro+24))
  if not re.search(sys.argv[2],name):break
  m=ptr(ro+32)
  if m:
   flags=u(m)
   for j in range(u(m+4)):
    pos=m+8+j*(flags&65532)
    if flags>>31:
     key=rel(pos) if flags&0x40000000 else ptr(rel(pos))
     types=rel(pos+4);imp=rel(pos+8)
    else:key=ptr(pos);types=ptr(pos+8);imp=ptr(pos+16)
    if len(sys.argv)<4 or re.search(sys.argv[3],s(key)):
     print(name,sign,s(key),s(types),hex(imp))
  c=ptr(c)
