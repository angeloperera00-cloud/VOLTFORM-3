"""Make the black-and-white Twin texture from a Tripo colour skin texture.

Usage: python make_bw_texture.py <colour.jpg> <out_bw.jpg>

Skin (warm pixels) is levelled to light grey (0.42-0.92) so the app's status
tint multiplies it into clear colours while muscle and face detail stay;
clothing and hair stay darker grey.
"""
import sys

import numpy as np
from PIL import Image

src, dst = sys.argv[1], sys.argv[2]
a = np.asarray(Image.open(src).convert("RGB")).astype(np.float32) / 255
lum = 0.299 * a[..., 0] + 0.587 * a[..., 1] + 0.114 * a[..., 2]
skin = (a[..., 0] > a[..., 2] + 0.06) & (lum > 0.25)
lo, hi = np.percentile(lum[skin], 2), np.percentile(lum[skin], 98)
g = 0.42 + 0.50 * np.clip((lum - lo) / (hi - lo), 0, 1)
g = np.where(skin, g, np.clip(lum * 1.1, 0, 1) * 0.85)
Image.fromarray((g * 255).astype(np.uint8), "L").save(dst, quality=92)
print(dst, "skin share", round(float(skin.mean()), 2))
