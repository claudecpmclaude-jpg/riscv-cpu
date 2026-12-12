#!/usr/bin/env python3
"""Run each program with the branch predictor off and on and print a
Markdown table of cycles, CPI and mispredictions."""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def run(sim: Path, hexfile: str) -> dict[str, float]:
    out = subprocess.run(
        ["vvp", "-n", str(sim), f"+hex={hexfile}", "+quiet"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    if "RESULT: PASS" not in out:
        raise SystemExit(f"{hexfile} did not pass:\n{out}")
    line = next(ln for ln in out.splitlines() if ln.startswith("cycles="))
    return {k: float(v) for k, v in re.findall(r"(\w+)=([\d.]+)", line)}


def main(hexfiles: list[str]) -> int:
    print(
        "| program | instructions | cycles (no BP) | CPI (no BP) | cycles (BTB) | CPI (BTB) "
        "| mispredicts (BTB) | speed-up |"
    )
    print("|---|---:|---:|---:|---:|---:|---:|---:|")
    for h in hexfiles:
        off = run(ROOT / "build/sim_bp0.vvp", h)
        on = run(ROOT / "build/sim_bp1.vvp", h)
        name = Path(h).stem.removeprefix("c_")
        rate = on["mispredicts"] / on["control_xfers"] * 100 if on["control_xfers"] else 0
        print(
            f"| {name} | {int(on['instret']):,} | {int(off['cycles']):,} | {off['cpi']:.3f} | "
            f"{int(on['cycles']):,} | {on['cpi']:.3f} | {int(on['mispredicts']):,} ({rate:.1f}%) | "
            f"{off['cycles'] / on['cycles']:.2f}x |"
        )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
