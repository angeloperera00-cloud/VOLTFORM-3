"""Segment a single-mesh anatomical T-pose figure into VOLTFORM muscle regions.

Usage:
  python segment_twin.py <in.fbx> <landmarks.json> <out.blend> <stats.json> [--texture img]

Method (no blind spatial slicing):
  1. Landmarks (joint heights / widths, reviewed per model) define generous
     "allowed" zones and small conservative SEED cores at the centre of each
     muscle, plus neutral seeds (head, hands, feet, kneecaps, pelvis, tibia
     shaft, neck front, serratus/armpit).
  2. A multi-label geodesic watershed grows every label across the surface.
     Crossing a concave crease costs much more than crossing smooth surface,
     so region boundaries settle into the grooves between sculpted muscles.
     A label can never grow outside its allowed zone.
  3. Faces are assigned one material per MuscleID raw value (e.g.
     "quadriceps_left") or "neutral". Nothing is baked into textures.

Coordinates after import + transform_apply: x = lateral (+x is the model's
LEFT side), y = depth (-y is FRONT), z = up, height normalised to ~1.
"""
import argparse
import heapq
import os
import json
import math
import sys

import bpy  # noqa: E402  (bpy before bmesh)
import bmesh
import numpy as np

BILATERAL = ["chest", "deltoid_anterior", "deltoid_lateral", "deltoid_posterior", "biceps", "triceps",
             "forearms", "obliques", "trapezius", "latissimus", "glutes", "quadriceps", "hamstrings",
             "adductors", "calves", "tibialis"]
CENTER = ["abdominals", "lower_back"]
LABELS = ["neutral"] + [f"{r}_{s}" for r in BILATERAL for s in ("left", "right")] + CENTER

PALETTE = {
    "neutral": (0.55, 0.55, 0.55), "chest": (0.90, 0.20, 0.20), "deltoid_anterior": (1.0, 0.55, 0.0),
    "deltoid_lateral": (1.0, 0.85, 0.0), "deltoid_posterior": (0.75, 0.45, 0.0), "biceps": (0.10, 0.45, 1.0),
    "triceps": (0.0, 0.80, 0.85), "forearms": (0.55, 0.30, 0.95), "abdominals": (0.15, 0.85, 0.25),
    "obliques": (0.55, 0.95, 0.35), "trapezius": (0.95, 0.30, 0.65), "latissimus": (0.60, 0.10, 0.45),
    "lower_back": (0.30, 0.55, 0.30), "glutes": (0.95, 0.65, 0.55), "quadriceps": (0.20, 0.30, 0.80),
    "hamstrings": (0.45, 0.20, 0.10), "adductors": (0.95, 0.35, 0.95), "calves": (0.0, 0.55, 0.45),
    "tibialis": (0.80, 0.95, 0.10),
}


def parse():
    p = argparse.ArgumentParser()
    p.add_argument("input")
    p.add_argument("landmarks")
    p.add_argument("out_blend")
    p.add_argument("stats")
    p.add_argument("--texture")
    p.add_argument("--crease", type=float, default=24.0, help="cost multiplier for concave creases")
    p.add_argument("--fill-holes-below", type=float, default=0.0,
                   help="close open holes whose edges lie below this height (body, not eyes/mouth)")
    p.add_argument("--min-island", type=int, default=0,
                   help="delete loose islands with fewer faces than this (stray Tripo shells)")
    p.add_argument("--refine", type=int, default=0,
                   help="subdivide faces on region boundaries this many times and relabel them from a "
                        "smoothed label field, so boundaries become curves instead of mesh-grid stairs")
    p.add_argument("--refine-sigma", type=float, default=0.006,
                   help="smoothing radius (model units, height ~1) of the label field used by --refine")
    p.add_argument("--proxy-voxel", type=float, default=0.0,
                   help="segment a watertight voxel-remeshed copy (this voxel size) and transfer the "
                        "labels to the original faces; for models built from separate shells "
                        "(clothes, torso and legs as loose parts). The original mesh and UVs are kept.")
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    return p.parse_args(argv)


def load_mesh(path, min_island, fill_below=0.0):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=path)
    meshes = [o for o in bpy.data.objects if o.type == "MESH"]
    for o in bpy.data.objects:
        o.select_set(o.type == "MESH")
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    bm = bmesh.new()
    bm.from_mesh(obj.data)
    removed = 0
    if min_island:
        bm.faces.ensure_lookup_table()
        seen = set()
        for f in bm.faces:
            if f.index in seen:
                continue
            island, stack = [], [f]
            seen.add(f.index)
            while stack:
                cur = stack.pop()
                island.append(cur)
                for e in cur.edges:
                    for g in e.link_faces:
                        if g.index not in seen:
                            seen.add(g.index)
                            stack.append(g)
            if len(island) < min_island:
                bmesh.ops.delete(bm, geom=island, context="FACES")
                removed += len(island)
                bm.faces.ensure_lookup_table()
    filled = 0
    if fill_below > 0:
        edges = [e for e in bm.edges if e.is_boundary and max(v.co.z for v in e.verts) < fill_below]
        if edges:
            res = bmesh.ops.holes_fill(bm, edges=edges, sides=400)
            filled = len(res["faces"])
    # Fill holes BEFORE island removal is irrelevant; islands were removed above.
    # Keep the source winding (the Tripo surface is already outward-facing;
    # bmesh recalc_face_normals turns these non-manifold meshes inside-out),
    # but orient every loose island outward on its own.
    bm.faces.ensure_lookup_table()
    seen = set()
    for f in bm.faces:
        if f.index in seen:
            continue
        island, stack = [], [f]
        seen.add(f.index)
        while stack:
            cur = stack.pop()
            island.append(cur)
            for e in cur.edges:
                for g in e.link_faces:
                    if g.index not in seen:
                        seen.add(g.index)
                        stack.append(g)
        centre = sum((g.calc_center_median() for g in island), island[0].calc_center_median() * 0) / len(island)
        outward = sum((g.normal.dot(g.calc_center_median() - centre)) * g.calc_area() for g in island)
        if outward < 0:
            bmesh.ops.reverse_faces(bm, faces=island)
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()
    obj.name = "twin"
    return obj, removed + 0 * filled, filled


def geometry(obj):
    me = obj.data
    F = len(me.polygons)
    C = np.zeros((F, 3))
    N = np.zeros((F, 3))
    A = np.zeros(F)
    me.polygons.foreach_get("center", C.ravel())
    me.polygons.foreach_get("normal", N.ravel())
    me.polygons.foreach_get("area", A)
    V = np.zeros((len(me.vertices), 3))
    me.vertices.foreach_get("co", V.ravel())
    adj = [[] for _ in range(F)]
    edge_faces = {}
    for p in me.polygons:
        for ek in p.edge_keys:
            edge_faces.setdefault(ek, []).append(p.index)
    for ek, faces in edge_faces.items():
        if len(faces) != 2:
            continue
        a, b = faces
        d = C[b] - C[a]
        length = float(np.linalg.norm(d)) + 1e-9
        cosang = float(np.clip(np.dot(N[a], N[b]), -1, 1))
        angle = math.acos(cosang)
        # Concave when each face's normal points toward the other face.
        concave = (np.dot(N[a], d) > 1e-7) and (np.dot(N[b], -d) > 1e-7)
        # Ignore the sculpt's fine striations (< ~7°): only real grooves count.
        crease = max(0.0, angle - 0.12) if concave else 0.0
        adj[a].append((b, length, crease))
        adj[b].append((a, length, crease))
    return C, N, A, V, adj


def slab_centers(V, axis_vals, along, pick, lo, hi, step):
    """Centre (mean of extents) of vertices in slabs along an axis."""
    out = {}
    for v in np.arange(lo, hi, step):
        m = pick & (along >= v) & (along < v + step)
        if m.sum() > 3:
            out[round(v, 4)] = ((axis_vals[0][m].min() + axis_vals[0][m].max()) / 2,
                                (axis_vals[1][m].min() + axis_vals[1][m].max()) / 2)
    return out


def interp_center(table, value):
    keys = np.array(sorted(table))
    if len(keys) == 0:
        return (0.0, 0.0)
    a = np.array([table[k][0] for k in keys])
    b = np.array([table[k][1] for k in keys])
    return np.interp(value, keys, a), np.interp(value, keys, b)


def segment(obj, L, crease):
    C, N, A, V, adj = geometry(obj)
    x, y, z = C[:, 0], C[:, 1], C[:, 2]
    nx, ny, nz = N[:, 0], N[:, 1], N[:, 2]
    ax = np.abs(x)
    side = np.where(x >= 0, 1.0, -1.0)
    lat = nx * side          # >0 faces away from the midline (lateral), <0 medial

    vx, vy, vz = V[:, 0], V[:, 1], V[:, 2]
    # Torso depth centre per height (|x| inside the torso edge).
    torso_tab = slab_centers(V, (vy, vy), vz, np.abs(vx) < L["torso_edge_x"] * 0.8, 0.3, 1.0, 0.01)
    ycT = np.array([interp_center(torso_tab, zz)[0] for zz in z])
    # Arm axis (y, z centre) per |x| along each arm.
    arm_tab = slab_centers(V, (vy, vz), np.abs(vx), (vz > L["armpit_z"] - 0.06), L["torso_edge_x"], 0.5, 0.01)
    arm_c = np.array([interp_center(arm_tab, a) for a in ax])
    ycA, zcA = arm_c[:, 0], arm_c[:, 1]
    # Leg axis (x, y centre) per height, per side.
    leg_tabs = {s: slab_centers(V, (vx, vy), vz, (np.sign(vx) == s) & (vz < L["perineum_z"] + 0.05),
                                0.0, L["perineum_z"] + 0.05, 0.01) for s in (1, -1)}
    leg_c = np.array([interp_center(leg_tabs[int(s)], zz) for s, zz in zip(side, z)])
    xcL, ycL = leg_c[:, 0], leg_c[:, 1]
    # Leg half-width (x) and half-depth (y) per height, per side.
    leg_w = {}
    for s_ in (1, -1):
        tab = {}
        pick = (np.sign(vx) == s_) & (vz < L["perineum_z"] + 0.05)
        for v in np.arange(0.0, L["perineum_z"] + 0.05, 0.01):
            m = pick & (vz >= v) & (vz < v + 0.01)
            if m.sum() > 3:
                tab[round(v, 4)] = (np.ptp(vx[m]) / 2, np.ptp(vy[m]) / 2)
        leg_w[s_] = tab
    leg_hw = np.array([interp_center(leg_w[int(s_)], zz) for s_, zz in zip(side, z)])
    hwL, hdL = leg_hw[:, 0], leg_hw[:, 1]
    # Torso half-width per height.
    tw = {}
    for v in np.arange(0.3, 1.0, 0.01):
        m = (np.abs(vx) < L["torso_edge_x"]) & (vz >= v) & (vz < v + 0.01)
        if m.sum() > 3:
            tw[round(v, 4)] = (np.abs(vx[m]).max(), 0)
    hwT = np.array([interp_center(tw, zz)[0] for zz in z])
    medial_frac = (xcL - x) * side / np.maximum(hwL, 1e-3)    # +1 inner edge … -1 outer edge
    depth_frac = (y - ycL) / np.maximum(hdL, 1e-3)            # -1 front … +1 back

    arm = (ax > L["torso_edge_x"]) & (z > L["armpit_z"] - 0.05)
    head = (z > L["neck_z"]) & ~arm
    # Leg/torso boundary follows the inguinal crease on the front: from the
    # perineum at the midline up to just below the iliac crest at the side.
    hip_line = L["perineum_z"] + (L["iliac_z"] - 0.025 - L["perineum_z"]) * np.clip((ax - 0.03) / 0.07, 0, 1)
    leg = ((z < L["perineum_z"]) | ((y < ycT) & (z < hip_line))) & ~arm
    torso = ~arm & ~head & ~leg
    frontT, backT = y < ycT, y >= ycT
    frontA, backA = y < ycA, y >= ycA
    topA = z >= zcA
    frontL, backL = y < ycL, y >= ycL
    medialL = (x - xcL) * side < 0

    def rng(v, lo, hi):
        return (v >= lo) & (v <= hi)

    Z = L
    allowed, seeds = {}, {}

    def put(region, allow, seed, bilateral=True):
        if bilateral:
            for s, name in ((1, "left"), (-1, "right")):
                sm = (side == s) | (ax < 0.004)
                allowed[f"{region}_{name}"] = allow & sm
                seeds[f"{region}_{name}"] = seed & (side == s) & (ax > 0.004)
        else:
            allowed[region] = allow
            seeds[region] = seed

    # --- Chest
    put("chest",
        torso & frontT & rng(z, Z["nipple_z"] - 0.045, Z["clavicle_z"] + 0.02) & (ax < Z["torso_edge_x"] + 0.03),
        torso & frontT & rng(z, Z["nipple_z"] + 0.02, Z["clavicle_z"] - 0.025) & rng(ax, 0.02, Z["torso_edge_x"] - 0.03) & (ny < -0.45))
    # --- Deltoids
    delt_zone = rng(z, Z["armpit_z"] - 0.03, Z["shoulder_top_z"] + 0.03) & rng(ax, Z["torso_edge_x"] - 0.05, Z["delt_end_x"] + 0.025)
    delt_core = rng(ax, Z["torso_edge_x"] + 0.005, Z["delt_end_x"] - 0.03) & rng(z, Z["armpit_z"] + 0.01, Z["shoulder_top_z"])
    put("deltoid_anterior", delt_zone & (frontT | (arm & frontA)), delt_core & (ny < -0.6) & (nz < 0.5))
    put("deltoid_posterior", delt_zone & (backT | (arm & backA)), delt_core & (ny > 0.55))
    put("deltoid_lateral", delt_zone & arm & topA,
        rng(ax, Z["torso_edge_x"] + 0.005, Z["delt_end_x"] - 0.015) & rng(z, Z["armpit_z"] + 0.03, Z["shoulder_top_z"] + 0.02) & (nz > 0.75) & (np.abs(ny) < 0.45))
    # --- Upper arm
    upper = arm & rng(ax, Z["torso_edge_x"], Z["elbow_x"] + 0.02)
    put("biceps", upper & (ax > Z["delt_end_x"] - 0.05) & frontA,
        arm & rng(ax, Z["delt_end_x"] + 0.008, Z["elbow_x"] - 0.02) & (ny < -0.55))
    put("triceps", upper & (backA | ~topA),
        arm & rng(ax, Z["delt_end_x"] - 0.01, Z["elbow_x"] - 0.02) & ((ny > 0.55) | (nz < -0.6)))
    put("forearms", arm & rng(ax, Z["elbow_x"] - 0.035, Z["wrist_x"] + 0.004),
        arm & rng(ax, Z["elbow_x"] + 0.02, Z["wrist_x"] - 0.025))
    # --- Core
    put("abdominals",
        torso & frontT & (z > hip_line + 0.03) & (z < Z["nipple_z"] + 0.01) & (ax < 0.06),
        torso & frontT & rng(z, Z["iliac_z"] + 0.005, Z["nipple_z"] - 0.035) & (ax < 0.03) & (ny < -0.6), bilateral=False)
    put("obliques",
        torso & rng(z, Z["iliac_z"] - 0.03, Z["nipple_z"]) & rng(ax, 0.035, Z["torso_edge_x"] + 0.02) & (y < ycT + 0.03),
        torso & rng(z, Z["iliac_z"] + 0.01, Z["navel_z"] + 0.02) & rng(ax, 0.065, Z["torso_edge_x"]) & (lat > 0.35) & (ny < 0.2))
    # --- Back
    put("trapezius",
        (torso | head) & backT & rng(z, Z["nipple_z"] - 0.07, Z["neck_z"] + 0.035) & (ax < Z["delt_end_x"] - 0.02),
        torso & backT & ((rng(z, Z["armpit_z"] + 0.025, Z["shoulder_top_z"]) & rng(ax, 0.015, 0.06)) |
                         (rng(z, Z["nipple_z"], Z["armpit_z"]) & rng(ax, 0.01, 0.035))) & (ny > 0.4))
    put("latissimus",
        torso & (backT | (ax > hwT * 0.8)) & rng(z, Z["iliac_z"] - 0.01, Z["armpit_z"] + 0.02) & rng(ax, 0.015, Z["torso_edge_x"] + 0.03),
        torso & backT & rng(z, Z["navel_z"] + 0.01, Z["nipple_z"] - 0.01) & rng(ax, 0.055, Z["torso_edge_x"] - 0.01) & (ny > 0.35))
    put("lower_back",
        torso & backT & rng(z, Z["iliac_z"] - 0.05, Z["navel_z"] + 0.05) & (ax < 0.065),
        torso & backT & rng(z, Z["iliac_z"] + 0.005, Z["navel_z"] + 0.01) & (ax < 0.03) & (ny > 0.6), bilateral=False)
    # --- Glutes
    put("glutes",
        (torso | leg) & (backT | (leg & backL)) & rng(z, Z["glute_fold_z"] - 0.045, Z["iliac_z"] + 0.01) & (ax < Z["torso_edge_x"] + 0.03),
        (backT | (leg & backL)) & rng(z, Z["glute_fold_z"] + 0.025, Z["iliac_z"] - 0.035) & rng(ax, 0.03, 0.085) & (ny > 0.5))
    # --- Thigh
    thigh = leg & rng(z, Z["knee_z"] - 0.01, Z["iliac_z"])
    put("quadriceps", thigh & ((depth_frac < 0.35) | (medial_frac < -0.45)) & (medial_frac < 0.75) & (z > Z["knee_z"] - 0.005),
        leg & rng(z, Z["knee_z"] + 0.03, Z["perineum_z"] - 0.01) & (ny < -0.6))
    put("hamstrings", thigh & (depth_frac > -0.25) & (z < Z["glute_fold_z"] + 0.03),
        leg & rng(z, Z["knee_z"] + 0.05, Z["glute_fold_z"] - 0.03) & (ny > 0.6))
    put("adductors", thigh & (medial_frac > 0.2) & (z > Z["knee_z"] + 0.05),
        leg & rng(z, Z["knee_z"] + 0.09, Z["perineum_z"] - 0.01) & (lat < -0.6))
    # --- Lower leg
    shank = leg & rng(z, Z["ankle_z"] - 0.005, Z["knee_z"] + 0.012)
    put("calves", shank & (depth_frac > -0.3),
        leg & rng(z, Z["ankle_z"] + 0.07, Z["knee_z"] - 0.05) & (ny > 0.55))
    put("tibialis", shank & (depth_frac < 0.2) & (medial_frac < 0.1) & (z > Z["ankle_z"] + 0.015),
        leg & rng(z, Z["ankle_z"] + 0.06, Z["knee_z"] - 0.06) & (ny < -0.4) & (lat > 0.2))

    # --- Neutral structures (never recoloured)
    neutral_seed = (
        (head & ~((z < Z["neck_z"] + 0.035) & backT)) |
        (arm & (ax > Z["wrist_x"] + 0.012)) |                                     # hands
        (leg & (z < Z["ankle_z"] - 0.012)) |                                      # feet
        (leg & rng(z, Z["knee_z"] - 0.022, Z["knee_z"] + 0.012) & (ny < -0.75)) |   # kneecaps
        (leg & rng(z, Z["ankle_z"] + 0.03, Z["knee_z"] - 0.04) & (ny < -0.45) & (lat < -0.15)) |  # tibia shaft
        ((torso | leg) & frontT & (z > Z["perineum_z"] - L.get("pelvis_seed_drop", 0.03)) & (z < hip_line + 0.045)
         & (ax < L.get("pelvis_seed_ax", 0.075))) |  # pelvis front (pubic V); narrower for models wearing briefs
        (torso & frontT & rng(z, Z["clavicle_z"] + 0.005, Z["neck_z"]) & (ax < 0.035)) |  # neck front
        (torso & rng(z, Z["nipple_z"] - 0.02, Z["armpit_z"] - 0.012) & rng(ax, Z["torso_edge_x"] - 0.02, Z["torso_edge_x"] + 0.01) & (lat > 0.8))  # serratus / armpit
    )
    neutral_zone = (
        head | (arm & (ax > Z["wrist_x"] - 0.004)) | (leg & (z < Z["ankle_z"] + 0.005)) |
        (leg & rng(z, Z["knee_z"] - 0.04, Z["knee_z"] + 0.03) & (depth_frac < -0.2)) |
        (leg & rng(z, Z["ankle_z"], Z["knee_z"]) & (depth_frac < 0.0) & (medial_frac > -0.1)) |
        ((torso | leg) & frontT & rng(z, Z["perineum_z"] - L.get("pelvis_zone_drop", 0.05), Z["iliac_z"])
         & (ax < L.get("pelvis_zone_ax", 0.07))) |
        (torso & frontT & rng(z, Z["clavicle_z"] - 0.01, Z["neck_z"]) & (ax < 0.05)) |
        (torso & rng(z, Z["nipple_z"] - 0.04, Z["armpit_z"]) & rng(ax, hwT * 0.85, Z["torso_edge_x"] + 0.02))
    )
    allowed["neutral"] = neutral_zone
    seeds["neutral"] = neutral_seed

    # --- Geodesic watershed with crease penalty
    label_index = {name: i for i, name in enumerate(LABELS)}
    F = len(C)
    best = np.full(F, np.inf)
    owner = np.full(F, -1, dtype=int)
    heap = []
    seed_counts = {}
    for name in LABELS:
        s = seeds.get(name)
        if s is None:
            continue
        s = s & allowed[name]
        seed_counts[name] = int(s.sum())
        for f in np.nonzero(s)[0]:
            if best[f] > 0:
                best[f] = 0.0
                owner[f] = label_index[name]
                heapq.heappush(heap, (0.0, int(f), label_index[name]))
    allowed_matrix = np.stack([allowed[name] for name in LABELS])
    while heap:
        cost, f, lab = heapq.heappop(heap)
        if cost > best[f] or owner[f] != lab:
            continue
        for g, length, concave in adj[f]:
            if not allowed_matrix[lab, g]:
                continue
            c = cost + length * (1.0 + crease * concave * concave)
            if c < best[g]:
                best[g] = c
                owner[g] = lab
                heapq.heappush(heap, (c, g, lab))
    # Faces no label could reach (between incompatible zones) take the label
    # of the nearest assigned surface, with the same crease-aware cost.
    # Faces already assigned in the masked pass are never changed.
    hole = owner < 0
    unassigned = int(hole.sum())
    fill_cost = np.where(hole, np.inf, 0.0)
    heap = [(0.0, int(f), int(owner[f])) for f in np.nonzero(~hole)[0]
            if any(hole[g] for g, _, _ in adj[f])]
    heapq.heapify(heap)
    while heap:
        cost, f, lab = heapq.heappop(heap)
        if cost > fill_cost[f]:
            continue
        for g, length, concave in adj[f]:
            if not hole[g]:
                continue
            c = cost + length * (1.0 + crease * concave * concave)
            if c < fill_cost[g]:
                fill_cost[g] = c
                owner[g] = lab
                heapq.heappush(heap, (c, g, lab))
    owner[owner < 0] = label_index["neutral"]
    seed_counts["_filled_unreachable_faces"] = unassigned

    # Boundary smoothing by crease-aware label diffusion: each label's
    # indicator is diffused over the face graph, with weights that barely
    # cross real grooves, then every face takes its strongest ALLOWED label.
    # This removes the comb artefacts long thin Tripo faces create while
    # keeping boundaries in the anatomical grooves.
    from scipy import sparse
    rows, cols, vals = [], [], []
    for f in range(F):
        for g, length, concave in adj[f]:
            rows.append(f)
            cols.append(g)
            vals.append(1.0 / (1.0 + crease * 4 * concave * concave))
    W = sparse.csr_matrix((vals, (rows, cols)), shape=(F, F))
    deg = np.asarray(W.sum(axis=1)).ravel()
    Wn = sparse.diags(1.0 / np.maximum(deg, 1e-9)) @ W
    P = np.zeros((F, len(LABELS)))
    P[np.arange(F), owner] = 1.0
    for _ in range(int(os.environ.get('VOLTFORM_DIFFUSION', '30'))):
        P = 0.5 * P + 0.5 * (Wn @ P)
    # Final labels: only left/right sidedness and the neutral cores stay hard
    # constraints, so straight zone-mask edges round off into smooth curves.
    side_ok = np.ones((len(LABELS), F), dtype=bool)
    for i, name in enumerate(LABELS):
        if name.endswith("_left"):
            side_ok[i] = x >= -0.004
        elif name.endswith("_right"):
            side_ok[i] = x <= 0.004
    P[~side_ok.T] = -1.0
    owner = P.argmax(axis=1)
    # Only regions far from any muscle stay hard-neutral; pelvis, kneecaps,
    # shins and armpits stay neutral through the diffusion itself, which keeps
    # their outlines smooth.
    hard_neutral = ((head & (z > Z["neck_z"] + 0.03)) |
                    (arm & (ax > Z["wrist_x"] + 0.015)) |
                    (leg & (z < Z["ankle_z"] - 0.015)))
    owner[hard_neutral] = label_index["neutral"]
    return owner, A, seed_counts


def assign_materials(obj, owner, texture=None):
    me = obj.data
    me.materials.clear()
    img = bpy.data.images.load(texture) if texture else None
    for name in LABELS:
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        region = name.rsplit("_", 1)[0] if name.endswith(("_left", "_right")) else name
        r, g, b = PALETTE.get(region, (0.5, 0.5, 0.5))
        if name.endswith("_right"):
            r, g, b = r * 0.72, g * 0.72, b * 0.72
        mat.diffuse_color = (r, g, b, 1)
        bsdf.inputs["Base Color"].default_value = (r, g, b, 1)
        bsdf.inputs["Roughness"].default_value = 0.55
        mat["voltform_review_color"] = (r, g, b)
        if img is not None:
            mat["voltform_texture"] = img.name
        me.materials.append(mat)
    me.polygons.foreach_set("material_index", owner.astype(np.int32))
    me.update()


def segment_via_proxy(obj, L, crease, voxel):
    """Segment a watertight voxel copy, then give every original face the label
    of the nearest proxy face. Loose shells (sports bra, shorts, separate legs)
    then follow the muscle underneath them."""
    from mathutils import kdtree
    proxy = obj.copy()
    proxy.data = obj.data.copy()
    proxy.name = "proxy"
    bpy.context.collection.objects.link(proxy)
    for o in bpy.data.objects:
        o.select_set(o is proxy)
    bpy.context.view_layer.objects.active = proxy
    mod = proxy.modifiers.new("remesh", "REMESH")
    mod.mode = "VOXEL"
    mod.voxel_size = voxel
    bpy.ops.object.modifier_apply(modifier=mod.name)
    if len(proxy.data.polygons) > 140000:
        dec = proxy.modifiers.new("decimate", "DECIMATE")
        dec.ratio = 120000 / len(proxy.data.polygons)
        bpy.ops.object.modifier_apply(modifier=dec.name)
    owner_p, _, seed_counts = segment(proxy, L, crease)

    me_p = proxy.data
    Cp = np.zeros((len(me_p.polygons), 3))
    me_p.polygons.foreach_get("center", Cp.ravel())
    tree = kdtree.KDTree(len(Cp))
    for i, c in enumerate(Cp):
        tree.insert(c, i)
    tree.balance()
    me = obj.data
    C = np.zeros((len(me.polygons), 3))
    A = np.zeros(len(me.polygons))
    me.polygons.foreach_get("center", C.ravel())
    me.polygons.foreach_get("area", A)
    owner = np.array([owner_p[tree.find(c)[1]] for c in C], dtype=np.int64)
    seed_counts["_proxy_faces"] = len(Cp)
    bpy.data.objects.remove(proxy, do_unlink=True)
    for o in bpy.data.objects:
        o.select_set(o is obj)
    bpy.context.view_layer.objects.active = obj
    return owner, A, seed_counts


def refine_boundaries(obj, owner, passes, sigma):
    """Split faces along region boundaries and relabel them from a Gaussian vote
    of the original labels. Tripo meshes have grid-aligned faces, so per-face
    labels show stair-stepped boundaries; the vote turns them into smooth curves.
    Edge splits interpolate UVs, so the texture is unaffected."""
    from mathutils import kdtree
    me = obj.data
    F0 = len(me.polygons)
    C0 = np.zeros((F0, 3))
    A0 = np.zeros(F0)
    me.polygons.foreach_get("center", C0.ravel())
    me.polygons.foreach_get("area", A0)
    tree = kdtree.KDTree(F0)
    for i, c in enumerate(C0):
        tree.insert(c, i)
    tree.balance()
    side_of = np.zeros(len(LABELS))
    for i, name in enumerate(LABELS):
        side_of[i] = 1 if name.endswith("_left") else (-1 if name.endswith("_right") else 0)

    def vote(center, current):
        hits = tree.find_range(center, 2.5 * sigma)
        if not hits:
            return current
        w = np.zeros(len(LABELS))
        for _, idx, dist in hits:
            w[owner[idx]] += A0[idx] * math.exp(-(dist * dist) / (2 * sigma * sigma))
        if center[0] < -0.004:
            w[side_of > 0] = -1
        elif center[0] > 0.004:
            w[side_of < 0] = -1
        return int(w.argmax()) if w.max() > 0 else current

    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    lab_layer = bm.faces.layers.int.new("voltform_label")
    # Triangulation keeps each source face's material index.
    for f in bm.faces:
        f[lab_layer] = f.material_index
    bm.faces.ensure_lookup_table()
    for _ in range(passes):
        boundary_edges = set()
        for f in bm.faces:
            for e in f.edges:
                if any(g[lab_layer] != f[lab_layer] for g in e.link_faces if g is not f):
                    boundary_edges.update(f.edges)
                    break
        if not boundary_edges:
            break
        bmesh.ops.subdivide_edges(bm, edges=list(boundary_edges), cuts=1, use_grid_fill=True)
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
        bm.faces.ensure_lookup_table()
        for f in bm.faces:
            touching = any(g[lab_layer] != f[lab_layer] for e in f.edges for g in e.link_faces)
            if touching or f.calc_area() < np.median(A0) * 0.6:
                f[lab_layer] = vote(f.calc_center_median(), f[lab_layer])
    new_owner = np.array([f[lab_layer] for f in bm.faces], dtype=np.int64)
    bm.faces.layers.int.remove(lab_layer)
    bm.to_mesh(me)
    bm.free()
    me.update()
    areas = np.zeros(len(me.polygons))
    me.polygons.foreach_get("area", areas)
    return new_owner, areas


if __name__ == "__main__":
    args = parse()
    landmarks = json.load(open(args.landmarks))
    obj, removed, filled = load_mesh(args.input, args.min_island, args.fill_holes_below)
    if args.proxy_voxel > 0:
        owner, areas, seed_counts = segment_via_proxy(obj, landmarks, args.crease, args.proxy_voxel)
    else:
        owner, areas, seed_counts = segment(obj, landmarks, args.crease)
    if args.refine > 0:
        obj.data.polygons.foreach_set("material_index", owner.astype(np.int32))
        owner, areas = refine_boundaries(obj, owner, args.refine, args.refine_sigma)
    assign_materials(obj, owner, args.texture)
    stats = {"faces": int(len(owner)), "removed_island_faces": removed, "filled_hole_faces": filled,
             "seed_faces": seed_counts, "regions": {}}
    total = float(areas.sum())
    for i, name in enumerate(LABELS):
        m = owner == i
        stats["regions"][name] = {"faces": int(m.sum()), "area_pct": round(100 * float(areas[m].sum()) / total, 2)}
    stats["empty_regions"] = [n for n, r in stats["regions"].items() if r["faces"] == 0]
    json.dump(stats, open(args.stats, "w"), indent=1)
    bpy.ops.wm.save_as_mainfile(filepath=args.out_blend)
    print(json.dumps({"empty": stats["empty_regions"], "neutral_pct": stats["regions"]["neutral"]["area_pct"]}))
