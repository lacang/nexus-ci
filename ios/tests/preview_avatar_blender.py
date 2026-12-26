#!/usr/bin/env python3
"""Off-device recipe preview using the same mesh equations/scene dimensions.
This is a geometry/material study, not a SceneKit or iOS app screenshot.
blender -b -t 4 --python ios/tests/preview_avatar_blender.py -- /tmp/avatar-study.png
"""
import bpy, math, os, sys
from mathutils import Vector
sys.path.insert(0, os.path.dirname(__file__))
from avatar_geometry_check import body,crown,crown_height
bpy.ops.object.select_all(action='SELECT');bpy.ops.object.delete(use_global=False)
def rgb(v):return tuple((x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4) for x in v)
def material(n,c,rough=.28,metal=0,constant=False):
    m=bpy.data.materials.new(n);m.use_nodes=True
    p=m.node_tree.nodes.get("Principled BSDF")
    p.inputs["Base Color"].default_value=(*rgb(c),1)
    p.inputs["Roughness"].default_value=rough;p.inputs["Metallic"].default_value=metal
    if constant:
        p.inputs["Emission Color"].default_value=(*rgb(c),1);p.inputs["Emission Strength"].default_value=1
    return m
pink=material("soft pink",(.91,.24,.49))
ink=material("gloss-dark eyes",(.026,.028,.035),.42)
frame=material("soft black acetate",(.026,.028,.035),.39)
metal=material("blue metal",(.10,.46,.74),.19,.78)
white=material("glint",(.99,.99,.99),.1,constant=True)
floor=material("ivory studio",(.99,.99,.99),.8)

def transform(v):return (v[0],-v[2],v[1])
def mesh(n,verts,faces,mat,parent=None,pos=(0,0,0)):
    data=bpy.data.meshes.new(n);data.from_pydata([transform(v) for v in verts],[],faces);data.update()
    obj=bpy.data.objects.new(n,data);bpy.context.collection.objects.link(obj);obj.data.materials.append(mat)
    for poly in data.polygons:poly.use_smooth=True
    obj.parent=parent;obj.location=transform(pos)
    return obj

def sphere(n,pos,scale,mat,parent=None):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=48,ring_count=24)
    obj=bpy.context.object;obj.name=n;obj.parent=parent;obj.location=transform(pos);obj.scale=(scale[0],scale[2],scale[1])
    obj.data.materials.append(mat)
    for poly in obj.data.polygons:poly.use_smooth=True
    return obj
def torus(n,pos,major,minor,mat,parent=None,front=False,vertical_scale=1):
    bpy.ops.mesh.primitive_torus_add(major_segments=72,minor_segments=16,major_radius=major,minor_radius=minor)
    obj=bpy.context.object;obj.name=n;obj.parent=parent;obj.location=transform(pos)
    # Native torus is horizontal; face frames rotate it into the facial plane.
    if front:obj.rotation_euler[0]=math.pi/2;obj.scale=(1,vertical_scale,1)
    obj.data.materials.append(mat)
    for poly in obj.data.polygons:poly.use_smooth=True
    return obj
def capsule(n,a,b,r,mat):
    a,b=Vector(transform(a)),Vector(transform(b));d=b-a
    bpy.ops.mesh.primitive_cylinder_add(vertices=24,radius=r,depth=d.length,location=(a+b)/2)
    obj=bpy.context.object;obj.name=n;obj.rotation_euler=d.to_track_quat('Z','Y').to_euler();obj.data.materials.append(mat)
    for poly in obj.data.polygons:poly.use_smooth=True
    for p in (a,b):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=24,ring_count=12,radius=r,location=p)
        o=bpy.context.object;o.data.materials.append(mat)
        for poly in o.data.polygons:poly.use_smooth=True

shell=mesh("body",*body(1),pink)
for s in (-1,1):
    cx=s*.273
    sphere("inset eye",(cx,.025,.635),(.174,.255,.068),ink)
    sphere("single glint",(cx-.174*.12,.025+.255*.41,.635+.062),(.174*.4,.174*.4,.011),white)
    torus("oval eyeglass",(cx,.025,.742),.223,.037,frame,front=True,vertical_scale=1.4)
    capsule("temple",(cx+s*.222,.02,.738),(cx+s*.278,.02,.712),.028,frame)
cap=bpy.data.objects.new("crown pose",None);bpy.context.collection.objects.link(cap)
cap.location=transform((-.075,.81,.04));cap.rotation_euler=(-.04,-.12,.02)
mesh("connected hollow crown",*crown(),metal,parent=cap)
torus("continuous rim",(0,.025,0),.374,.047,metal,parent=cap)
torus("upper rim",(0,.091,0),.401,.019,metal,parent=cap)
for i in range(4):
    a=i*math.pi/2
    sphere("polished peak",(math.sin(a)*.428,crown_height(a)+.05,math.cos(a)*.428),(.061,.061,.061),metal,parent=cap)
# SceneKit has a transparent canvas and SwiftUI adds a soft oval shadow.
# Match the transparent canvas here; avoid a fabricated background.


scene=bpy.context.scene
scene.world=bpy.data.worlds.new("white studio")
scene.world.use_nodes=True;scene.world.node_tree.nodes['Background'].inputs[0].default_value=(.8,.8,.8,1)
scene.world.node_tree.nodes['Background'].inputs[1].default_value=.35
def light(n,position,power,size,color,target):
    data=bpy.data.lights.new(n,"AREA");data.energy=power;data.shape='DISK';data.size=size;data.color=color
    obj=bpy.data.objects.new(n,data);bpy.context.collection.objects.link(obj);obj.location=position
    obj.rotation_euler=(Vector(target)-obj.location).to_track_quat('-Z','Y').to_euler()
light("large key",(-3.5,-4,5),510,4.5,(1,.95,.97),(0,0,.2))
light("fill",(4,-3,1.5),180,3.5,(.86,.92,1),(0,0,.2))
light("rim",(1,3.5,4),600,3.2,(.8,.89,1),(0,0,.3))
camera_data=bpy.data.cameras.new("portrait camera");camera=bpy.data.objects.new("portrait camera",camera_data)
bpy.context.collection.objects.link(camera);scene.camera=camera
camera.location=(0,-6,.22);camera.rotation_euler=(Vector((0,0,.22))-camera.location).to_track_quat('-Z','Y').to_euler()
camera_data.type="ORTHO";camera_data.ortho_scale=2.78
scene.render.engine="CYCLES";scene.cycles.samples=64;scene.cycles.use_denoising=False
scene.render.film_transparent=True
scene.render.resolution_x=640;scene.render.resolution_y=640;scene.render.resolution_percentage=100
scene.view_settings.view_transform="Standard"
scene.render.image_settings.file_format="PNG"
out=sys.argv[sys.argv.index("--")+1] if "--" in sys.argv else "/tmp/avatar-study.png"
scene.render.filepath=out;bpy.ops.render.render(write_still=True)
