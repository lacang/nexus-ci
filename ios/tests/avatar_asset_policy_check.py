#!/usr/bin/env python3
"""Independent fixture model for geometry-only OBJ boundary policy.
Native implementation regression lives in AvatarAssetCheck.swift. This script
does not claim to execute Swift or SceneKit.
"""
import math
import os
import sys
import tempfile
from pathlib import Path
MAX_BYTES=512*1024;MAX_V=12000;MAX_F=24000
TETRA="v 0 0 0\nv 1 0 0\nv 0 1 0\nv 0 0 1\nf 1 3 2\nf 1 2 4\nf 1 4 3\nf 2 3 4"
QUAD="o original\nv 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 1 1\nvt 0 1\nvn 0 0 1\nf 1/1/1 2/2/1 3/3/1 4/4/1"
def number(s):
    a=float(s);assert math.isfinite(a) and abs(a)<=1e5
    return a
def reject(*a):raise AssertionError(a)
def parse(raw):
    assert 0<len(raw)<=MAX_BYTES and b"\0" not in raw
    lines=raw.decode("utf-8").splitlines()
    assert len(lines)<=45000
    verts=[];faces=[];uv=norm=0
    for line in lines:
        assert len(line.encode())<=512
        f=line.split("#",1)[0].split()
        if not f:continue
        op=f[0]
        if op=="v":
            assert len(f)==4 and len(verts)<MAX_V
            verts.append(tuple(map(number,f[1:])))
        elif op=="vt":
            assert len(f) in(3,4) and uv<MAX_V
            list(map(number,f[1:]));uv+=1
        elif op=="vn":
            assert len(f)==4 and norm<MAX_V
            list(map(number,f[1:]));norm+=1
        elif op in("o","g","s"):
            assert all("/" not in x and "\\" not in x and ":" not in x and x!=".." for x in f[1:])
        elif op=="f":
            assert len(f) in(4,5) and len(faces)+len(f)-3<=MAX_F
            ids=[]
            for token in f[1:]:
                p=token.split("/")
                assert 1<=len(p)<=3 and 0<int(p[0])<=len(verts)
                if len(p)>=2 and p[1]:assert 0<int(p[1])<=uv
                elif len(p)==2:reject()
                if len(p)==3:assert 0<int(p[2])<=norm
                ids.append(int(p[0])-1)
            assert len(set(ids))==len(ids)
            faces.extend((ids[0],ids[k],ids[k+1]) for k in range(1,len(ids)-1))
        else:reject(op)
    assert len(verts)>=3 and faces and len(set(sum((list(f) for f in faces),[])))==len(verts)
    spans=[max(v[j] for v in verts)-min(v[j] for v in verts)for j in range(3)]
    extent=max(spans);assert extent>1e-5
    def sub(a,b):return tuple((x-y)*1.72/extent for x,y in zip(a,b))
    for a,b,c in faces:
        x,y=sub(verts[b],verts[a]),sub(verts[c],verts[a])
        z=(x[1]*y[2]-x[2]*y[1],x[2]*y[0]-x[0]*y[2],x[0]*y[1]-x[1]*y[0])
        assert sum(q*q for q in z)>1e-14
    return len(verts),len(faces)

assert parse(TETRA.encode())==(4,4)
assert parse(QUAD.encode())==(4,2)
cases={
    "oversize":b"A"*(MAX_BYTES+1),"NUL":b"\0a",
    "material path":(TETRA+"\nmtllib ../../secret.mtl").encode(),
    "metadata path":(TETRA+"\no ../secret").encode(),
    "material":(TETRA+"\nusemtl other").encode(),
    "nonfinite":TETRA.replace("v 1 0 0","v nan 0 0").encode(),
    "large":TETRA.replace("v 1 0 0","v 9999999 0 0").encode(),
    "negative":TETRA.replace("f 1 3 2","f -1 3 2").encode(),
    "overflow":TETRA.replace("f 1 3 2","f 2147483648 3 2").encode(),
    "duplicate":TETRA.replace("f 1 3 2","f 1 1 2").encode(),
    "orphan":(TETRA+"\nv 2 2 2").encode(),
    "collinear":b"v 0 0 0\nv 1 0 0\nv 2 0 0\nf 1 2 3",
    "missing uv":QUAD.replace("1/1/1","1/9/1").encode(),
    "long line":(TETRA+"\n#"+513*"x").encode()
}
for k,v in cases.items():
    try:parse(v)
    except (AssertionError,ValueError,UnicodeError,OverflowError):print("PASS reject",k)
    else:raise AssertionError("accepted "+k)
with tempfile.TemporaryDirectory() as temp:
    file=Path(temp)/"valid.obj";file.write_text(TETRA)
    link=Path(temp)/"link.obj";link.symlink_to(file)
    try:fd=os.open(link,os.O_RDONLY|os.O_NOFOLLOW)
    except OSError:print("PASS local no-follow primitive")
    else:os.close(fd);raise AssertionError("symlink unexpectedly opened")
print("PASS 2 valid fixtures, 14 malformed cases, local no-follow; Swift native parser test remains to run")
