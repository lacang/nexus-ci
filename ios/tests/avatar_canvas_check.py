#!/usr/bin/env python3
"""Independent local alpha-canvas geometry check; no provider or Swift execution."""
from PIL import Image,ImageDraw
import math
def rect(sw,sh,w,h,direction):
    fx=.68 if direction in ("left","right") else (.76 if direction=="center" else .96)
    fy=.68 if direction in ("top","bottom") else (.76 if direction=="center" else .96)
    scale=min(1,w*fx/sw,h*fy/sh)
    cw=max(1,math.floor(sw*scale));ch=max(1,math.floor(sh*scale))
    x=(w-cw)//2;y=(h-ch)//2
    if direction=="left":x=w-cw
    if direction=="right":x=0
    if direction=="top":y=0
    if direction=="bottom":y=h-ch
    return x,y,cw,ch
for w,h in [(1024,1024),(1536,1024),(1024,1536)]:
    for direction in ("center","left","right","top","bottom"):
        x,y,cw,ch=rect(500,320,w,h,direction)
        assert cw<=500 and ch<=320 and 0<=x<=w-cw and 0<=y<=h-ch
        # translate the CoreGraphics lower-left coordinate into PIL top-left.
        py=h-y-ch
        canvas=Image.new("RGBA",(w,h))
        original=Image.new("RGBA",(cw,ch),(224,98,40,255))
        canvas.paste(original,(x,py))
        mask=Image.new("RGBA",(w,h))
        edge=round(min(8,min(cw,ch)*.08))
        ImageDraw.Draw(mask).rectangle((x+edge,py+edge,x+cw-edge-1,py+ch-edge-1),fill=(255,255,255,255))
        alpha=mask.getchannel("A")
        assert alpha.getextrema()==(0,255)
        assert mask.getpixel((x+cw//2,py+ch//2))[3]==255
        assert canvas.getpixel((x+cw//2,py+ch//2))[3]==255
        if direction=="left":assert x+cw==w
        elif direction=="right":assert x==0
        elif direction=="top":assert y==0
        elif direction=="bottom":assert y+ch==h
        print("PASS",str(w)+"x"+str(h),direction,"canvas/mask",canvas.size,alpha.getbbox())
print("15/15 offline equivalent layout/alpha checks; actual CGImage iOS test pending")
