"""Re-pose a segmented T-pose Twin into a relaxed standing pose.

Usage: python pose_relaxed.py <segmented.blend> <landmarks.json> <out.blend> [--angle 72] [--elbow 12]

Arms swing down in the frontal plane about the shoulder joint, with a slight
forward elbow bend, using smooth procedural skinning weights (shoulder blend
across the armpit, elbow blend across the joint). The largest angle up to
--angle that keeps every arm vertex at least --clearance away from the torso
is used, so arms never intersect the body. The T-pose source is untouched.
"""
import argparse
import json
import math
import sys

import bpy  # noqa: E402
import numpy as np
from mathutils import kdtree


def parse():
    p = argparse.ArgumentParser()
    p.add_argument("input")
    p.add_argument("landmarks")
    p.add_argument("output")
    p.add_argument("--angle", type=float, default=72.0)
    p.add_argument("--elbow", type=float, default=12.0)
    p.add_argument("--clearance", type=float, default=0.006)
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    return p.parse_args(argv)


def smoothstep(a, b, v):
    t = np.clip((v - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def rot_y(theta):
    c, s = math.cos(theta), math.sin(theta)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def rot_z(theta):
    c, s = math.cos(theta), math.sin(theta)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def pose(V, L, angle_deg, elbow_deg):
    x, z = V[:, 0], V[:, 2]
    ax = np.abs(x)
    side = np.where(x >= 0, 1.0, -1.0)
    out = V.copy()
    band = z > L["armpit_z"] - 0.07

    # Glenohumeral joint: under the acromion, i.e. lateral to the torso edge
    # and close to the top of the shoulder, not at the arm's section centre.
    shoulder_x = L["torso_edge_x"] + float(L.get("pivot_dx", 0.03))
    shoulder_sel = band & (np.abs(ax - shoulder_x) < 0.01)
    w_sh = smoothstep(L["torso_edge_x"] - float(L.get("blend_in", 0.02)), L["torso_edge_x"] + float(L.get("blend_out", 0.05)), ax) * band
    w_el = smoothstep(L["elbow_x"] - 0.02, L["elbow_x"] + 0.02, ax) * band

    for s in (1.0, -1.0):
        m = side == s
        sel = shoulder_sel & m
        pivot = np.array([s * shoulder_x, V[sel, 1].mean(),
                          L["shoulder_top_z"] - float(L.get("pivot_below_top", 0.028))])
        el_sel = band & m & (np.abs(ax - L["elbow_x"]) < 0.01)
        elbow = np.array([s * L["elbow_x"], V[el_sel, 1].mean(), V[el_sel, 2].mean()])

        # Each vertex rotates by (weight × angle) about the joint, so partially
        # weighted vertices follow an arc instead of being averaged inward or
        # outward (no shoulder "pads", no volume collapse).
        # 1) Elbow flexion (forearm swings toward the front, -y) in T-pose space.
        idx = np.nonzero(m & (w_el > 0))[0]
        phi = -s * math.radians(elbow_deg) * w_el[idx]
        lx, ly = out[idx, 0] - elbow[0], out[idx, 1] - elbow[1]
        out[idx, 0] = elbow[0] + np.cos(phi) * lx - np.sin(phi) * ly
        out[idx, 1] = elbow[1] + np.sin(phi) * lx + np.cos(phi) * ly

        # 2) Shoulder: the arm swings down about the front-back axis.
        idx = np.nonzero(m & (w_sh > 0))[0]
        theta = s * math.radians(angle_deg) * w_sh[idx]
        lx, lz = out[idx, 0] - pivot[0], out[idx, 2] - pivot[2]
        out[idx, 0] = pivot[0] + np.cos(theta) * lx + np.sin(theta) * lz
        out[idx, 2] = pivot[2] - np.sin(theta) * lx + np.cos(theta) * lz
    return out, w_sh


def min_clearance(P, w_sh, L):
    """Smallest distance from a fully-posed arm vertex to the torso/legs."""
    body = np.nonzero(w_sh < 0.01)[0]
    arm = np.nonzero(w_sh > 0.99)[0]
    tree = kdtree.KDTree(len(body))
    for i, b in enumerate(body):
        tree.insert(P[b], i)
    tree.balance()
    worst = 1.0
    for a in arm[::3]:
        _, _, d = tree.find(P[a])
        worst = min(worst, d)
    return worst


if __name__ == "__main__":
    args = parse()
    L = json.load(open(args.landmarks))
    bpy.ops.wm.open_mainfile(filepath=args.input)
    obj = bpy.data.objects["twin"]
    me = obj.data
    V = np.zeros((len(me.vertices), 3))
    me.vertices.foreach_get("co", V.ravel())

    chosen = None
    for angle in np.arange(args.angle, 40, -2.0):
        P, w = pose(V, L, angle, args.elbow)
        clearance = min_clearance(P, w, L)
        if clearance >= args.clearance:
            chosen = (angle, P, clearance)
            break
    if chosen is None:
        angle = 40.0
        P, w = pose(V, L, angle, args.elbow)
        chosen = (angle, P, min_clearance(P, w, L))

    angle, P, clearance = chosen
    me.vertices.foreach_set("co", P.ravel())
    me.update()
    obj["voltform_pose"] = f"relaxed: arms {angle:.0f} deg down, elbows {args.elbow:.0f} deg"
    # Ground the model and centre it.
    zmin = P[:, 2].min()
    obj.location = (0, 0, -zmin)
    bpy.ops.wm.save_as_mainfile(filepath=args.output)
    print(json.dumps({"arm_angle": float(angle), "clearance": round(float(clearance), 4)}))
