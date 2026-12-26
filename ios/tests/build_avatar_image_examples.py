#!/usr/bin/env python3
"""Build an original offline atlas of eight illustrative template guides.
No model calls, source photos, copied characters, or simulated paid outputs.
Tile positions extend the existing 4×5 atlas layout. Requires Pillow.
python3 ios/tests/build_avatar_image_examples.py ios/App/atlas6.jpg
"""
from PIL import Image,ImageDraw
import math,sys,random
S=3; W=240
def rr(d,box,r,fill,outline=None,w=1): d.rounded_rectangle(tuple(round(x*S) for x in box),radius=round(r*S),fill=fill,outline=outline,width=w*S)
def el(d,box,fill,outline=None,w=1): d.ellipse(tuple(round(x*S) for x in box),fill=fill,outline=outline,width=w*S)
def line(d,p,fill,w=1): d.line([(round(x*S),round(y*S)) for x,y in p],fill=fill,width=w*S,joint="curve")
def poly(d,p,fill,outline=None):d.polygon([(round(x*S),round(y*S)) for x,y in p],fill=fill,outline=outline)
def arc(d,box,a,b,fill,w=1):d.arc(tuple(round(x*S) for x in box),a,b,fill=fill,width=w*S)
def bg(a,b):
    i=Image.new("RGB",(W*S,W*S));p=i.load()
    ac=tuple(int(a[j:j+2],16) for j in (1,3,5));bc=tuple(int(b[j:j+2],16) for j in (1,3,5))
    for y in range(W*S):
        t=y/(W*S-1); c=tuple(int(x*(1-t)+z*t) for x,z in zip(ac,bc))
        for x in range(W*S):p[x,y]=c
    return i,ImageDraw.Draw(i)
def star(d,cx,cy,r,col,inner=.42,n=5):
    poly(d,[(cx+math.sin(i*math.pi/n)*r*(1 if i%2==0 else inner),cy-math.cos(i*math.pi/n)*r*(1 if i%2==0 else inner))for i in range(n*2)],col)
def face(d,cx,cy,scale=1,mood=0,view=0):
    # One distinctive original character design: dark teal bob, warm skin, coral accent.
    def b(x0,y0,x1,y1):return(cx+x0*scale,cy+y0*scale,cx+x1*scale,cy+y1*scale)
    hair="#253c43";skin="#f0c6a6";dark="#263239";blush="#da927f";shirt="#e48e79"
    el(d,b(-28,-28,28,27),hair)
    el(d,b(-25,-6,25,22),skin)
    el(d,b(-27,-3,-18,13),skin);el(d,b(18,-3,27,13),skin)
    # asymmetrical fringe gives a consistent readable silhouette
    poly(d,[(cx+x*scale,cy+y*scale)for x,y in [(-25,-9),(-24,-23),(-8,-27),(12,-24),(25,-8),(15,-12),(6,-15),(-3,-7),(-15,-12)]],hair)
    rr(d,b(-8,19,8,30),4,skin)
    rr(d,b(-24,27,24,42),11,shirt)
    off=4*view
    for side in(-1,1):
        ex=side*9+off
        if mood==1:line(d,[(cx+(ex-5)*scale,cy-1*scale),(cx+ex*scale,cy-5*scale),(cx+(ex+5)*scale,cy-1*scale)],dark,2)
        elif mood==2:el(d,b(ex-4,-5,ex+4,5),dark);el(d,b(ex-1,-3,ex+1,-1),"#fff")
        elif mood==4:line(d,[(cx+(ex-5)*scale,cy*1),(cx+(ex+5)*scale,cy-1*scale)],dark,2)
        else:el(d,b(ex-3,-4,ex+3,4),dark);el(d,b(ex-1,-3,ex+.5,-1),"#fff")
        el(d,b(ex-7,5,ex-2,8),blush)
    if mood in(1,3):arc(d,b(-5,2,5,13),0,180,dark,2)
    elif mood==2:el(d,b(-3,7,3,14),dark)
    elif mood==4:line(d,[(cx-4*scale,cy+10*scale),(cx+4*scale,cy+10*scale)],dark,2)
    elif mood==5:arc(d,b(-4,10,4,18),180,360,dark,2)
    else:arc(d,b(-4,5,4,12),0,180,dark,1)

def reaction():
    im,d=bg("#f5e5ec","#d8cde8")
    fills=["#f6ccec","#f1e5b6","#c8e7e3","#e6d1f6"]
    for i,(cx,cy) in enumerate([(62,63),(178,63),(62,176),(178,176)]):
        rr(d,(cx-50,cy-48,cx+50,cy+48),11,fills[i],"#606078",1)
        face(d,cx,cy-9,.87,[0,1,2,3][i])
        for k in range(3):star(d,cx+25+k*4,cy-31+k*5,4,"#e57d5e",.3,4)
    return im
def badges():
    im,d=bg("#f2e6d6","#ddcbbb")
    for i,(cx,cy,r,col) in enumerate([(62,65,39,"#3d6674"),(169,59,36,"#a95654"),(53,162,31,"#425c8d"),(128,149,39,"#63846e"),(188,185,30,"#885d91")]):
        el(d,(cx-r+3,cy-r+5,cx+r+3,cy+r+5),"#ab9e8c")
        el(d,(cx-r,cy-r,cx+r,cy+r),"#b1945e")
        el(d,(cx-r+4,cy-r+4,cx+r-4,cy+r-4),col,"#e9d5a5",2)
        arc(d,(cx-r+8,cy-r+8,cx+r-8,cy+r-8),205,310,"#ffffff",2)
        if i==0:
            poly(d,[(cx-r*.60,cy+r*.43),(cx-r*.12,cy-r*.43),(cx+r*.17,cy+r*.08),(cx+r*.43,cy-r*.18),(cx+r*.69,cy+r*.43)],"#e8d197")
            el(d,(cx+8,cy-20,cx+17,cy-11),"#f8e7b1")
        elif i==1:star(d,cx,cy,r*.57,"#ead4ad")
        elif i==2:
            for j in range(3):arc(d,(cx-r*.65,cy-r*.46+j*8,cx+r*.65,cy+r*.08+j*8),0,180,"#f7e3b5",3)
        elif i==3:
            line(d,[(cx-8,cy+16),(cx+9,cy-17)],"#ead4aa",3)
            el(d,(cx-21,cy-8,cx+1,cy+8),"#ead4aa");el(d,(cx,cy-17,cx+20,cy-2),"#ead4aa")
        else:
            poly(d,[(cx,cy-16),(cx+15,cy),(cx,cy+16),(cx-15,cy)],"#e9d2aa")
    return im
def doodle():
    im,d=bg("#f8edd5","#f4e0c4")
    rng=random.Random(42)
    for i,(cx,cy,rx,ry,col) in enumerate([(60,52,43,30,"#e86b6d"),(169,57,41,33,"#f0b750"),(75,156,51,42,"#72a598"),(174,169,37,43,"#7d7ab3")]):
        pts=[(cx+rx*math.cos(t)*(1+.12*math.sin(3*t)),cy+ry*math.sin(t)*(1+.17*math.cos(4*t)))for t in [j*2*math.pi/90 for j in range(90)]]
        poly(d,pts,col);line(d,pts+[pts[0]],"#3b3535",2)
        if i%2==0:
            for dx in(-12,10):el(d,(cx+dx-3,cy-7,cx+dx+3,cy-1),"#3b3535")
            arc(d,(cx-13,cy-2,cx+11,cy+14),0,180,"#3b3535",2)
        else:star(d,cx,cy,14,"#fff1d1",.42,4)
    for k in range(15):
        x,y=rng.randrange(12,226),rng.randrange(15,226)
        if 88<y<125:line(d,[(x,y),(x+5,y+8),(x+11,y+3)],"#4b5260",2)
    arc(d,(91,77,151,161),40,300,"#383535",2)
    return im
def person(d,cx,ground,s=1,turn=0,pose=0):
    # original neutral adult illustration for design/asset-layout examples
    hair="#203d42";skin="#f0c6a6";coat="#337c83";pants="#3c4c61";shoe="#6c534c"
    def P(x,y):return(cx+x*s,ground+y*s)
    def B(x0,y0,x1,y1):return (*P(x0,y0),*P(x1,y1))
    if pose==1: legs=[((-6,-66),(-15,-32),(-22,-2)),((6,-66),(15,-34),(26,-6))];arms=[((-15,-111),(-29,-83),(-39,-61)),((15,-111),(28,-132),(30,-159))]
    elif pose==2:legs=[((-6,-66),(-24,-38),(-25,-4)),((6,-66),(19,-40),(39,-10))];arms=[((-15,-111),(-34,-93),(-45,-76)),((15,-111),(30,-83),(43,-87))]
    else:legs=[((-6,-66),(-8,-32),(-9,-3)),((6,-66),(8,-32),(9,-3))];arms=[((-15,-111),(-21,-84),(-20,-63)),((15,-111),(21,-84),(20,-63))]
    for j in legs:
        line(d,[P(*g)for g in j],pants,max(2,int(9*s)))
        x,y=j[-1];rr(d,B(x-7,y-3,x+8,y+3),2,shoe)
    for a in arms:
        line(d,[P(*g)for g in a],coat,max(2,int(8*s)))
        x,y=a[-1];el(d,B(x-5,y-5,x+5,y+6),skin)
    width=11 if turn==1 else 18
    poly(d,[P(-width,-116),P(width,-116),P(width+3,-69),P(-width-3,-69)],coat)
    line(d,[P(-width-1,-76),P(width+1,-76)],"#24494e",1)
    if turn!=2:line(d,[P(2,-111),P(2,-75)],"#9ec6c1",1)
    rr(d,B(-5,-127,5,-114),3,skin)
    el(d,B(-17,-158,17,-123),hair)
    if turn!=2:
        el(d,B(-14 if turn==0 else -8,-147,14,-123),skin)
        poly(d,[P(-14,-143),P(-16,-153),P(0,-158),P(14,-151),P(11,-143),P(-1,-148)],hair)
        if turn==0:
            for x in [-6,6]:el(d,B(x-1,-139,x+1,-136),"#20373b")
        else:el(d,B(7,-139,9,-136),"#20373b")
        line(d,[P(-2,-129),P(4,-129)],"#b47766",1)
def guide(d,y):
    for x in range(20,221,8):line(d,[(x,y),(x+4,y)],"#c6c6b8",1)
def turnaround():
    im,d=bg("#e6e3d9","#f3f1e7")
    for y in (35,77,130,188,218):guide(d,y)
    for i,cx in enumerate([48,120,192]):person(d,cx,213,1.15,i,0)
    return im
def garment(d,cx,y,s,view):
    def p(x,z):return(cx+x*s,y+z*s)
    width=15 if view==1 else 25; cloth="#cdb496";seam="#806a57";accent="#384b51"
    poly(d,[p(-width,-42),p(-width-13,-32),p(-width-18,8),p(-width-10,10),p(-width-5,-7),p(-width-2,77),p(width+2,77),p(width+5,-7),p(width+10,10),p(width+18,8),p(width+13,-32),p(width,-42)],cloth,seam)
    if view==2:
        line(d,[p(0,-40),p(0,75)],seam,1);line(d,[p(-width,-17),p(width,-17)],seam,1)
    else:
        poly(d,[p(-width*.7,-41),p(-8,-11),p(-3,-19),p(0,-42)],"#e3cbb0",seam)
        poly(d,[p(width*.7,-41),p(8,-11),p(3,-19),p(0,-42)],"#e3cbb0",seam)
        line(d,[p(0,-14),p(0,75)],seam,1)
        for j in range(3):
            x,z=p(5,5+18*j);el(d,(x-2,y+(5+18*j)*s-2,x+2,y+(5+18*j)*s+2),accent)
        for side in(-1,1):line(d,[p(side*8,25),p(side*20,21)],seam,2)
    line(d,[p(-width-1,35),p(width+1,35)],seam,3)
def clothing():
    im,d=bg("#edefe8","#dfe5dd")
    for y in [38,82,127,178,209]:guide(d,y)
    for i,cx in enumerate([47,120,192]):garment(d,cx,109,.93,i)
    return im
def expressions():
    im,d=bg("#f1e8e7","#e2d8d7")
    for i in range(6):
        cx=43+(i%3)*77;cy=67+(i//3)*110
        rr(d,(cx-35,cy-47,cx+35,cy+44),12,"#f8efea")
        face(d,cx,cy-7,.78,i)
    return im
def movement():
    im,d=bg("#dce5e6","#f0ece3")
    for y in (57,133,213):guide(d,y)
    for i,cx in enumerate([43,120,194]):person(d,cx,215,.94,0,i)
    return im
def consistency():
    im,d=bg("#e8dfe6","#d9e4e2")
    for i,(cx,cy,view) in enumerate([(67,73,-1),(174,73,1),(120,170,0)]):
        rr(d,(cx-48,cy-51,cx+48,cy+48),16,["#f4e5d7","#cfe1df","#f4e0e5"][i])
        face(d,cx,cy-10,1.03,0,view)
    return im
tiles=[reaction,badges,doodle,turnaround,clothing,expressions,movement,consistency]
atlas=Image.new("RGB",(960,1200),"#eeeeee")
for i,maker in enumerate(tiles):
    tile=maker().resize((240,240),Image.Resampling.LANCZOS)
    atlas.paste(tile,((i%4)*240,(i//4)*240))
atlas.save(sys.argv[1] if len(sys.argv)>1 else "atlas6.jpg",quality=94,subsampling=0,optimize=True)
