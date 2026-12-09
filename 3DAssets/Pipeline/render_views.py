"""Render orthographic front / back / side views of an FBX or .blend for review.

Usage: python render_views.py <input> <out_prefix> [--texture <image>] [--size 768]
       [--segmented]   (colour faces by their assigned muscle material)
Uses Cycles on the CPU so it runs headless.
"""
import argparse
import math
import sys

import bpy
from mathutils import Vector


def parse():
    p = argparse.ArgumentParser()
    p.add_argument("input")
    p.add_argument("out_prefix")
    p.add_argument("--texture")
    p.add_argument("--size", type=int, default=768)
    p.add_argument("--samples", type=int, default=16)
    p.add_argument("--views", default="front,back,side")
    p.add_argument("--zoom", default=None, help="minz,maxz,minx,maxx crop in model units")
    return p.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:])


def load(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if path.endswith(".blend"):
        bpy.ops.wm.open_mainfile(filepath=path)
    else:
        bpy.ops.import_scene.fbx(filepath=path)
    return [o for o in bpy.data.objects if o.type == "MESH"]


def attach_texture(meshes, texture):
    img = bpy.data.images.load(texture)
    for obj in meshes:
        for mat in obj.data.materials:
            if not mat or not mat.node_tree:
                continue
            for node in mat.node_tree.nodes:
                if node.type == "TEX_IMAGE":
                    node.image = img


def setup_scene(meshes, size, samples):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = False
    scene.render.resolution_x = size
    scene.render.resolution_y = size
    scene.render.film_transparent = False
    world = bpy.data.worlds.new("w") if not scene.world else scene.world
    scene.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.02, 0.02, 0.02, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.6

    pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    center = (mn + mx) / 2

    def light(name, loc, energy):
        data = bpy.data.lights.new(name, "AREA")
        data.energy = energy
        data.size = 3
        obj = bpy.data.objects.new(name, data)
        obj.location = loc
        direction = center - Vector(loc)
        obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        scene.collection.objects.link(obj)

    light("key", (center.x + 1.5, center.y - 3, center.z + 2), 400)
    light("fill", (center.x - 2, center.y - 2, center.z + 0.5), 150)
    light("rim", (center.x, center.y + 3, center.z + 2), 300)

    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    return cam, mn, mx, center


def render(cam, mn, mx, center, view, out, zoom=None):
    span = max(mx.x - mn.x, mx.z - mn.z) * 1.05
    target = center.copy()
    if zoom:
        z0, z1, x0, x1 = zoom
        span = max(z1 - z0, x1 - x0) * 1.05
        target = Vector(((x0 + x1) / 2, center.y, (z0 + z1) / 2))
    cam.data.ortho_scale = span
    dist = 5
    if view == "front":
        cam.location = (target.x, target.y - dist, target.z)
        cam.rotation_euler = (math.radians(90), 0, 0)
    elif view == "back":
        cam.location = (target.x, target.y + dist, target.z)
        cam.rotation_euler = (math.radians(90), 0, math.radians(180))
    elif view == "side":
        cam.location = (target.x + dist, target.y, target.z)
        cam.rotation_euler = (math.radians(90), 0, math.radians(90))
    elif view == "left":
        cam.location = (target.x - dist, target.y, target.z)
        cam.rotation_euler = (math.radians(90), 0, math.radians(-90))
    bpy.context.scene.render.filepath = out
    bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
    args = parse()
    meshes = load(args.input)
    if args.texture:
        attach_texture(meshes, args.texture)
    cam, mn, mx, center = setup_scene(meshes, args.size, args.samples)
    zoom = [float(v) for v in args.zoom.split(",")] if args.zoom else None
    for view in args.views.split(","):
        render(cam, mn, mx, center, view, f"{args.out_prefix}_{view}.png", zoom)
