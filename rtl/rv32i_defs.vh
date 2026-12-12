// Shared constants for the RV32I core.
`ifndef RV32I_DEFS_VH
`define RV32I_DEFS_VH

// Major opcodes (inst[6:0])
`define OP_LUI      7'b0110111
`define OP_AUIPC    7'b0010111
`define OP_JAL      7'b1101111
`define OP_JALR     7'b1100111
`define OP_BRANCH   7'b1100011
`define OP_LOAD     7'b0000011
`define OP_STORE    7'b0100011
`define OP_IMM      7'b0010011
`define OP_REG      7'b0110011
`define OP_FENCE    7'b0001111
`define OP_SYSTEM   7'b1110011

// ALU operations
`define ALU_ADD   4'd0
`define ALU_SUB   4'd1
`define ALU_SLL   4'd2
`define ALU_SLT   4'd3
`define ALU_SLTU  4'd4
`define ALU_XOR   4'd5
`define ALU_SRL   4'd6
`define ALU_SRA   4'd7
`define ALU_OR    4'd8
`define ALU_AND   4'd9

// ALU operand A source
`define A_RS1   2'd0
`define A_PC    2'd1
`define A_ZERO  2'd2

// Write-back source
`define WB_ALU  2'd0
`define WB_MEM  2'd1
`define WB_PC4  2'd2
`define WB_CSR  2'd3

// Trap causes (mcause encoding from the privileged spec)
`define CAUSE_INSN_MISALIGNED  4'd0
`define CAUSE_ILLEGAL_INSN     4'd2
`define CAUSE_BREAKPOINT       4'd3
`define CAUSE_LOAD_MISALIGNED  4'd4
`define CAUSE_STORE_MISALIGNED 4'd6
`define CAUSE_ECALL_M          4'd11

`endif
