#!/usr/bin/env python3
"""Random RV32I program generator for co-simulation.

The programs are built to stress the pipeline rather than to compute
anything: sources are drawn mostly from the last few destinations (so most
instructions depend on the one or two before them), loads are often used
right away, and forward branches, jumps and short counted loops keep the
branch predictor and the flush logic busy. Every program terminates: jumps
only go forward, and loops use a dedicated counter register.

Register use: x31 = data base (0x8000), x30 = loop counter, x1..x29 random.
"""

from __future__ import annotations

import argparse
import random
from pathlib import Path

DATA_BASE = 0x8000
DATA_WORDS = 512
IMAGE_SIZE = 64 * 1024
BASE, LOOP = 31, 30
POOL = list(range(1, 30))


# ---------------------------------------------------------------- encoders
def r_type(f7: int, rs2: int, rs1: int, f3: int, rd: int, op: int) -> int:
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def i_type(imm: int, rs1: int, f3: int, rd: int, op: int) -> int:
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def s_type(imm: int, rs2: int, rs1: int, f3: int) -> int:
    imm &= 0xFFF
    return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | 0x23


def b_type(imm: int, rs2: int, rs1: int, f3: int) -> int:
    imm &= 0x1FFF
    return (
        ((imm >> 12) << 31)
        | (((imm >> 5) & 0x3F) << 25)
        | (rs2 << 20)
        | (rs1 << 15)
        | (f3 << 12)
        | (((imm >> 1) & 0xF) << 8)
        | (((imm >> 11) & 1) << 7)
        | 0x63
    )


def u_type(imm20: int, rd: int, op: int) -> int:
    return ((imm20 & 0xFFFFF) << 12) | (rd << 7) | op


def j_type(imm: int, rd: int) -> int:
    imm &= 0x1FFFFF
    return (
        ((imm >> 20) << 31)
        | (((imm >> 1) & 0x3FF) << 21)
        | (((imm >> 11) & 1) << 20)
        | (((imm >> 12) & 0xFF) << 12)
        | (rd << 7)
        | 0x6F
    )


def li(rd: int, value: int) -> list[int]:
    value &= 0xFFFFFFFF
    lo = value & 0xFFF
    if lo >= 0x800:
        lo -= 0x1000
    hi = ((value - lo) >> 12) & 0xFFFFF
    return [u_type(hi, rd, 0x37), i_type(lo, rd, 0, rd, 0x13)]


R_OPS = [
    (0, 0),
    (0x20, 0),
    (0, 1),
    (0, 2),
    (0, 3),
    (0, 4),
    (0, 5),
    (0x20, 5),
    (0, 6),
    (0, 7),
]
I_OPS = [0, 2, 3, 4, 6, 7]
BRANCH_F3 = [0, 1, 4, 5, 6, 7]
LOADS = [(0, 1), (1, 2), (2, 4), (4, 1), (5, 2)]  # (funct3, size)
STORES = [(0, 1), (1, 2), (2, 4)]


class Generator:
    def __init__(self, rng: random.Random) -> None:
        self.rng = rng
        self.recent: list[int] = []

    def dst(self) -> int:
        rd = self.rng.choice([*POOL, 0])  # occasionally write x0
        if rd:
            self.recent = [rd, *self.recent][:4]
        return rd

    def src(self) -> int:
        if self.recent and self.rng.random() < 0.7:
            return self.rng.choice(self.recent[:2] if self.rng.random() < 0.7 else self.recent)
        return self.rng.choice([*POOL, 0])

    def mem_offset(self, size: int) -> int:
        return self.rng.randrange(0, min(DATA_WORDS * 4, 2048), size)

    # Each block is a list of words; control flow never lands inside a block.
    def simple(self, allow_loop_reg: bool = True) -> list[int]:
        rng = self.rng
        kind = rng.choices(
            ["r", "i", "shift", "lui", "auipc", "load", "store", "csr"],
            weights=[30, 25, 8, 4, 3, 15, 12, 3],
        )[0]
        if kind == "r":
            f7, f3 = rng.choice(R_OPS)
            a, b = self.src(), self.src()
            return [r_type(f7, b, a, f3, self.dst(), 0x33)]
        if kind == "i":
            a = self.src()
            return [i_type(rng.randrange(-2048, 2048), a, rng.choice(I_OPS), self.dst(), 0x13)]
        if kind == "shift":
            f3, f7 = rng.choice([(1, 0), (5, 0), (5, 0x20)])
            a = self.src()
            return [i_type((f7 << 5) | rng.randrange(32), a, f3, self.dst(), 0x13)]
        if kind == "lui":
            return [u_type(rng.randrange(1 << 20), self.dst(), 0x37)]
        if kind == "auipc":
            return [u_type(rng.randrange(1 << 20), self.dst(), 0x17)]
        if kind == "load":
            f3, size = rng.choice(LOADS)
            return [i_type(self.mem_offset(size), BASE, f3, self.dst(), 0x03)]
        if kind == "store":
            f3, size = rng.choice(STORES)
            return [s_type(self.mem_offset(size), self.src(), BASE, f3)]
        # rdinstret (exact in both models) or rdcycle (taken from the RTL)
        csr = rng.choice([0xC02, 0xC00, 0xC82])
        return [i_type(csr, 0, 2, self.dst(), 0x73)]

    def program(self, length: int) -> list[int]:
        rng = self.rng
        code: list[int] = []
        for reg in range(1, 30):
            code += li(reg, rng.randrange(1 << 32))
        code += li(BASE, DATA_BASE)

        blocks: list[list[int]] = []
        while sum(len(b) for b in blocks) < length:
            roll = rng.random()
            if roll < 0.75:
                blocks.append(self.simple())
            elif roll < 0.85:
                blocks.append(
                    [
                        "BRANCH",
                        rng.choice(BRANCH_F3),
                        self.src(),
                        self.src(),
                        rng.randint(1, 4),
                    ]
                )
            elif roll < 0.90:
                blocks.append(["JAL", self.dst(), rng.randint(1, 4)])
            elif roll < 0.94:
                blocks.append(["JALR", self.dst(), rng.choice(POOL), rng.randint(0, 3)])
            else:
                blocks.append(self.loop())

        # Resolve forward targets: skip N following blocks.
        offsets, pc = [], len(code) * 4
        sizes = [2 if b[0] == "JALR" else (1 if isinstance(b[0], str) else len(b)) for b in blocks]
        for s in sizes:
            offsets.append(pc)
            pc += 4 * s
        end_pc = pc
        offsets.append(end_pc)

        def target(i: int, skip: int) -> int:
            return offsets[min(i + 1 + skip, len(blocks))]

        for i, b in enumerate(blocks):
            here = offsets[i]
            if b[0] == "BRANCH":
                _, f3, a, c, skip = b
                code.append(b_type(target(i, skip) - here, c, a, f3))
            elif b[0] == "JAL":
                _, rd, skip = b
                code.append(j_type(target(i, skip) - here, rd))
            elif b[0] == "JALR":
                _, rd, tmp, skip = b
                # auipc tmp, 0 ; jalr rd, off(tmp)
                off = target(i, skip) - here
                code.append(u_type(0, tmp, 0x17))
                code.append(i_type(off, tmp, 0, rd, 0x67))
            else:
                code += b

        # Epilogue: report success through TOHOST.
        code += li(BASE, 0x10000)
        code += [i_type(1, 0, 0, LOOP, 0x13), s_type(0, LOOP, BASE, 2)]
        code += [j_type(0, 0)]
        return code

    def loop(self) -> list[int]:
        """li x30, n ; body ; addi x30, x30, -1 ; bne x30, x0, body"""
        rng = self.rng
        body: list[int] = []
        for _ in range(rng.randint(1, 4)):
            body += self.simple()
        head = li(LOOP, rng.randint(2, 6))
        branch_off = -4 * (len(body) + 1)
        return head + body + [i_type(-1, LOOP, 0, LOOP, 0x13), b_type(branch_off, 0, LOOP, 1)]


def generate(seed: int, length: int) -> bytes:
    rng = random.Random(seed)
    code = Generator(rng).program(length)
    if len(code) * 4 > DATA_BASE:
        raise ValueError("program too long")
    image = bytearray(IMAGE_SIZE)
    for i, w in enumerate(code):
        image[4 * i : 4 * i + 4] = w.to_bytes(4, "little")
    for i in range(DATA_WORDS):
        image[DATA_BASE + 4 * i : DATA_BASE + 4 * i + 4] = rng.randrange(1 << 32).to_bytes(4, "little")
    return bytes(image)


def write_hex(image: bytes, path: Path) -> None:
    words = [int.from_bytes(image[i : i + 4], "little") for i in range(0, len(image), 4)]
    path.write_text("".join(f"{w:08x}\n" for w in words))


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--length", type=int, default=400)
    ap.add_argument("out")
    args = ap.parse_args()
    write_hex(generate(args.seed, args.length), Path(args.out))
