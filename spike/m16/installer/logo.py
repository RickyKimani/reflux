# /// script
# requires-python = ">=3.11"
# dependencies = ["resvg-py==0.2.3", "pillow==11.1.0"]
# ///
"""The logo as NSIS takes pictures, a BMP for each scale and ground:
    uv run spike/m16/installer/logo.py OUT
"""
import io
import pathlib
import sys

import resvg_py
from PIL import Image

root = pathlib.Path(__file__).resolve().parents[3]
out = pathlib.Path(sys.argv[1])
for lockup, height in (("stacked", 116), ("horizontal", 48)):
    for theme, ground in (("light", (255, 255, 255)), ("dark", (32, 32, 32))):
        svg = (root / f"brand/logo/svg/reflux-{lockup}-on-{theme}.svg").read_text(encoding="utf-8")
        for scale in (100, 125, 150, 175, 200, 250, 300):
            png = resvg_py.svg_to_bytes(svg_string=svg, height=round(height * scale / 100))
            pic = Image.open(io.BytesIO(bytes(png))).convert("RGBA")
            page = Image.new("RGB", pic.size, ground)
            page.paste(pic, mask=pic.getchannel("A"))
            page.save(out / f"{lockup}-{theme}-{scale}.bmp")
print("sizes", sum(f.stat().st_size for f in out.glob("*.bmp")) // 1024, "kB before NSIS packs them")
