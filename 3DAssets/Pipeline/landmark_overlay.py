"""Draw landmark lines over orthographic front/back renders for review.

Usage: python landmark_overlay.py <landmarks.json> <out.png> <front.png> <back.png> <bbox: minx,maxx,minz,maxz>
Render with render_views.py (no --zoom) first; the mapping matches its camera.
"""
import json
import sys

from PIL import Image, ImageDraw

lm = json.load(open(sys.argv[1]))
out = sys.argv[2]
front, back = Image.open(sys.argv[3]).convert("RGB"), Image.open(sys.argv[4]).convert("RGB")
minx, maxx, minz, maxz = [float(v) for v in sys.argv[5].split(",")]
W, H = front.size
span = max(maxx - minx, maxz - minz) * 1.05
cx, cz = (minx + maxx) / 2, (minz + maxz) / 2


def px(x):
    return W / 2 + (x - cx) / span * W


def pz(z):
    return H / 2 - (z - cz) / span * H


sheet = Image.new("RGB", (W * 2, H))
for i, img in enumerate((front, back)):
    d = ImageDraw.Draw(img)
    for k, v in lm.items():
        if k.endswith("_z"):
            d.line([(0, pz(v)), (W, pz(v))], fill=(0, 255, 255), width=1)
            d.text((4, pz(v) - 11), k, fill=(0, 255, 255))
        elif k.endswith("_x"):
            for s in (1, -1):
                d.line([(px(s * v), 0), (px(s * v), H)], fill=(255, 255, 0), width=1)
            d.text((px(v) + 3, 4 + 12 * list(lm).index(k) % 60), k, fill=(255, 255, 0))
    sheet.paste(img, (i * W, 0))
sheet.save(out)
