"""Generate LiquidityPro app icons without external image dependencies."""

from __future__ import annotations

import binascii
import math
import struct
import zlib
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SCALE = 4


def png_chunk(kind: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", binascii.crc32(kind + data) & 0xFFFFFFFF)


def write_png(path: Path, size: int) -> None:
    large = size * SCALE
    pixels = bytearray(large * large * 4)

    def blend(x: int, y: int, color: tuple[int, int, int, int]) -> None:
        if not (0 <= x < large and 0 <= y < large):
            return
        index = (y * large + x) * 4
        alpha = color[3] / 255
        for channel in range(3):
            pixels[index + channel] = round(color[channel] * alpha + pixels[index + channel] * (1 - alpha))
        pixels[index + 3] = 255

    def rect(left: float, top: float, right: float, bottom: float, color: tuple[int, int, int, int]) -> None:
        for y in range(round(top * large), round(bottom * large)):
            for x in range(round(left * large), round(right * large)):
                blend(x, y, color)

    def circle(cx: float, cy: float, radius: float, color: tuple[int, int, int, int]) -> None:
        center_x, center_y, r = cx * large, cy * large, radius * large
        for y in range(max(0, round(center_y - r)), min(large, round(center_y + r))):
            width = math.sqrt(max(0, r * r - (y - center_y) ** 2))
            for x in range(max(0, round(center_x - width)), min(large, round(center_x + width))):
                blend(x, y, color)

    def line(points: list[tuple[float, float]], width: float, color: tuple[int, int, int, int]) -> None:
        radius = width / 2
        for start, end in zip(points, points[1:]):
            x1, y1 = start[0] * large, start[1] * large
            x2, y2 = end[0] * large, end[1] * large
            steps = max(1, round(math.hypot(x2 - x1, y2 - y1)))
            for step in range(steps + 1):
                ratio = step / steps
                circle((x1 + (x2 - x1) * ratio) / large, (y1 + (y2 - y1) * ratio) / large, radius, color)

    # Dark trading-desk tile.
    rect(0, 0, 1, 1, (8, 14, 20, 255))
    circle(0.5, 0.5, 0.43, (18, 27, 35, 255))
    circle(0.5, 0.5, 0.405, (10, 17, 24, 255))

    # Candles and an upward liquidity path.
    for x, high, low, open_y, close_y, green in [
        (0.25, 0.28, 0.69, 0.57, 0.43, True),
        (0.42, 0.38, 0.77, 0.48, 0.63, False),
        (0.59, 0.23, 0.61, 0.51, 0.34, True),
        (0.75, 0.16, 0.49, 0.39, 0.25, True),
    ]:
        tone = (61, 214, 140, 255) if green else (255, 93, 115, 255)
        rect(x - 0.012, high, x + 0.012, low, tone)
        rect(x - 0.055, min(open_y, close_y), x + 0.055, max(open_y, close_y), tone)
    line([(0.20, 0.75), (0.39, 0.65), (0.53, 0.69), (0.78, 0.34)], 0.025, (212, 168, 83, 255))
    circle(0.78, 0.34, 0.038, (212, 168, 83, 255))

    # LP monogram at the base.
    rect(0.22, 0.77, 0.27, 0.89, (235, 240, 244, 255))
    rect(0.22, 0.85, 0.36, 0.89, (235, 240, 244, 255))
    rect(0.42, 0.77, 0.47, 0.89, (212, 168, 83, 255))
    rect(0.44, 0.77, 0.55, 0.81, (212, 168, 83, 255))
    rect(0.53, 0.79, 0.58, 0.85, (212, 168, 83, 255))
    rect(0.44, 0.84, 0.55, 0.88, (212, 168, 83, 255))

    # Box-filter supersampling.
    output = bytearray(size * size * 4)
    for y in range(size):
        for x in range(size):
            target = (y * size + x) * 4
            for channel in range(4):
                total = 0
                for sy in range(SCALE):
                    for sx in range(SCALE):
                        source = (((y * SCALE + sy) * large + x * SCALE + sx) * 4) + channel
                        total += pixels[source]
                output[target + channel] = total // (SCALE * SCALE)

    raw = b"".join(b"\x00" + output[row * size * 4 : (row + 1) * size * 4] for row in range(size))
    encoded = b"\x89PNG\r\n\x1a\n"
    encoded += png_chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
    encoded += png_chunk(b"IDAT", zlib.compress(raw, 9))
    encoded += png_chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(encoded)


def main() -> None:
    web = ROOT / "frontend" / "web"
    for name, size in [
        ("icons/Icon-192.png", 192),
        ("icons/Icon-512.png", 512),
        ("icons/Icon-maskable-192.png", 192),
        ("icons/Icon-maskable-512.png", 512),
        ("favicon.png", 64),
    ]:
        write_png(web / name, size)

    android = ROOT / "frontend" / "android" / "app" / "src" / "main" / "res"
    for density, size in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)]:
        write_png(android / f"mipmap-{density}" / "ic_launcher.png", size)


if __name__ == "__main__":
    main()
