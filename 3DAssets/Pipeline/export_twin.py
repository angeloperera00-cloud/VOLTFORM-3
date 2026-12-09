"""Export a segmented, posed Twin as a RealityKit-ready USDZ.

Usage: python export_twin.py <posed.blend> <out.usdz> [--texture <colour.jpg> | --detail <grayscale.jpg>]

* Smooth vertex normals are stored as custom normals first, so splitting the
  surface into per-muscle meshes leaves no visible shading seams.
* The surface is separated by material into one mesh per region; each mesh
  and its prim is named by its stable MuscleID ("biceps_left", "abdominals")
  or "neutral", which is what DigitalTwinView looks up at runtime.
* With --texture (realistic models), the colour skin texture is the base
  colour of every mesh, unmodified; the app dims it and adds the recovery
  colour as emission at runtime.
* Otherwise materials are neutral: muscles mid-grey, neutral anatomy lighter.
  With --detail, a grayscale fibre-detail texture is the base colour map, so
  the app's status tint multiplies it and keeps the muscle detail.
* Recovery colours are never baked into the asset.
* Orientation: Y-up, model facing +Z (toward RealityKit's default camera), model's left at +X.
"""
import argparse
import sys

import bpy  # noqa: E402
import numpy as np


def parse():
    p = argparse.ArgumentParser()
    p.add_argument("input")
    p.add_argument("output")
    p.add_argument("--detail")
    p.add_argument("--texture", help="colour (albedo) texture; base colour stays white so it shows as is")
    p.add_argument("--muscle-grey", type=float, default=0.66)
    p.add_argument("--neutral-grey", type=float, default=0.80)
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    return p.parse_args(argv)


def main():
    args = parse()
    bpy.ops.wm.open_mainfile(filepath=args.input)
    for o in list(bpy.data.objects):
        if o.name != "twin":
            bpy.data.objects.remove(o, do_unlink=True)
    obj = bpy.data.objects["twin"]
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    bpy.ops.object.shade_smooth()

    me = obj.data
    normals = np.zeros((len(me.vertices), 3))
    me.vertices.foreach_get("normal", normals.ravel())
    me.normals_split_custom_set_from_vertices([tuple(n) for n in normals])

    source = args.texture or args.detail
    image = bpy.data.images.load(source) if source else None
    for mat in me.materials:
        mat.use_nodes = True
        nt = mat.node_tree
        bsdf = nt.nodes.get("Principled BSDF")
        grey = args.neutral_grey if mat.name == "neutral" else args.muscle_grey
        if args.texture:
            grey = 1.0
        bsdf.inputs["Base Color"].default_value = (grey, grey, grey, 1)
        bsdf.inputs["Roughness"].default_value = 0.6
        bsdf.inputs["Metallic"].default_value = 0.0
        for key in list(mat.keys()):
            del mat[key]
        if image is not None:
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = image
            nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])

    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.separate(type="MATERIAL")
    bpy.ops.object.mode_set(mode="OBJECT")

    names = []
    for part in [o for o in bpy.data.objects if o.type == "MESH"]:
        used = {p.material_index for p in part.data.polygons}
        if not used:
            bpy.data.objects.remove(part, do_unlink=True)
            continue
        mat = part.data.materials[used.pop()]
        part.name = mat.name
        part.data.name = mat.name
        bpy.context.view_layer.objects.active = part
        bpy.ops.object.select_all(action="DESELECT")
        part.select_set(True)
        bpy.ops.object.material_slot_remove_unused()
        names.append(part.name)

    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.wm.usd_export(
        filepath=args.output,
        selected_objects_only=False,
        export_materials=True,
        generate_preview_surface=True,
        export_uvmaps=image is not None,
        export_normals=True,
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        triangulate_meshes=True,
        root_prim_path="/Twin",
        export_textures_mode="NEW",
        usdz_downscale_size="2048",
        export_animation=False,
    )
    print("EXPORTED", len(names), sorted(names))


if __name__ == "__main__":
    main()
