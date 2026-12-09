"""Standardise the exercise photos in Assets.xcassets to one professional format.

Usage: python Tools/standardize_exercise_images.py <Assets.xcassets> [--only Name] [--preview out.png] [--dry-run]

Run it once on the original PNGs. It also creates ExercisePlaceholder (the app's
fallback image, which was missing) from the gym background of one photo.

Every exercise imageset (names listed in EXERCISE_SETS) becomes:
  * 3:2 landscape, 1500 x 1000 px, so the workout card and list thumbnails
    always fill the same frame (no side bars on portrait photos);
  * framed on the athlete: the crop is centred on the person (skin and muscle
    highlights are the saturated, bright pixels on the dark gym background);
  * portrait photos too tall to crop are widened with their own outer
    background (edge strips mirrored, blurred, desaturated, darkened), blended
    with a soft edge;
  * the same tonal finish: black point set to a common level, gentle contrast
    and light sharpening;
  * JPEG (quality 86) instead of a ~2 MB PNG.
The imageset's Contents.json is updated and the old file removed. Originals
stay in git history.
"""
import argparse
import json
import os

import numpy as np
from PIL import Image, ImageFilter

EXERCISE_SETS = [
    "ArnoldPress", "BackSquat", "BarbellBenchPress", "BarbellRow", "Bent-OverRow", "Biceps_Curl",
    "Cable Row", "CableFly", "Cable_Crunch", "Close Grip Bench Press",
]  # plus every imageset whose name starts with "Exercise"
OUT_W, OUT_H = 1500, 1000
ASPECT = OUT_W / OUT_H


def subject_box(img):
    """Bounding box of the athlete: saturated, reasonably bright pixels (skin, highlights)."""
    small = img.copy()
    small.thumbnail((300, 300))
    hsv = np.asarray(small.convert("HSV")).astype(np.float32) / 255
    mask = (hsv[..., 1] > 0.28) & (hsv[..., 2] > 0.22)
    if mask.sum() < 50:
        return (0, 0, img.width, img.height)
    rows = np.where(mask.sum(axis=1) > max(2, mask.shape[1] * 0.01))[0]
    cols = np.where(mask.sum(axis=0) > max(2, mask.shape[0] * 0.01))[0]
    if len(rows) == 0 or len(cols) == 0:
        return (0, 0, img.width, img.height)
    sx, sy = img.width / small.width, img.height / small.height
    return (cols[0] * sx, rows[0] * sy, (cols[-1] + 1) * sx, (rows[-1] + 1) * sy)


def frame(img):
    W, H = img.size
    x0, y0, x1, y1 = subject_box(img)
    sh = y1 - y0
    # Padding: headroom above, room for black shoes below, breathing room at the sides.
    y0 = max(0, y0 - 0.07 * sh)
    y1 = min(H, y1 + 0.12 * sh)
    x0 = max(0, x0 - 0.06 * W)
    x1 = min(W, x1 + 0.06 * W)
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    if W / H >= ASPECT:
        cw = H * ASPECT
        if cw >= x1 - x0:
            left = min(max(0, cx - cw / 2), W - cw)
            return img.crop((round(left), 0, round(left + cw), H)), False
        return extend(img.crop((0, 0, W, H))), True
    ch = W / ASPECT
    if ch >= y1 - y0:
        top = min(max(0, cy - ch / 2), H - ch)
        return img.crop((0, round(top), W, round(top + ch))), False
    # Too tall to crop: keep the athlete's full height, widen the canvas.
    hc = min(H, max(y1 - y0, ch))
    top = min(max(0, cy - hc / 2), H - hc)
    return extend(img.crop((0, round(top), W, round(top + hc)))), True


def extend(part):
    """Widen to 3:2 with the photo's own outer background: the left and right edge
    strips are mirrored outward, blurred, desaturated and darkened, then the photo
    is blended on top with a soft edge. Mirroring keeps the seam continuous and
    keeps the athlete out of the fill."""
    w, h = part.size
    cw = round(h * ASPECT)
    if cw <= w:
        return part
    gap = (cw - w) // 2 + 1
    strip = max(8, round(w * 0.12))
    canvas = Image.new("RGB", (cw, h))

    def side(box, flip_to_left):
        s = part.crop(box).transpose(Image.FLIP_LEFT_RIGHT)
        s = s.resize((gap + strip, h))
        grey = s.convert("L").convert("RGB")
        s = Image.blend(grey, s, 0.25).filter(ImageFilter.GaussianBlur(h / 35))
        return Image.eval(s, lambda v: int(v * 0.5))

    canvas.paste(side((0, 0, strip, h), True), (0, 0))
    right = side((w - strip, 0, w, h), False)
    canvas.paste(right, (cw - right.width, 0))
    feather = max(8, round(w * 0.06))
    ramp = np.ones(w, dtype=np.float32)
    ramp[:feather] = np.linspace(0, 1, feather)
    ramp[-feather:] = np.linspace(1, 0, feather)
    mask = Image.fromarray((np.tile(ramp, (h, 1)) * 255).astype(np.uint8), "L")
    canvas.paste(part, ((cw - w) // 2, 0), mask)
    return canvas


def finish(img):
    a = np.asarray(img).astype(np.float32) / 255
    lum = a @ np.array([0.299, 0.587, 0.114], dtype=np.float32)
    lo, hi = np.percentile(lum, 1), np.percentile(lum, 99.6)
    a = np.clip((a - lo) / max(1e-3, hi - lo) * (0.97 - 0.015) + 0.015, 0, 1)
    a = a + 0.06 * (a - a * a) * (2 * a - 1) * 2      # gentle S-curve
    out = Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8), "RGB")
    out = out.resize((OUT_W, OUT_H), Image.LANCZOS)
    return out.filter(ImageFilter.UnsharpMask(radius=1.2, percent=55, threshold=2))


def make_placeholder(root, source):
    """ExercisePlaceholder: the gym background only (outer strips of one photo,
    mirrored, blurred and darkened), for exercises without their own photo."""
    path = os.path.join(root, "ExercisePlaceholder.imageset")
    os.makedirs(path, exist_ok=True)
    img = Image.open(source).convert("RGB")
    w, h = img.size
    strip = round(w * 0.2)
    left = img.crop((0, 0, strip, h))
    right = img.crop((w - strip, 0, w, h))
    base = Image.new("RGB", (strip * 4, h))
    for i, part in enumerate((left, left.transpose(Image.FLIP_LEFT_RIGHT),
                              right.transpose(Image.FLIP_LEFT_RIGHT), right)):
        base.paste(part, (i * strip, 0))
    base = base.resize((OUT_W, OUT_H)).filter(ImageFilter.GaussianBlur(28))
    base = Image.blend(base.convert("L").convert("RGB"), base, 0.35)
    base = Image.eval(base, lambda v: int(v * 0.55))
    base.save(os.path.join(path, "ExercisePlaceholder.jpg"), "JPEG", quality=86, optimize=True, progressive=True)
    json.dump({"images": [{"filename": "ExercisePlaceholder.jpg", "idiom": "universal", "scale": "1x"},
                          {"idiom": "universal", "scale": "2x"}, {"idiom": "universal", "scale": "3x"}],
               "info": {"author": "xcode", "version": 1}},
              open(os.path.join(path, "Contents.json"), "w"), indent=2)
    print("ExercisePlaceholder created")


def imagesets(root):
    for d in sorted(os.listdir(root)):
        if not d.endswith(".imageset"):
            continue
        name = d[:-9]
        if (name in EXERCISE_SETS or name.startswith("Exercise")) and name != "ExercisePlaceholder":
            yield name, os.path.join(root, d)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("assets")
    p.add_argument("--only")
    p.add_argument("--preview")
    p.add_argument("--dry-run", action="store_true")
    args = p.parse_args()
    tiles = []
    for name, path in imagesets(args.assets):
        if args.only and name != args.only:
            continue
        contents_path = os.path.join(path, "Contents.json")
        contents = json.load(open(contents_path))
        entry = next((i for i in contents["images"] if "filename" in i), None)
        if entry is None:
            continue
        src = os.path.join(path, entry["filename"])
        img = Image.open(src).convert("RGB")
        framed, extended = frame(img)
        out = finish(framed)
        tiles.append((name, out, extended))
        if args.dry_run:
            continue
        jpg = name + ".jpg"
        out.save(os.path.join(path, jpg), "JPEG", quality=86, optimize=True, progressive=True)
        if entry["filename"] != jpg:
            os.remove(src)
            entry["filename"] = jpg
            json.dump(contents, open(contents_path, "w"), indent=2)
        print(f"{name}: {img.width}x{img.height} -> {OUT_W}x{OUT_H}{' (widened)' if extended else ''}, "
              f"{os.path.getsize(os.path.join(path, jpg)) // 1024} KB")
    if not args.dry_run and not args.only:
        if not os.path.isdir(os.path.join(args.assets, "ExercisePlaceholder.imageset")):
            make_placeholder(args.assets, os.path.join(args.assets, "ExerciseLatPulldown.imageset", "ExerciseLatPulldown.jpg"))
    if args.preview and tiles:
        tw, th = 300, 200
        cols = 6
        sheet = Image.new("RGB", (cols * tw, ((len(tiles) + cols - 1) // cols) * th), (20, 20, 20))
        for i, (_, im, _) in enumerate(tiles):
            sheet.paste(im.resize((tw, th)), ((i % cols) * tw, (i // cols) * th))
        sheet.save(args.preview)


if __name__ == "__main__":
    main()
