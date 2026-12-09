"""Inspect FBX assets for the VOLTFORM Digital Twin pipeline.

Usage: python inspect_fbx.py <file.fbx> [<file.fbx> ...]
Prints objects, mesh statistics, connected components, materials, UV layers,
textures, armatures and bounding boxes as JSON (one report per file).
"""
import json
import sys

import bpy  # must be imported before bmesh / mathutils
import bmesh
from mathutils import Vector


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def components(bm):
    """Connected mesh islands: (face count, vertex count) per island, largest first."""
    bm.verts.ensure_lookup_table()
    seen = set()
    islands = []
    for v in bm.verts:
        if v.index in seen:
            continue
        stack = [v]
        seen.add(v.index)
        verts = 0
        faces = set()
        while stack:
            cur = stack.pop()
            verts += 1
            for f in cur.link_faces:
                faces.add(f.index)
            for e in cur.link_edges:
                o = e.other_vert(cur)
                if o.index not in seen:
                    seen.add(o.index)
                    stack.append(o)
        islands.append((len(faces), verts))
    islands.sort(reverse=True)
    return islands


def inspect(path):
    reset()
    bpy.ops.import_scene.fbx(filepath=path)
    report = {"file": path, "objects": [], "images": []}
    for obj in bpy.data.objects:
        entry = {"name": obj.name, "type": obj.type,
                 "location": list(obj.location), "rotation": list(obj.rotation_euler),
                 "scale": list(obj.scale), "parent": obj.parent.name if obj.parent else None}
        if obj.type == "MESH":
            me = obj.data
            world = [obj.matrix_world @ v.co for v in me.vertices]
            mn = Vector((min(c.x for c in world), min(c.y for c in world), min(c.z for c in world)))
            mx = Vector((max(c.x for c in world), max(c.y for c in world), max(c.z for c in world)))
            bm = bmesh.new()
            bm.from_mesh(me)
            isl = components(bm)
            non_manifold = sum(1 for e in bm.edges if not e.is_manifold)
            bm.free()
            entry.update({
                "vertices": len(me.vertices), "faces": len(me.polygons),
                "triangles": sum(len(p.vertices) - 2 for p in me.polygons),
                "islands": len(isl), "largest_islands": isl[:8],
                "non_manifold_edges": non_manifold,
                "materials": [m.name if m else None for m in me.materials],
                "uv_layers": [uv.name for uv in me.uv_layers],
                "vertex_groups": [g.name for g in obj.vertex_groups][:80],
                "vertex_group_count": len(obj.vertex_groups),
                "color_attributes": [a.name for a in me.color_attributes],
                "bbox_min": [round(v, 4) for v in mn], "bbox_max": [round(v, 4) for v in mx],
                "dimensions": [round(v, 4) for v in (mx - mn)],
            })
        if obj.type == "ARMATURE":
            entry["bones"] = [b.name for b in obj.data.bones][:120]
            entry["bone_count"] = len(obj.data.bones)
        report["objects"].append(entry)
    for img in bpy.data.images:
        report["images"].append({"name": img.name, "filepath": img.filepath, "size": list(img.size),
                                 "packed": img.packed_file is not None})
    mats = []
    for m in bpy.data.materials:
        nodes = []
        if m.use_nodes and m.node_tree:
            for n in m.node_tree.nodes:
                if n.type == "TEX_IMAGE":
                    nodes.append(("TEX_IMAGE", n.image.name if n.image else None))
                elif n.type == "BSDF_PRINCIPLED":
                    nodes.append(("BSDF", [round(x, 3) for x in n.inputs["Base Color"].default_value]))
        mats.append({"name": m.name, "nodes": nodes})
    report["materials"] = mats
    return report


if __name__ == "__main__":
    for p in sys.argv[1:]:
        print(json.dumps(inspect(p), indent=1, default=str))
