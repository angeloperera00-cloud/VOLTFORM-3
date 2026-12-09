"""Render the eight Recovery preview thumbnails from a segmented, posed Twin.

Usage: python render_previews.py <relaxed.blend> <out_dir> [--size 512] [--samples 64]
       [--texture <colour skin.jpg> [--overlay-alpha 0.5]]

For each RecoveryGroup two transparent PNGs are rendered with identical
cameras and premium studio lighting:
  MusclePreview_<group>.png         neutral anatomy (context), grey
  MusclePreviewOverlay_<group>.png  only the group's muscles, light grey,
                                    everything else held out (occlusion kept)
With --texture the context is the textured body. With --overlay-alpha 1 the
overlay is the group's textured muscles (solid status colour after
colorMultiply, matching the black-and-white Twin); below 1 it is a flat white
wash at that opacity.
The app tints the overlay with the live status colour (colorMultiply), so
previews follow recovery in real time without baking colours, and only two
static images per card are drawn — no live 3D scenes in the list.
"""
import argparse
import math
import os
import sys

import bpy  # noqa: E402
from mathutils import Vector

GROUPS = {
    # group: (regions, camera yaw in degrees (0 = front, 180 = back, +90 = model's left),
    #         sides used for framing, framing padding)
    "chest": (["chest"], 0, ("left", "right"), 1.45),
    "shoulders": (["deltoid_anterior", "deltoid_lateral", "deltoid_posterior"], 40, ("left",), 1.9),
    "arms": (["biceps", "triceps", "forearms"], 30, ("left",), 1.3),
    "core": (["abdominals", "obliques"], 0, ("left", "right", "center"), 1.35),
    "back": (["trapezius", "latissimus", "lower_back"], 180, ("left", "right", "center"), 1.25),
    "glutes": (["glutes"], 180, ("left", "right"), 1.55),
    "thighs": (["quadriceps", "hamstrings", "adductors"], -25, ("left", "right"), 1.2),
    "calves": (["calves", "tibialis"], 165, ("left", "right"), 1.25),
}


def parse():
    p = argparse.ArgumentParser()
    p.add_argument("input")
    p.add_argument("out_dir")
    p.add_argument("--size", type=int, default=512)
    p.add_argument("--samples", type=int, default=64)
    p.add_argument("--only")
    p.add_argument("--texture", help="colour skin texture: realistic context render")
    p.add_argument("--overlay-alpha", type=float, default=0.5)
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    return p.parse_args(argv)


def region_of(material_name):
    for suffix in ("_left", "_right"):
        if material_name.endswith(suffix):
            return material_name[: -len(suffix)]
    return material_name


def make_textured(name, image):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = image
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 0.55
    bsdf.inputs["Metallic"].default_value = 0.0
    return mat


def make_wash(name, alpha):
    """Flat white at partial opacity: the app's colorMultiply turns it into a status-colour wash."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    emit = nt.nodes.new("ShaderNodeEmission")
    emit.inputs["Color"].default_value = (1, 1, 1, 1)
    emit.inputs["Strength"].default_value = 1.0
    clear = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    mix.inputs["Fac"].default_value = alpha
    nt.links.new(clear.outputs[0], mix.inputs[1])
    nt.links.new(emit.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat


def make_material(name, color=None, holdout=False):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    if holdout:
        shader = nt.nodes.new("ShaderNodeHoldout")
        nt.links.new(shader.outputs[0], out.inputs["Surface"])
    else:
        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bsdf.inputs["Base Color"].default_value = (*color, 1)
        bsdf.inputs["Roughness"].default_value = 0.5
        bsdf.inputs["Specular IOR Level"].default_value = 0.35
        nt.links.new(bsdf.outputs[0], out.inputs["Surface"])
    return mat


def setup(size, samples):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    scene.render.resolution_x = size
    scene.render.resolution_y = size
    scene.render.film_transparent = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = -1.1
    world = scene.world or bpy.data.worlds.new("w")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.05, 0.05, 0.05, 1)
    bg.inputs[1].default_value = 0.35
    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    lights = []
    for name, energy, size_ in (("key", 200, 1.2), ("fill", 45, 2.0), ("rim", 260, 0.8)):
        data = bpy.data.lights.new(name, "AREA")
        data.energy = energy
        data.size = size_
        obj = bpy.data.objects.new(name, data)
        scene.collection.objects.link(obj)
        lights.append(obj)
    return cam, lights


def aim(obj, target):
    obj.rotation_euler = (target - obj.location).to_track_quat("-Z", "Y").to_euler()


def place(cam, lights, yaw_deg, points, padding):
    """Auto-frame the given world-space points for a camera at this yaw."""
    yaw = math.radians(yaw_deg)
    toward = Vector((math.sin(yaw), -math.cos(yaw), 0))       # model -> camera
    right = Vector((math.cos(yaw), math.sin(yaw), 0))         # camera right
    us = [p.dot(right) for p in points]
    vs = [p.z for p in points]
    ds = [p.dot(toward) for p in points]
    u0, u1, v0, v1 = min(us), max(us), min(vs), max(vs)
    centre = right * ((u0 + u1) / 2) + toward * ((min(ds) + max(ds)) / 2) + Vector((0, 0, (v0 + v1) / 2))
    cam.location = centre + toward * 4
    aim(cam, centre)
    cam.data.ortho_scale = max(u1 - u0, v1 - v0) * padding
    key, fill, rim = lights
    key.location = centre + toward * 2.5 - right * 1.6 + Vector((0, 0, 1.8))
    fill.location = centre + toward * 2.5 + right * 2.2 + Vector((0, 0, 0.3))
    rim.location = centre - toward * 2.5 + right * 0.8 + Vector((0, 0, 1.5))
    for l in lights:
        aim(l, centre)


def main():
    args = parse()
    bpy.ops.wm.open_mainfile(filepath=args.input)
    obj = bpy.data.objects["twin"]
    for o in list(bpy.data.objects):
        if o != obj:
            bpy.data.objects.remove(o, do_unlink=True)
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.shade_smooth()
    os.makedirs(args.out_dir, exist_ok=True)
    cam, lights = setup(args.size, args.samples)

    original = [m.name for m in obj.data.materials]
    if args.texture:
        bpy.context.scene.view_settings.exposure = -0.35
        skin = make_textured("ctx_skin", bpy.data.images.load(args.texture))
        context_mat = neutral_mat = skin
        # Alpha 1: the overlay is the textured muscles themselves (solid tint after
        # colorMultiply, as in the black-and-white Twin); below 1: a white wash.
        group_mat = skin if args.overlay_alpha >= 1 else make_wash("grp", args.overlay_alpha)
    else:
        context_mat = make_material("ctx", color=(0.30, 0.30, 0.31))
        neutral_mat = make_material("ctx_neutral", color=(0.22, 0.22, 0.23))
        group_mat = make_material("grp", color=(0.80, 0.80, 0.80))
    hold = make_material("hold", holdout=True)

    world = obj.matrix_world
    face_mats = [p.material_index for p in obj.data.polygons]
    for group, (regions, yaw, sides, padding) in GROUPS.items():
        if args.only and group != args.only:
            continue
        wanted = {i for i, name in enumerate(original)
                  if region_of(name) in regions and (name.rsplit("_", 1)[-1] in sides or "center" in sides and not name.endswith(("_left", "_right")))}
        points = [world @ obj.data.vertices[v].co for p, mi in zip(obj.data.polygons, face_mats) if mi in wanted for v in p.vertices[:1]]
        place(cam, lights, yaw, points, padding)
        # Context: whole body in neutral grey (neutral anatomy slightly darker).
        for i, name in enumerate(original):
            obj.data.materials[i] = neutral_mat if name == "neutral" else context_mat
        bpy.context.scene.render.filepath = os.path.join(args.out_dir, f"MusclePreview_{group}.png")
        bpy.ops.render.render(write_still=True)
        # Overlay: only the group's muscles, everything else held out.
        for i, name in enumerate(original):
            obj.data.materials[i] = group_mat if region_of(name) in regions else hold
        bpy.context.scene.render.filepath = os.path.join(args.out_dir, f"MusclePreviewOverlay_{group}.png")
        bpy.ops.render.render(write_still=True)
        print("RENDERED", group)


if __name__ == "__main__":
    main()
