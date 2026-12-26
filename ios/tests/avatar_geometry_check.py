#!/usr/bin/env python3
"""Independent portable cross-check of the documented mesh recipe.
This checks the topology/geometry equations, NOT execution of Swift or SceneKit.
Run swift AvatarGeometryCheck on macOS for the actual native core.
"""
import math
from collections import Counter
from math import sin,cos,pi

def flower(a):
    radius=.76
    for c,r,theta in zip([.56,.51,.55,.53,.55,.53],[.48,.49,.47,.49,.45,.47],[.10,1.11,2.20,3.00,4.12,5.23]):
        d=a-theta;inside=r*r-c*c*sin(d)*sin(d)
        if inside<=0 or cos(d)<=0:continue
        petal=c*cos(d)+inside**.5;blend=.13
        h=max(blend-abs(radius-petal),0)/blend
        radius=max(radius,petal)+.25*blend*h*h
    return radius

def contour(shape,a):
    return [
        lambda: 1.0,
        lambda: flower(a),
        lambda: 0.95-0.125*cos(4*a)+0.014*cos(2*a),
        lambda: 0.93+0.15*cos(3*a+pi)+0.018*cos(6*a),
        lambda: 0.96+0.055*cos(10*a+0.42*sin(a))+0.023*cos(3*a+1.4),
        lambda: 0.91+0.16*cos(5*a-0.08)+0.025*cos(10*a),
        lambda: 0.96+0.10*cos(2*a)+0.045*cos(4*a+0.6),
        lambda: 0.95+0.115*cos(4*a)+0.018*cos(8*a),
    ][shape]()

def body(shape,rings=48,steps=96):
    v=[(0,0,.68)]
    for i in range(1,rings):
        r=sin(pi*i/rings)
        for j in range(steps):
            a=2*pi*j/steps
            s=1+(contour(shape,a)-1)*r**2.2
            v.append((sin(a)*r*s,cos(a)*r*s*.97,.68*cos(pi*i/rings)))
    back=len(v);v.append((0,0,-.68))
    idx=lambda ring,j:1+ring*steps+j%steps
    triangles=[(0,idx(0,j+1),idx(0,j)) for j in range(steps)]
    for r in range(rings-2):
        for j in range(steps):
            a,b,c,d=idx(r,j),idx(r,j+1),idx(r+1,j),idx(r+1,j+1)
            triangles.extend([(a,b,c),(b,d,c)])
    triangles.extend((idx(rings-2,j),idx(rings-2,j+1),back) for j in range(steps))
    return v,triangles

def crown_height(a): return .16+(.19+.055*cos(a))*(.5+.5*cos(4*a))**1.1

def crown(steps=128):
    v=[]
    for layer in range(8):
        for j in range(steps):
            a=2*pi*j/steps;h=crown_height(a)
            r,y=[(.355,.0),(.402,.075),(.446,h-.017),(.433,h+.004),(.409,h-.006),(.395,h-.035),(.362,.07),(.325,.01)][layer]
            v.append((r*sin(a),y,r*cos(a)))
    idx=lambda layer,j:(layer%8)*steps+j%steps
    triangles=[]
    for l in range(8):
        for j in range(steps):
            a,b,c,d=idx(l,j),idx(l,j+1),idx(l+1,j),idx(l+1,j+1)
            triangles.extend([(a,b,c),(b,d,c)])
    return v,triangles

def minus(a,b):return tuple(x-y for x,y in zip(a,b))
def cross(a,b):return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def dot(a,b):return sum(x*y for x,y in zip(a,b))

def check(v,f,euler,label):
    edges=Counter()
    volume=0
    for a,b,c in f:
        assert len({a,b,c})==3 and min(a,b,c)>=0 and max(a,b,c)<len(v),label
        n=cross(minus(v[b],v[a]),minus(v[c],v[a]))
        assert dot(n,n)>1e-14,label
        volume+=dot(v[a],cross(v[b],v[c]))/6
        edges.update(tuple(sorted(e)) for e in ((a,b),(b,c),(c,a)))
    assert all(x==2 for x in edges.values()),label
    assert len(v)-len(edges)+len(f)==euler,label
    assert volume>0,label
    print(f'PASS {label}: V={len(v)} F={len(f)} volume={volume:.4f}')

if __name__=="__main__":
    for shape in range(8):check(*body(shape),2,f'body-{shape}')
    check(*crown(),0,'continuous hollow crown')
    print("9/9 portable topology checks passed; native Swift/SceneKit not executed.")
