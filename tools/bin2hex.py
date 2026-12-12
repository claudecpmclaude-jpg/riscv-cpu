#!/usr/bin/env python3
"""Convert a flat binary image into $readmemh format: one little-endian
32-bit word per line, starting at address 0, padded to the 64 KiB RAM."""

import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: bin2hex.py <in.bin> <out.hex>", file=sys.stderr)
        return 2
    data = Path(sys.argv[1]).read_bytes()
    data += b"\x00" * (-len(data) % 4)
    if len(data) > 64 * 1024:
        print(f"image is {len(data)} bytes, larger than the 64 KiB RAM", file=sys.stderr)
        return 1
    data += b"\x00" * (64 * 1024 - len(data))  # fill the whole RAM image
    words = [int.from_bytes(data[i : i + 4], "little") for i in range(0, len(data), 4)]
    Path(sys.argv[2]).write_text("".join(f"{w:08x}\n" for w in words))
    return 0


if __name__ == "__main__":
    sys.exit(main())
