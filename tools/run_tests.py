#!/usr/bin/env python3
"""Run programs on the RTL and check each one against the reference model.

A program passes when
  1. the testbench reports the expected outcome (PASS, or the TRAP cause
     named in an "# EXPECT: TRAP <cause>" line at the top of the source), and
  2. its retirement trace matches the ISS instruction by instruction.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from cosim import compare
from randgen import generate, write_hex

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"


@dataclass
class Job:
    name: str
    hexfile: Path
    expect: str  # "PASS" or "TRAP <n>"


@dataclass
class Outcome:
    job: Job
    ok: bool
    detail: str
    stats: str


def expectation(source: Path) -> str:
    m = re.search(r"EXPECT:\s*(TRAP\s+\d+)", source.read_text().splitlines()[0])
    return " ".join(m.group(1).split()) if m else "PASS"


def run_one(job: Job, sim: Path, max_cycles: int) -> Outcome:
    trace = job.hexfile.with_suffix(".trace")
    cmd = [
        "vvp",
        "-n",
        str(sim),
        f"+hex={job.hexfile}",
        f"+trace={trace}",
        f"+max_cycles={max_cycles}",
        "+quiet",
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=600, check=False)
    out = proc.stdout
    stats = next((ln for ln in out.splitlines() if ln.startswith("cycles=")), "")

    if "RESULT: PASS" in out:
        got = "PASS"
    else:
        m = re.search(r"TRAP cause=(\d+)", out)
        got = (
            f"TRAP {m.group(1)}"
            if m
            else next((ln for ln in out.splitlines() if ln.startswith("RESULT")), "no result")
        )
    if got != job.expect:
        return Outcome(job, False, f"expected {job.expect}, got {got}", stats)

    ok, msg = compare(str(job.hexfile), str(trace))
    return Outcome(job, ok, msg, stats)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("sources", nargs="*", type=Path)
    ap.add_argument("--bp", type=int, default=1, help="branch predictor on (1) or off (0)")
    ap.add_argument("--random", type=int, default=0, help="number of random programs")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--length", type=int, default=400)
    ap.add_argument("--max-cycles", type=int, default=5_000_000)
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 2)
    args = ap.parse_args()

    sim = BUILD / f"sim_bp{args.bp}.vvp"
    if not sim.exists():
        print(f"{sim} not found: run `make sim BP={args.bp}` first", file=sys.stderr)
        return 2

    jobs: list[Job] = []
    for src in args.sources:
        prefix = "asm" if src.suffix == ".S" else "c"
        jobs.append(
            Job(
                f"{prefix}/{src.stem}",
                BUILD / f"{prefix}_{src.stem}.hex",
                expectation(src),
            )
        )

    if args.random:
        rdir = BUILD / f"random_bp{args.bp}"
        rdir.mkdir(parents=True, exist_ok=True)
        for seed in range(args.seed, args.seed + args.random):
            path = rdir / f"seed{seed}.hex"
            write_hex(generate(seed, args.length), path)
            jobs.append(Job(f"random/seed{seed}", path, "PASS"))

    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        results = list(pool.map(lambda j: run_one(j, sim, args.max_cycles), jobs))

    failed = [r for r in results if not r.ok]
    show_all = not args.random or len(results) <= 20
    for r in results:
        if show_all or not r.ok:
            mark = "ok  " if r.ok else "FAIL"
            print(f"{mark} {r.job.name:<28} {r.detail}")
            if not r.ok and r.stats:
                print(f"     {r.stats}")
    print(
        f"\n{len(results) - len(failed)}/{len(results)} passed "
        f"(branch predictor {'on' if args.bp else 'off'})"
    )
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
