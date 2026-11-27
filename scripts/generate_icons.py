#!/usr/bin/env python3
"""Generate clean PNG icons for TikVault iOS app and Sileo repository using stdlib only."""

import math
import os
import struct
import zlib


def write_png(path: str, width: int, height: int, rgba_bytes: bytearray) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack("!I", len(data)) + tag + data + struct.pack("!I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw.extend(rgba_bytes[y * stride:(y + 1) * stride])

    ihdr = struct.pack("!IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def render_icon(size: int) -> bytearray:
    buf = bytearray(size * size * 4)
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    scale = size / 120.0

    for y in range(size):
        for x in range(size):
            # Dark gradient background (#0F1016 -> #171B2B)
            t = (x + y) / (2.0 * size)
            bg_r = 14 + int(14 * t)
            bg_g = 15 + int(16 * t)
            bg_b = 24 + int(22 * t)

            r, g, b, a = bg_r, bg_g, bg_b, 255

            nx = (x - cx) / scale
            ny = (y - cy) / scale
            dist = math.hypot(nx, ny)

            # Outer subtle ring
            if 41.0 <= dist <= 45.0:
                alpha = 0.25
                r = int(r * (1 - alpha) + 255 * alpha)
                g = int(g * (1 - alpha) + 255 * alpha)
                b = int(b * (1 - alpha) + 255 * alpha)

            # Shield / vault body
            in_vault = (-26.0 <= nx <= 26.0) and (-20.0 <= ny <= 26.0)
            corner_r = math.hypot(max(0.0, abs(nx) - 18.0), max(0.0, abs(ny - 3.0) - 15.0))
            in_rounded_vault = (-26.0 <= nx <= 26.0) and (-20.0 <= ny <= 26.0) and (corner_r <= 8.0)

            # Top shackle / handle of vault
            shackle_dist = math.hypot(nx, ny + 18.0)
            in_shackle = (11.0 <= shackle_dist <= 17.5) and (ny <= -16.0)

            if in_shackle:
                r, g, b = 37, 244, 238  # Cyan

            if in_rounded_vault:
                # Dual-tone cyber accent on edges
                if nx < -14.0 and ny < 16.0:
                    r, g, b = 37, 244, 238  # TikTok cyan
                elif nx > 14.0 and ny > -10.0:
                    r, g, b = 254, 44, 85   # TikTok magenta/red
                else:
                    r, g, b = 28, 32, 48

                # Inner vault dial / music-note inspired keyhole
                dial_dist = math.hypot(nx, ny - 3.0)
                if 8.0 <= dial_dist <= 12.0:
                    r, g, b = 255, 255, 255
                elif dial_dist < 4.5:
                    r, g, b = 37, 244, 238
                elif (-2.5 <= nx <= 2.5) and (3.0 <= ny <= 15.0):
                    r, g, b = 254, 44, 85

            idx = (y * size + x) * 4
            buf[idx] = max(0, min(255, r))
            buf[idx + 1] = max(0, min(255, g))
            buf[idx + 2] = max(0, min(255, b))
            buf[idx + 3] = a

    return buf


def main() -> None:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    targets = {
        os.path.join(root, "Resources", "AppIcon60x60@2x.png"): 120,
        os.path.join(root, "Resources", "AppIcon60x60@3x.png"): 180,
        os.path.join(root, "Resources", "AppIcon76x76@2x.png"): 152,
        os.path.join(root, "repo-template", "CydiaIcon.png"): 120,
    }
    for path, size in targets.items():
        rgba = render_icon(size)
        write_png(path, size, size, rgba)
        print(f"Generated {os.path.relpath(path, root)} ({size}x{size})")


if __name__ == "__main__":
    main()
