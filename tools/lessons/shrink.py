# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["pillow==11.3.0"]
# ///
"""Make the lessons' and the user guide's pictures small enough to keep: 256 colours each, about a
third of the size, with nothing the eye can see gone from a window's flat
colours. Run it after tools/lessons/make.mjs --pictures, then make the
lessons again so that the documents hold the small ones:

    uv run --python <python 3.13> tools/lessons/shrink.py

A picture already in 256 colours is left alone.
"""

import sys
from pathlib import Path

from PIL import Image

repo = Path(__file__).resolve().parents[2]
pictures = [*repo.glob("examples/lessons/*/img/*.png"), *repo.glob("docs/user-guide/*/*/img/*.png")]
before = after = 0
for path in sorted(pictures):
    with Image.open(path) as picture:
        if picture.mode == "P":
            continue
        small = picture.convert("RGB").quantize(256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    before += path.stat().st_size
    small.save(path, optimize=True)
    after += path.stat().st_size
print(f"{before / 2**20:.2f} MiB to {after / 2**20:.2f}")
sys.exit(0)
