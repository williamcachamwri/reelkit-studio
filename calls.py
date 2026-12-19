"""arm64 selector stubs for this FBSharedFramework build only."""
import mmap,struct,sys
f=open(sys.argv[1],'rb')
b=mmap.mmap(f.fileno(),0,access=mmap.ACCESS_READ)
def word(a):return struct.unpack_from('<I',b,a)[0]
def name(a):
 p=word(a)
 return b[p:b.find(b'\0',p,p+300)] if 0<p<len(b)-300 and b.find(b'\0',p,p+300)>0 else b''
for span in sys.argv[2:]:
 start,n=(int(v,0) for v in span.split(':'))
 for a in range(start,start+n,4):
  x=word(a)
  if x>>26 not in [5,37]:continue
  t=a+(((x&0x3ffffff)^0x2000000)-0x2000000)*4
  if not 0x55ba578<=t<0x57290d0:continue
  v=word(t)
  p=(t&~4095)+(((v>>29&3)|(v>>3&0x1ffffc))<<12)+(word(t+4)>>10&4095)*8
  if 0<=p<len(b)-4: print(hex(a),name(p).decode('utf8','replace'))
