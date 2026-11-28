"""Post's app icon: one lit amber key on a Braun-style face, after Doit's keys icon.

Drawn at 4x on Apple's 1024 icon grid (824 pt squircle at 100 pt inset), then downsampled.

Usage: uv run --with pillow --with numpy python assets/icon.py assets/icon.png
"""

import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 4
N = 1024 * S

FACE_TOP = (0xE9, 0xE7, 0xE1)
FACE_BOTTOM = (0xDA, 0xD7, 0xD0)
AMBER = (0xF0, 0xA0, 0x20)
AMBER_EDGE = (0xB0, 0x72, 0x10)
SHADE = (0xBC, 0xB8, 0xAF)
RIM = (0x8E, 0x8A, 0x82)


def px(v):
    return int(round(v * S))


def squircle_mask(size, inset, exponent=5.0):
    half = (size - 2 * inset) / 2
    c = size / 2
    ys, xs = np.mgrid[0:size, 0:size].astype(np.float32) + 0.5
    d = np.abs((xs - c) / half) ** exponent + np.abs((ys - c) / half) ** exponent
    return (d <= 1.0).astype(np.float32)


def vertical_gradient(size, top, bottom):
    # Dither before rounding to 8 bits, or the gradient shows rings.
    t = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None, None]
    rgb = (1 - t) * np.array(top, np.float32) + t * np.array(bottom, np.float32)
    rgb = np.broadcast_to(rgb, (size, size, 3)).copy()
    rgb += np.random.default_rng(7).uniform(-0.5, 0.5, rgb.shape).astype(np.float32)
    return np.clip(np.round(rgb), 0, 255).astype(np.uint8)


def circle(draw, cx, cy, r, **kw):
    if "width" in kw:
        kw["width"] = px(kw["width"])
    draw.ellipse([px(cx - r), px(cy - r), px(cx + r), px(cy + r)], **kw)


def main(out):
    face = Image.fromarray(vertical_gradient(N, FACE_TOP, FACE_BOTTOM), "RGB")
    draw = ImageDraw.Draw(face)
    circle(draw, 512, 520, 200, fill=SHADE)
    circle(draw, 512, 512, 200, fill=AMBER, outline=AMBER_EDGE, width=6)

    mask = squircle_mask(N, px(100))
    alpha = Image.fromarray((mask * 255).astype(np.uint8), "L")
    shadow_alpha = alpha.filter(ImageFilter.GaussianBlur(px(14))).point(lambda v: int(v * 0.32))
    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 255), (0, px(10)), shadow_alpha)
    device = face.convert("RGBA")
    device.putalpha(alpha)
    rim = alpha.filter(ImageFilter.MinFilter(px(2) * 2 + 1))
    edge = Image.fromarray(np.clip(np.asarray(alpha, np.int16) - np.asarray(rim, np.int16), 0, 255).astype(np.uint8), "L")
    rim_layer = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    rim_layer.paste((*RIM, 255), (0, 0), edge.point(lambda v: int(v * 0.55)))
    icon = Image.alpha_composite(Image.alpha_composite(shadow, device), rim_layer)
    icon.resize((1024, 1024), Image.LANCZOS).save(out)


if __name__ == "__main__":
    main(sys.argv[1])
