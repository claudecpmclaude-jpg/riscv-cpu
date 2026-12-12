#!/usr/bin/env python3
"""Instruction-set simulator for RV32I + the read-only counter CSRs.

This is the reference model the RTL is checked against. It is written to be
read next to the ISA manual, not to be fast: one instruction per step(), no
pipeline, no timing. Each step returns the same retirement record the
testbench prints, so the two can be compared field by field.
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

RAM_SIZE = 64 * 1024
TOHOST = 0x0001_0000
CONSOLE = 0x0001_0004
MASK32 = 0xFFFF_FFFF

CAUSE_INSN_MISALIGNED = 0
CAUSE_ILLEGAL = 2
CAUSE_BREAKPOINT = 3
CAUSE_LOAD_MISALIGNED = 4
CAUSE_STORE_MISALIGNED = 6
CAUSE_ECALL = 11

COUNTER_CSRS = {0xC00, 0xC01, 0xC02, 0xC80, 0xC81, 0xC82}


def sext(value: int, bits: int) -> int:
    sign = 1 << (bits - 1)
    return ((value & ((1 << bits) - 1)) ^ sign) - sign


def signed(value: int) -> int:
    return sext(value, 32)


class BusError(Exception):
    pass


@dataclass
class Retire:
    pc: int
    insn: int
    rd: int = 0
    rd_wdata: int = 0
    mem_addr: int = 0
    mem_rmask: int = 0
    mem_wmask: int = 0
    mem_wdata: int = 0
    trap: int | None = None

    def format(self) -> str:
        """Same text the testbench writes for this instruction."""
        if self.trap is not None:
            return f"{self.pc:08x} {self.insn:08x} TRAP {self.trap}"
        return (
            f"{self.pc:08x} {self.insn:08x} {self.rd:02d} {self.rd_wdata:08x} "
            f"{self.mem_addr:08x} {self.mem_rmask:x} {self.mem_wmask:x} {self.mem_wdata:08x}"
        )


class ISS:
    def __init__(self, image: bytes) -> None:
        if len(image) > RAM_SIZE:
            raise ValueError("image larger than RAM")
        self.mem = bytearray(RAM_SIZE)
        self.mem[: len(image)] = image
        self.x = [0] * 32
        self.pc = 0
        self.instret = 0
        self.cycle_source: Callable[[int], int] = lambda csr: self.instret
        self.tohost: int | None = None
        self.console = bytearray()

    @classmethod
    def from_hex(cls, path: str | Path) -> ISS:
        words = [int(line, 16) for line in Path(path).read_text().split()]
        return cls(b"".join(w.to_bytes(4, "little") for w in words))

    # ------------------------------------------------------------ memory
    def _load_word(self, addr: int) -> int:
        if addr >= RAM_SIZE:
            raise BusError(f"load from unmapped address {addr:08x}")
        base = addr & ~3
        return int.from_bytes(self.mem[base : base + 4], "little")

    def _store(self, addr: int, wmask: int, wdata: int) -> None:
        base = addr & ~3
        if base == TOHOST:
            self.tohost = wdata
            return
        if base == CONSOLE & ~3:
            self.console.append(wdata & 0xFF)
            return
        if base >= RAM_SIZE:
            raise BusError(f"store to unmapped address {addr:08x}")
        for i in range(4):
            if wmask >> i & 1:
                self.mem[base + i] = (wdata >> (8 * i)) & 0xFF

    # ------------------------------------------------------------ execute
    def step(self) -> Retire:
        pc = self.pc
        insn = self._load_word(pc)
        r = Retire(pc=pc, insn=insn)

        opcode = insn & 0x7F
        rd = (insn >> 7) & 0x1F
        f3 = (insn >> 12) & 0x7
        rs1 = (insn >> 15) & 0x1F
        rs2 = (insn >> 20) & 0x1F
        f7 = insn >> 25
        a = self.x[rs1]
        b = self.x[rs2]
        imm_i = sext(insn >> 20, 12)
        imm_s = sext(((insn >> 25) << 5) | ((insn >> 7) & 0x1F), 12)
        imm_b = sext(
            ((insn >> 31) << 12)
            | (((insn >> 7) & 1) << 11)
            | (((insn >> 25) & 0x3F) << 5)
            | (((insn >> 8) & 0xF) << 1),
            13,
        )
        imm_u = insn & 0xFFFF_F000
        imm_j = sext(
            ((insn >> 31) << 20)
            | (((insn >> 12) & 0xFF) << 12)
            | (((insn >> 20) & 1) << 11)
            | (((insn >> 21) & 0x3FF) << 1),
            21,
        )

        next_pc = (pc + 4) & MASK32
        result: int | None = None  # value for rd, None if no write

        def trap(cause: int) -> Retire:
            r.trap = cause
            return r

        if opcode == 0b0110111:  # LUI
            result = imm_u
        elif opcode == 0b0010111:  # AUIPC
            result = (pc + imm_u) & MASK32
        elif opcode == 0b1101111:  # JAL
            target = (pc + imm_j) & MASK32
            if target & 3:
                return trap(CAUSE_INSN_MISALIGNED)
            result, next_pc = (pc + 4) & MASK32, target
        elif opcode == 0b1100111:  # JALR
            if f3 != 0:
                return trap(CAUSE_ILLEGAL)
            target = (a + imm_i) & MASK32 & ~1
            if target & 3:
                return trap(CAUSE_INSN_MISALIGNED)
            result, next_pc = (pc + 4) & MASK32, target
        elif opcode == 0b1100011:  # BRANCH
            conds = {
                0: a == b,
                1: a != b,
                4: signed(a) < signed(b),
                5: signed(a) >= signed(b),
                6: a < b,
                7: a >= b,
            }
            if f3 not in conds:
                return trap(CAUSE_ILLEGAL)
            if conds[f3]:
                target = (pc + imm_b) & MASK32
                if target & 3:
                    return trap(CAUSE_INSN_MISALIGNED)
                next_pc = target
        elif opcode == 0b0000011:  # LOAD
            if f3 not in (0, 1, 2, 4, 5):
                return trap(CAUSE_ILLEGAL)
            addr = (a + imm_i) & MASK32
            size = f3 & 3
            if (size == 1 and addr & 1) or (size == 2 and addr & 3):
                return trap(CAUSE_LOAD_MISALIGNED)
            word = self._load_word(addr)
            shifted = word >> (8 * (addr & 3))
            result = {
                0: sext(shifted & 0xFF, 8) & MASK32,
                1: sext(shifted & 0xFFFF, 16) & MASK32,
                2: word,
                4: shifted & 0xFF,
                5: shifted & 0xFFFF,
            }[f3]
            r.mem_addr = addr
            r.mem_rmask = self._size_mask(size, addr)
        elif opcode == 0b0100011:  # STORE
            if f3 > 2:
                return trap(CAUSE_ILLEGAL)
            addr = (a + imm_s) & MASK32
            if (f3 == 1 and addr & 1) or (f3 == 2 and addr & 3):
                return trap(CAUSE_STORE_MISALIGNED)
            wmask = self._size_mask(f3, addr)
            data = {0: (b & 0xFF) * 0x01010101, 1: (b & 0xFFFF) * 0x00010001, 2: b}[f3]
            data &= sum(0xFF << (8 * i) for i in range(4) if wmask >> i & 1)
            r.mem_addr, r.mem_wmask, r.mem_wdata = addr, wmask, data
            self._store(addr, wmask, data)
        elif opcode == 0b0010011:  # OP-IMM
            shamt = rs2
            if f3 == 1:
                if f7 != 0:
                    return trap(CAUSE_ILLEGAL)
                result = (a << shamt) & MASK32
            elif f3 == 5:
                if f7 == 0:
                    result = a >> shamt
                elif f7 == 0x20:
                    result = (signed(a) >> shamt) & MASK32
                else:
                    return trap(CAUSE_ILLEGAL)
            else:
                result = self._alu_imm(f3, a, imm_i)
        elif opcode == 0b0110011:  # OP
            result = self._alu_reg(f3, f7, a, b)
            if result is None:
                return trap(CAUSE_ILLEGAL)
        elif opcode == 0b0001111:  # FENCE / FENCE.I
            if f3 not in (0, 1):
                return trap(CAUSE_ILLEGAL)
        elif opcode == 0b1110011:  # SYSTEM
            if f3 == 0:
                if insn == 0x0000_0073:
                    return trap(CAUSE_ECALL)
                if insn == 0x0010_0073:
                    return trap(CAUSE_BREAKPOINT)
                return trap(CAUSE_ILLEGAL)
            csr = insn >> 20
            if csr not in COUNTER_CSRS or f3 not in (2, 3, 6, 7) or rs1 != 0:
                return trap(CAUSE_ILLEGAL)
            result = self.read_counter(csr)
        else:
            return trap(CAUSE_ILLEGAL)

        if result is not None:
            r.rd = rd
            if rd != 0:
                self.x[rd] = result & MASK32
                r.rd_wdata = self.x[rd]
        self.pc = next_pc
        self.instret += 1
        return r

    def read_counter(self, csr: int) -> int:
        if csr == 0xC02:
            return self.instret & MASK32
        if csr == 0xC82:
            return self.instret >> 32
        # cycle/time depend on the pipeline: the caller supplies them.
        return self.cycle_source(csr) & MASK32

    @staticmethod
    def _size_mask(size: int, addr: int) -> int:
        if size == 0:
            return 1 << (addr & 3)
        if size == 1:
            return 0b1100 if addr & 2 else 0b0011
        return 0b1111

    @staticmethod
    def _alu_imm(f3: int, a: int, imm: int) -> int:
        imm32 = imm & MASK32
        return {
            0: (a + imm32) & MASK32,
            2: int(signed(a) < imm),
            3: int(a < imm32),
            4: a ^ imm32,
            6: a | imm32,
            7: a & imm32,
        }[f3]

    @staticmethod
    def _alu_reg(f3: int, f7: int, a: int, b: int) -> int | None:
        sh = b & 0x1F
        if f7 == 0:
            return {
                0: (a + b) & MASK32,
                1: (a << sh) & MASK32,
                2: int(signed(a) < signed(b)),
                3: int(a < b),
                4: a ^ b,
                5: a >> sh,
                6: a | b,
                7: a & b,
            }[f3]
        if f7 == 0x20:
            if f3 == 0:
                return (a - b) & MASK32
            if f3 == 5:
                return (signed(a) >> sh) & MASK32
        return None


def run(hexfile: str, max_steps: int) -> int:
    iss = ISS.from_hex(hexfile)
    for _ in range(max_steps):
        rec = iss.step()
        if rec.trap is not None:
            print(f"TRAP cause={rec.trap} pc={rec.pc:08x}")
            return 2
        if iss.tohost is not None:
            sys.stdout.write(iss.console.decode(errors="replace"))
            code = iss.tohost >> 1
            print(f"\nexit code {code}, {iss.instret} instructions")
            return 0 if code == 0 else 1
    print("step limit reached")
    return 3


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("hex")
    ap.add_argument("--max-steps", type=int, default=10_000_000)
    args = ap.parse_args()
    sys.exit(run(args.hex, args.max_steps))
