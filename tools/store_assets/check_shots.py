"""Sanity-check the captured Play screenshots (the model cannot view images)."""
import glob
import itertools
import os

from PIL import Image, ImageChops

files = sorted(glob.glob(r"D:\.godot\projects\isu6\docs\store\shots\*.png"))
imgs = {f: Image.open(f).convert("RGB") for f in files}
print("files:", [os.path.basename(f) for f in files])

ok = True
for f in files:
    im = imgs[f]
    extrema = im.getextrema()
    maxc = max(max(e) for e in extrema[:3])
    minc = min(min(e) for e in extrema[:3])
    # ~number of distinct colors in a downscaled copy
    nuniq = len(set(im.resize((135, 240)).getdata()))
    status = "OK" if (im.size == (1080, 1920) and maxc > 120 and nuniq > 1500) else "SUSPECT"
    if status != "OK":
        ok = False
    print(f"  {os.path.basename(f)}: {im.size} min={minc} max={maxc} distinct~{nuniq} {status}")

for a, b in itertools.combinations(files, 2):
    bbox = ImageChops.difference(imgs[a], imgs[b]).getbbox()
    span = None if bbox is None else (bbox[2] - bbox[0], bbox[3] - bbox[1])
    print(f"  diff {os.path.basename(a)} vs {os.path.basename(b)}: changed={bbox is not None} span={span}")

print("RESULT:", "PASS" if ok else "CHECK MANUALLY")
