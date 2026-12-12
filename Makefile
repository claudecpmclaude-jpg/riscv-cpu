# RV32I five-stage pipeline: build software, simulate, co-simulate, lint.

CROSS    ?= riscv64-unknown-elf-
CC       := $(CROSS)gcc
OBJCOPY  := $(CROSS)objcopy
OBJDUMP  := $(CROSS)objdump
PYTHON   ?= python3
BP       ?= 1

ARCH     := -march=rv32i_zicsr_zifencei -mabi=ilp32
LDFLAGS  := -Wl,--no-warn-rwx-segments
ASFLAGS  := $(ARCH) $(LDFLAGS) -nostdlib -nostartfiles -Isw/asm -Tsw/common/link.ld
CFLAGS   := $(ARCH) $(LDFLAGS) -O2 -ffreestanding -fno-builtin -nostdlib -Wall -Wextra \
            -Isw/common -Tsw/common/link.ld

BUILD    := build
RTL      := $(wildcard rtl/*.v)
SIM_SRC  := $(RTL) sim/sim_memory.v sim/tb_top.v

ASM_TESTS := $(basename $(notdir $(wildcard sw/asm/*.S)))
C_TESTS   := $(basename $(notdir $(wildcard sw/c/*.c)))

.PRECIOUS: $(BUILD)/%.elf $(BUILD)/%.bin
.PHONY: all sim test test-tools test-asm test-c random lint synth bench clean

all: test

# ---------------------------------------------------------------- simulator
$(BUILD)/sim_bp$(BP).vvp: $(SIM_SRC) | $(BUILD)
	iverilog -g2012 -Wall -Irtl -P tb_top.BRANCH_PREDICTOR=$(BP) -s tb_top -o $@ $(SIM_SRC)

sim: $(BUILD)/sim_bp$(BP).vvp

# ---------------------------------------------------------------- software
$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/asm_%.elf: sw/asm/%.S sw/asm/test_macros.h sw/common/link.ld | $(BUILD)
	$(CC) $(ASFLAGS) $< -o $@

$(BUILD)/c_%.elf: sw/c/%.c sw/common/crt0.S sw/common/platform.h sw/common/link.ld | $(BUILD)
	$(CC) $(CFLAGS) sw/common/crt0.S $< -lgcc -o $@

$(BUILD)/%.bin: $(BUILD)/%.elf
	$(OBJCOPY) -O binary $< $@

$(BUILD)/%.hex: $(BUILD)/%.bin
	$(PYTHON) tools/bin2hex.py $< $@

$(BUILD)/%.dis: $(BUILD)/%.elf
	$(OBJDUMP) -d $< > $@

# ---------------------------------------------------------------- tests
# Every program runs on the RTL with a retirement trace, and the trace is
# checked instruction by instruction against the Python reference model.
test: test-tools test-asm test-c random

test-tools:
	$(PYTHON) -m pytest -q tools

test-asm: sim $(addprefix $(BUILD)/asm_,$(addsuffix .hex,$(ASM_TESTS)))
	$(PYTHON) tools/run_tests.py --bp $(BP) $(foreach t,$(ASM_TESTS),sw/asm/$(t).S)

test-c: sim $(addprefix $(BUILD)/c_,$(addsuffix .hex,$(C_TESTS)))
	$(PYTHON) tools/run_tests.py --bp $(BP) $(foreach t,$(C_TESTS),sw/c/$(t).c)

random: sim
	$(PYTHON) tools/run_tests.py --bp $(BP) --random 200 --seed 1

bench:
	$(MAKE) BP=0 sim
	$(MAKE) BP=1 sim
	$(PYTHON) tools/bench.py $(foreach t,$(C_TESTS),$(BUILD)/c_$(t).hex)

# ---------------------------------------------------------------- quality
lint:
	verilator --lint-only -Wall -Irtl --top-module rv32i_core $(RTL)

# Generic gate count, and an FPGA estimate (Xilinx 7-series LUTs/FFs).
synth: | $(BUILD)
	yosys -q -p "read_verilog -Irtl $(RTL); chparam -set BRANCH_PREDICTOR $(BP) rv32i_core; \
	  synth_xilinx -top rv32i_core -flatten; tee -o $(BUILD)/synth_xilinx_bp$(BP).txt stat" > /dev/null
	@grep -E "LUT|FD|RAM|CARRY|Number of cells" $(BUILD)/synth_xilinx_bp$(BP).txt

clean:
	rm -rf $(BUILD)
