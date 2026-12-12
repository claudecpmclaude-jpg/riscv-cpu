# rv32i-pipeline

A five-stage pipelined RISC-V CPU (RV32I + read-only counter CSRs) written in
Verilog, with a branch target buffer, full forwarding, precise exceptions, and
a verification flow that checks every retired instruction against a Python
reference model.

```
make test        # directed tests, C programs and 200 random programs, all co-simulated
make bench       # cycles and CPI with and without the branch predictor
make lint        # Verilator -Wall
make synth       # Yosys synthesis for Xilinx 7-series (LUT/FF estimate)
```

## What it does

| | |
|---|---|
| ISA | RV32I base integer ISA, `FENCE`/`FENCE.I` as no-ops, `rdcycle`/`rdtime`/`rdinstret` (and the `h` halves) |
| Pipeline | IF → ID → EX → MEM → WB, in order, one instruction per cycle at best |
| Data hazards | Forwarding EX/MEM → EX and MEM/WB → EX; register file bypasses WB → ID. Only a load followed by a use of its result stalls, for one cycle |
| Control hazards | Branches and jumps resolve in EX. Optional 64-entry BTB with 2-bit counters predicts in IF; a misprediction flushes two instructions |
| Exceptions | Illegal instruction, `ECALL`, `EBREAK`, misaligned jump target, misaligned load/store. Precise: older instructions retire, younger ones are squashed, then the core halts and reports the cause |
| Trace port | One record per retired instruction (PC, instruction, rd and value, memory address, byte masks, store data), in the style of the RISC-V Formal Interface |

## Pipeline

```
          +-----+   +-----+   +-----+   +-----+   +-----+
   PC --->| IF  |-->| ID  |-->| EX  |-->| MEM |-->| WB  |
     ^    +-----+   +-----+   +-----+   +-----+   +-----+
     |      |  ^       |   regfile ^      |  |       |
     |     BTB |       |   read    |      |  dmem    | regfile write
     |    lookup       |           +------+  |       | (bypassed to ID)
     |             load-use      forwarding  |       |
     |             stall          <----------+-------+
     +------------ redirect on misprediction (from EX)
```

* **IF** reads the instruction at `pc` and asks the BTB for a prediction.
  Next PC is the predicted target, `pc + 4`, or the EX redirect.
* **ID** decodes, reads the register file and detects the load-use hazard.
* **EX** forwards operands, runs the ALU, resolves branches and jumps, checks
  for exceptions, reads counter CSRs and trains the BTB.
* **MEM** does byte-masked stores and sign- or zero-extends loads.
* **WB** writes the register file and emits the retirement record.

A detail worth calling out: `rdinstret` executes in EX while two older
instructions are still in MEM and WB. Those can no longer fault, so the value
returned adds them in. The directed tests check that two back-to-back
`rdinstret` differ by exactly 1.

## How it is verified

Every program runs on the RTL with the retirement trace turned on, and
`tools/cosim.py` replays it on `tools/rv32i_iss.py`, a small instruction-set
simulator written from the ISA manual. Each record must match exactly: PC,
instruction word, destination register and value, memory address, byte masks,
store data, and trap cause. The only values copied from the RTL into the model
are `cycle`/`time` reads, which depend on pipeline timing.

Three kinds of programs go through this check:

1. **Directed assembly tests** (`sw/asm/`): every instruction, edge cases
   (shift amounts, sign extension, `x0` writes, `jalr` with `rd == rs1`),
   hazard sequences, counter CSRs, and four trap tests that expect a specific
   exception at a specific point.
2. **C programs** (`sw/c/`) compiled with GCC for `rv32i`: CRC-32 checked
   against the standard check value, a prime sieve, quicksort, a 16×16 matrix
   product (multiplication through libgcc), and a hello world that times itself
   with `rdcycle`.
3. **Random programs** (`tools/randgen.py`): instructions draw their sources
   mostly from the last one or two destinations, loads are often used right
   away, and forward branches, jumps and counted loops keep the predictor and
   flush logic busy. `make test` runs 200; CI runs another 1,000 longer ones
   for each predictor setting.

The reference model has its own unit tests (`tools/test_iss.py`), so a mistake
in it cannot quietly agree with the same mistake in the RTL.

**Does the checking catch bugs?** Two experiments, both reverted:
removing the MEM/WB → EX forwarding path for the second operand made 50 of 50
random programs fail, and removing the load-use stall made 47 of 50 fail.
The random co-simulation also found a real bug during development: the
register file's WB → ID bypass was written as a function called from a
continuous assignment, which simulators only re-evaluate when the function's
arguments change. The first directed test passed; the first random program
did not, and the trace pointed at the exact instruction that read a stale
register.

## Results

Cycle counts from simulation (`make bench`), same binaries, predictor off and
on:

| program | instructions | cycles (no BP) | CPI (no BP) | cycles (BTB) | CPI (BTB) | mispredicts (BTB) | speed-up |
|---|---:|---:|---:|---:|---:|---:|---:|
| crc32 | 3,378 | 4,305 | 1.274 | 3,539 | 1.048 | 68 (13.4%) | 1.22x |
| hello | 941 | 1,442 | 1.532 | 1,198 | 1.273 | 85 (28.8%) | 1.20x |
| matmul | 445,834 | 607,857 | 1.363 | 466,901 | 1.047 | 10,517 (7.0%) | 1.30x |
| primes | 167,298 | 250,929 | 1.500 | 180,845 | 1.081 | 1,763 (3.6%) | 1.39x |
| qsort | 118,338 | 166,482 | 1.407 | 132,942 | 1.123 | 7,286 (18.3%) | 1.25x |

Mispredictions count every branch or jump whose next PC was not predicted
correctly, as a share of all branches and jumps. CPI without the predictor sits around 1.3–1.5 because every taken branch costs
two bubbles; the BTB removes most of that. `hello` is short and mostly the
predictor warming up.

Synthesis with Yosys `synth_xilinx` (an estimate of size only: no place and
route, no timing, and it has not been run on an FPGA board):

| configuration | LUTs | flip-flops | LUT RAM |
|---|---:|---:|---|
| no predictor | ~1,570 | 868 | register file in 12 × RAM32M |
| 64-entry BTB | ~1,830 | 1,004 | + BTB in 29 × RAM64M |

## Running it

Requirements (Ubuntu 24.04 package names): `iverilog`, `gcc-riscv64-unknown-elf`,
`python3`, `python3-pytest`; optionally `verilator` for lint and `yosys` for
synthesis.

```
make test BP=1                     # everything, predictor on (default)
make test BP=0                     # everything, predictor off
python3 tools/run_tests.py --random 2000 --seed 7 --length 1500
make build/c_qsort.hex && vvp -n build/sim_bp1.vvp +hex=build/c_qsort.hex
python3 tools/rv32i_iss.py build/c_qsort.hex   # same program on the reference model
```

Memory map seen by programs:

| address | |
|---|---|
| `0x0000_0000`–`0x0000_FFFF` | 64 KiB RAM (code, data, stack) |
| `0x0001_0000` | TOHOST: a store ends the run; the value is `(exit_code << 1) \| 1` |
| `0x0001_0004` | CONSOLE: a byte store prints one character |

## Layout

```
rtl/      rv32i_core.v (pipeline), decoder.v, alu.v, regfile.v, branch_predictor.v
sim/      tb_top.v (testbench, MMIO, trace), sim_memory.v
sw/       crt0.S, linker script, assembly tests, C programs
tools/    rv32i_iss.py (reference model), cosim.py, randgen.py, run_tests.py, bench.py
```

## Limitations

* No M extension, no compressed instructions, no interrupts, no machine-mode
  CSRs. An exception stops the core instead of jumping to a trap handler.
* Instruction and data memories are read combinationally. That keeps the
  pipeline textbook-simple but does not match FPGA block RAM, which needs a
  registered read (and an extra cycle or an early address).
* Verified with the flow above, not with the official `riscv-arch-test`
  suite or formal tools.
* Built and tested with Icarus Verilog 12 and GCC 13.2 on Ubuntu 24.04.

## License

MIT
