"""Enumerate declared loader dependencies from official x64 release images (no executable launches)."""
from pathlib import Path
from struct import unpack_from as read
import json, hashlib, collections
import sys
app=Path(sys.argv[1])
dest=Path(sys.argv[2])
inventory=json.loads((app/'inventory.json').read_bytes())
apis={}
for name,h in inventory.items():
    if not name.endswith('.exe'): continue
    data=(app/name).read_bytes()
    assert hashlib.sha256(data).hexdigest()==h
    def num(at,fmt='I'):return read('<'+fmt,data,at)[0]
    def string(at):return data[at:data.index(b'\0',at)].decode('ascii')
    pe=num(60)
    assert data[pe:pe+6]==b'PE\0\0d\x86' and num(pe+24,'H')==0x20b
    sec=pe+24+num(pe+20,'H')
    sections=[read('<IIII',data,sec+n*40+8) for n in range(num(pe+6,'H'))]
    def pos(rva):
        for size,r,rawsize,fileoff in sections:
            if r<=rva<r+rawsize:return fileoff+rva-r
        raise ValueError((name,rva))
    directories=pe+24+112
    dlls=collections.defaultdict(set)
    for idx in (1,13):
        rva=num(directories+idx*8)
        if not rva:continue
        cursor=pos(rva)
        while True:
            if idx==1:
                thunk,_,_,dll,iat=read('<5I',data,cursor);cursor+=20
            else:
                flags,dll,_,iat,thunk,_,_,_=read('<8I',data,cursor);cursor+=32
                assert not dll or flags&1
            if not dll:break
            dllname=string(pos(dll)).lower()
            assert dllname.endswith('.dll') and all(c.isalnum() or c in '-_.' for c in dllname)
            items=dlls[('delay:' if idx==13 else '')+dllname]
            j=pos(thunk or iat)
            while num(j,'Q'):
                entry=num(j,'Q');j+=8
                items.add('#'+str(entry&65535) if entry>>63 else string(pos(entry+2)))
    clr=bool(num(directories+14*8))
    assert dlls or clr,name
    apis[name]={dll:sorted(items) for dll,items in sorted(dlls.items())}
    print(name, len(dlls),sum(map(len,dlls.values())), 'CLR' if clr else 'native')
assert len(apis)==22, sorted(apis)
flat=sorted(set(dll for record in apis.values() for dll in record))
print('DLLs',len(flat),'symbols',len({(d,n) for r in apis.values() for d,syms in r.items() for n in syms}))
print(', '.join(flat))
dest.write_text(json.dumps(apis,ensure_ascii=True,separators=(',',':')),encoding='ascii')
