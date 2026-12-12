#!/usr/bin/env python3
"""Check an RTL retirement trace against the reference ISS, in lockstep.

For every line the testbench wrote, the ISS executes one instruction and the
two records must match exactly: PC, instruction word, destination register
and value, memory address, byte masks and store data. The only values taken
from the RTL are cycle/time CSR reads, since those depend on pipeline timing
that an ISA model does not have. instret is checked, not copied.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from rv32i_iss import ISS, TOHOST, BusError

FIELDS = (
    "pc",
    "insn",
    "rd",
    "rd_wdata",
    "mem_addr",
    "mem_rmask",
    "mem_wmask",
    "mem_wdata",
)


def compare(hexfile: str, tracefile: str, verbose: bool = False) -> tuple[bool, str]:
    iss = ISS.from_hex(hexfile)
    lines = Path(tracefile).read_text().splitlines()
    if not lines:
        return False, "empty trace: the core retired nothing"

    pending_cycle: dict[str, int] = {}
    iss.cycle_source = lambda csr: pending_cycle["value"]

    for n, line in enumerate(lines, 1):
        parts = line.split()
        rtl_insn = int(parts[1], 16)
        # cycle/time reads: hand the RTL's value to the model.
        if (rtl_insn & 0x7F) == 0b1110011 and (rtl_insn >> 12) & 7 and len(parts) == 8:
            pending_cycle["value"] = int(parts[3], 16)
        try:
            rec = iss.step()
        except BusError as exc:
            return False, f"line {n}: reference model: {exc}"
        expected = rec.format()
        if expected != line.strip():
            return False, (
                f"mismatch at retired instruction {n}\n"
                f"  rtl: {line.strip()}\n"
                f"  ref: {expected}\n"
                f"  fields: {', '.join(FIELDS)}"
            )
        if verbose:
            print(line)
        if rec.trap is not None:
            if n != len(lines):
                return False, f"line {n}: trap, but the trace continues"
            return True, f"{n} instructions match, both trap with cause {rec.trap}"

    if iss.tohost is None:
        return (
            False,
            f"trace ended after {len(lines)} instructions without a TOHOST store",
        )
    last = lines[-1].split()
    if int(last[4], 16) != TOHOST:
        return False, "the last retired instruction is not the TOHOST store"
    return True, f"{len(lines)} instructions match"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("hex")
    ap.add_argument("trace")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args()
    ok, msg = compare(args.hex, args.trace, args.verbose)
    print(("OK: " if ok else "FAIL: ") + msg)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
