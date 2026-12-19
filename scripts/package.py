"""Build an ad-hoc test IPA from a reviewed Facebook 579.0.0 or 590.1.0 input, on macOS."""
import hashlib, os, plistlib, shutil, struct, subprocess, sys, tempfile, zipfile
from pathlib import Path
source=Path(sys.argv[1]).resolve()
dest=Path(sys.argv[2]).resolve()
library=Path(__file__).resolve().parent.parent/'build/ReelKit.dylib'
supported={
    'a0efb3c0b3344e7a76ed4e9f7d01132f8bc4218058efedfcfa3269d7aaa3e9eb': '1068430959',
    'd71dbd156a190d1b39b58fafc863dcf5f4bbe0351a9efd75dd9470e30ec6c99e': '1136033637',
}
root='Payload/Facebook.app/'
def check(value,label):
    if not value: raise ValueError(label)
def run(*args):
    return subprocess.run(args,check=True,stdout=subprocess.PIPE,text=True).stdout
def digest(path):
    with path.open('rb') as fp:
        h=hashlib.sha256()
        for chunk in iter(lambda: fp.read(1024*1024),b''):h.update(chunk)
        return h.hexdigest()
check(not dest.exists() and dest.suffix=='.ipa','choose a new .ipa file')
source_hash=digest(source)
check(source_hash in supported,'input is not a reviewed Facebook 579.0.0 or 590.1.0 archive')
expected_build=supported[source_hash]
run('codesign','--verify','--strict',library)
with tempfile.TemporaryDirectory(dir=dest.parent) as folder, zipfile.ZipFile(source) as z:
    base=Path(folder);app=base/root
    for i in z.infolist():
        path=base/i.filename
        check(base in path.resolve().parents and i.external_attr>>28!=10,'unsafe entry')
        if i.is_dir(): path.mkdir(exist_ok=True,parents=True); continue
        path.parent.mkdir(exist_ok=True,parents=True)
        with z.open(i) as src, path.open('xb') as out:shutil.copyfileobj(src,out)
        path.chmod((i.external_attr>>16)&0o777 or 0o644)
    info=plistlib.loads((app/'Info.plist').read_bytes())
    check(info['CFBundleVersion']==expected_build and 'audio' in info['UIBackgroundModes'],'wrong build')
    main=app/'Facebook'
    data=bytearray(main.read_bytes())
    check(data[:8]==bytes.fromhex('cffaedfe0c000001'),'not arm64')
    count,size=struct.unpack_from('<II',data,16)
    cursor=32;first=None;plain=False
    for k in range(count):
        cmd,length=struct.unpack_from('<II',data,cursor)
        if cmd==0x2c: plain=struct.unpack_from('<I',data,cursor+16)[0]==0
        if cmd==25 and data[cursor+8:cursor+15]==b'__TEXT\0':
            first=struct.unpack_from('<I',data,cursor+72+48)[0]
        cursor+=length
    check(plain and cursor==32+size,'unsupported executable')
    name=b'@rpath/ReelKit.dylib\0'
    length=(24+len(name)+7)&~7
    check(first and cursor+length<=first and not any(data[cursor:cursor+length]),'no header padding')
    check(name not in data,'already includes ReelKit')
    data[cursor:cursor+length]=(struct.pack('<6I',12,length,24,2,0,0)+name).ljust(length,b'\0')
    struct.pack_into('<II',data,16,count+1,size+length)
    main.write_bytes(data)
    target=app/'Frameworks'/library.name
    shutil.copy2(library,target)
    run('codesign','--force','--sign','-','--timestamp=none',app)
    run('codesign','--verify','--strict',app)
    run('codesign','--verify','--strict',target)
    check(run('otool','-L',main).count('@rpath/ReelKit.dylib')==1,'missing dependency')
    check('@executable_path/Frameworks' in run('otool','-l',main),'rpath missing')
    output=base/'output.ipa'
    with zipfile.ZipFile(output,'w',zipfile.ZIP_DEFLATED,compresslevel=5) as out:
        for p in sorted((base/'Payload').rglob('*')):
            out.write(p,p.relative_to(base).as_posix())
    with zipfile.ZipFile(output) as out:
        check(out.testzip() is None,'bad CRC')
        check(out.read(root+'Frameworks/ReelKit.dylib')==library.read_bytes(),'library mismatch')
        check(out.read(root+'Facebook')==main.read_bytes(),'main mismatch')
        originals={i.filename:i.CRC for i in z.infolist() if not i.is_dir() and i.filename.startswith('Payload/')}
        changes=[p for p,crc in originals.items() if out.getinfo(p).CRC!=crc]
        check(set(changes)=={root+'Facebook',root+'_CodeSignature/CodeResources'},changes)
        check({i.filename for i in out.infolist() if not i.is_dir()}-originals.keys()=={root+'Frameworks/ReelKit.dylib'},'extra files')
        print('CRC OK. Modified:',changes,'Added: ReelKit.dylib')
    os.link(output,dest)
print(dest.name,dest.stat().st_size,digest(dest))
