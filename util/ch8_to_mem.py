#!/usr/bin/env python3
"""Convert a CHIP-8 / XO-CHIP ROM (.ch8 / .xo8) into a $readmemh .mem file.

Used for the no-SD-card boot path: set console_top's BOOT_FROM_SD = 0 and
BUILTIN_ROM = "<output>.mem". ram.v loads the file at 0x200, so no @ address
line is written.

Usage: python ch8_to_mem.py tetris.ch8 [tetris.mem]
"""
import sys
from pathlib import Path

MAX_BYTES = 0x10000 - 0x200  # RAM is 64 KiB, ROM starts at 0x200


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    src = Path(sys.argv[1])
    dst = Path(sys.argv[2]) if len(sys.argv) == 3 else src.with_suffix(".mem")

    data = src.read_bytes()
    if not data:
        sys.exit(f"{src} is empty")
    if len(data) > MAX_BYTES:
        sys.exit(f"{src} is {len(data)} bytes; max is {MAX_BYTES}")

    lines = [f"// {src.name}: {len(data)} bytes, loaded at 0x200 by ram.v"]
    for off in range(0, len(data), 2):
        pair = data[off:off + 2]
        hexes = " ".join(f"{b:02X}" for b in pair)
        lines.append(f"{hexes:<5}   // {0x200 + off:04X}")
    dst.write_text("\n".join(lines) + "\n")
    print(f"wrote {dst} ({len(data)} bytes)")


if __name__ == "__main__":
    main()


