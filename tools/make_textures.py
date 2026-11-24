"""Generate the addon's textures as uncompressed 32-bit TGA files.

WoW needs power-of-two sizes. Textures are white so the addon can tint them
with SetVertexColor. Run from the repo root:  python tools/make_textures.py
"""
import math
import struct
from pathlib import Path

MEDIA = Path(__file__).resolve().parent.parent / "BoardGames" / "Media"


def write_tga(path, size, pixel):
    """pixel(x, y) -> (r, g, b, a) floats 0..1, y measured from the top."""
    # Image type 2 (uncompressed true colour), 8 alpha bits, rows stored
    # bottom-up (the most widely supported TGA layout).
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x08)
    data = bytearray()
    for y in reversed(range(size)):
        for x in range(size):
            r, g, b, a = (max(0, min(255, round(v * 255))) for v in pixel(x, y))
            data += bytes((b, g, r, a))
    path.write_bytes(header + bytes(data))


def disc(x, y, size=64):
    """A white disc with soft edges, a slight rim and a highlight."""
    c = (size - 1) / 2
    radius = size / 2 - 1
    dx, dy = x - c, y - c
    dist = math.hypot(dx, dy)
    alpha = max(0.0, min(1.0, radius - dist + 0.5))
    edge = dist / radius
    shade = 1.0 - 0.18 * edge ** 2
    if 0.78 < edge < 0.9:
        shade *= 0.82  # inner rim, like a counter's raised edge
    highlight = max(0.0, 1 - math.hypot(dx + c * 0.35, dy + c * 0.35) / (radius * 0.6))
    v = min(1.0, shade + 0.25 * highlight ** 2)
    return (v, v, v, alpha)


if __name__ == "__main__":
    MEDIA.mkdir(parents=True, exist_ok=True)
    write_tga(MEDIA / "disc.tga", 64, disc)
    print("wrote", MEDIA / "disc.tga")
