`include "rv32i_defs.vh"

// Instruction decoder: turns a 32-bit RV32I instruction into the control
// signals the rest of the pipeline needs. Purely combinational.
module decoder (
    input  wire [31:0] insn,

    output wire [4:0]  rs1,
    output wire [4:0]  rs2,
    output wire [4:0]  rd,
    output reg  [31:0] imm,

    output reg         uses_rs1,
    output reg         uses_rs2,
    output reg         reg_write,
    output reg  [3:0]  alu_op,
    output reg  [1:0]  alu_a_sel,
    output reg         alu_b_imm,
    output reg  [1:0]  wb_sel,
    output reg         mem_read,
    output reg         mem_write,
    output wire [2:0]  funct3,
    output reg         is_branch,
    output reg         is_jal,
    output reg         is_jalr,
    output reg         is_ecall,
    output reg         is_ebreak,
    output reg         illegal
);
    wire [6:0] opcode = insn[6:0];
    wire [6:0] funct7 = insn[31:25];

    assign rs1    = insn[19:15];
    assign rs2    = insn[24:20];
    assign rd     = insn[11:7];
    assign funct3 = insn[14:12];

    wire [31:0] imm_i = {{20{insn[31]}}, insn[31:20]};
    wire [31:0] imm_s = {{20{insn[31]}}, insn[31:25], insn[11:7]};
    wire [31:0] imm_b = {{19{insn[31]}}, insn[31], insn[7], insn[30:25], insn[11:8], 1'b0};
    wire [31:0] imm_u = {insn[31:12], 12'd0};
    wire [31:0] imm_j = {{11{insn[31]}}, insn[31], insn[19:12], insn[20], insn[30:21], 1'b0};

    // Read-only user counters: cycle, time, instret and their high halves.
    wire [11:0] csr_addr = insn[31:20];
    wire csr_known = (csr_addr == 12'hC00) || (csr_addr == 12'hC01) || (csr_addr == 12'hC02) ||
                     (csr_addr == 12'hC80) || (csr_addr == 12'hC81) || (csr_addr == 12'hC82);
    // CSRRS/CSRRC with rs1 = x0 and CSRRSI/CSRRCI with uimm = 0 only read.
    wire csr_read_only = (funct3 == 3'b010 || funct3 == 3'b011 ||
                          funct3 == 3'b110 || funct3 == 3'b111) && rs1 == 5'd0;

    always @(*) begin
        imm       = 32'd0;
        uses_rs1  = 1'b0;
        uses_rs2  = 1'b0;
        reg_write = 1'b0;
        alu_op    = `ALU_ADD;
        alu_a_sel = `A_RS1;
        alu_b_imm = 1'b0;
        wb_sel    = `WB_ALU;
        mem_read  = 1'b0;
        mem_write = 1'b0;
        is_branch = 1'b0;
        is_jal    = 1'b0;
        is_jalr   = 1'b0;
        is_ecall  = 1'b0;
        is_ebreak = 1'b0;
        illegal   = 1'b0;

        case (opcode)
            `OP_LUI: begin
                imm = imm_u; reg_write = 1'b1; alu_a_sel = `A_ZERO; alu_b_imm = 1'b1;
            end
            `OP_AUIPC: begin
                imm = imm_u; reg_write = 1'b1; alu_a_sel = `A_PC; alu_b_imm = 1'b1;
            end
            `OP_JAL: begin
                imm = imm_j; reg_write = 1'b1; wb_sel = `WB_PC4; is_jal = 1'b1;
            end
            `OP_JALR: begin
                imm = imm_i; reg_write = 1'b1; wb_sel = `WB_PC4; is_jalr = 1'b1;
                uses_rs1 = 1'b1; alu_b_imm = 1'b1;
                illegal = (funct3 != 3'b000);
            end
            `OP_BRANCH: begin
                imm = imm_b; is_branch = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1;
                illegal = (funct3 == 3'b010) || (funct3 == 3'b011);
            end
            `OP_LOAD: begin
                imm = imm_i; reg_write = 1'b1; wb_sel = `WB_MEM; mem_read = 1'b1;
                uses_rs1 = 1'b1; alu_b_imm = 1'b1;
                illegal = (funct3 == 3'b011) || (funct3 == 3'b110) || (funct3 == 3'b111);
            end
            `OP_STORE: begin
                imm = imm_s; mem_write = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1;
                alu_b_imm = 1'b1;
                illegal = (funct3 > 3'b010);
            end
            `OP_IMM: begin
                imm = imm_i; reg_write = 1'b1; uses_rs1 = 1'b1; alu_b_imm = 1'b1;
                case (funct3)
                    3'b000: alu_op = `ALU_ADD;
                    3'b010: alu_op = `ALU_SLT;
                    3'b011: alu_op = `ALU_SLTU;
                    3'b100: alu_op = `ALU_XOR;
                    3'b110: alu_op = `ALU_OR;
                    3'b111: alu_op = `ALU_AND;
                    3'b001: begin
                        alu_op = `ALU_SLL;
                        illegal = (funct7 != 7'b0000000);
                    end
                    default: begin // 3'b101
                        alu_op = funct7[5] ? `ALU_SRA : `ALU_SRL;
                        illegal = (funct7 != 7'b0000000) && (funct7 != 7'b0100000);
                    end
                endcase
            end
            `OP_REG: begin
                reg_write = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1;
                case (funct3)
                    3'b000: alu_op = funct7[5] ? `ALU_SUB : `ALU_ADD;
                    3'b001: alu_op = `ALU_SLL;
                    3'b010: alu_op = `ALU_SLT;
                    3'b011: alu_op = `ALU_SLTU;
                    3'b100: alu_op = `ALU_XOR;
                    3'b101: alu_op = funct7[5] ? `ALU_SRA : `ALU_SRL;
                    3'b110: alu_op = `ALU_OR;
                    default: alu_op = `ALU_AND;
                endcase
                if (funct7 == 7'b0100000)
                    illegal = !(funct3 == 3'b000 || funct3 == 3'b101);
                else if (funct7 != 7'b0000000)
                    illegal = 1'b1;
            end
            `OP_FENCE: begin
                // Single in-order hart with no caches: FENCE and FENCE.I
                // are no-ops.
                illegal = !(funct3 == 3'b000 || funct3 == 3'b001);
            end
            `OP_SYSTEM: begin
                if (funct3 == 3'b000) begin
                    if (insn == 32'h00000073)      is_ecall  = 1'b1;
                    else if (insn == 32'h00100073) is_ebreak = 1'b1;
                    else                           illegal   = 1'b1;
                end else if (csr_known && csr_read_only) begin
                    reg_write = 1'b1; wb_sel = `WB_CSR;
                end else begin
                    illegal = 1'b1;
                end
            end
            default: illegal = 1'b1;
        endcase
    end
endmodule
