`include "rv32i_defs.vh"

// Five-stage in-order RV32I pipeline: IF -> ID -> EX -> MEM -> WB.
//
//  * Full forwarding from EX/MEM and MEM/WB into EX; the register file
//    bypasses WB -> ID, so the only data hazard that costs a cycle is a
//    load followed by an instruction that uses the loaded value.
//  * Branches and jumps resolve in EX. With BRANCH_PREDICTOR = 1 a BTB with
//    2-bit counters predicts the next PC in IF; a misprediction flushes the
//    two younger instructions (2-cycle penalty).
//  * Exceptions are precise: the faulting instruction and everything younger
//    is squashed, older instructions retire, then the core halts and reports
//    the cause on the trap_* outputs. There is no trap handler (no mtvec).
//  * The rvfi_* outputs follow the spirit of the RISC-V Formal Interface:
//    one record per retired instruction, used by the testbench to compare
//    the core against a reference model instruction by instruction.
module rv32i_core #(
    parameter [31:0] RESET_PC         = 32'h0000_0000,
    parameter        BRANCH_PREDICTOR = 1,
    parameter        BTB_ENTRIES      = 64
) (
    input  wire        clk,
    input  wire        rst,

    // Instruction memory (combinational read)
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,

    // Data memory (combinational read, synchronous byte-masked write)
    output wire [31:0] dmem_addr,
    output wire        dmem_re,
    output wire [3:0]  dmem_wmask,
    output wire [31:0] dmem_wdata,
    input  wire [31:0] dmem_rdata,

    // Halt on trap
    output reg         halted,
    output reg  [3:0]  trap_cause,
    output reg  [31:0] trap_pc,

    // Retirement trace
    output wire        rvfi_valid,
    output wire        rvfi_trap,
    output wire [31:0] rvfi_pc,
    output wire [31:0] rvfi_insn,
    output wire [4:0]  rvfi_rd_addr,
    output wire [31:0] rvfi_rd_wdata,
    output wire [31:0] rvfi_mem_addr,
    output wire [3:0]  rvfi_mem_rmask,
    output wire [3:0]  rvfi_mem_wmask,
    output wire [31:0] rvfi_mem_wdata,

    // Performance counters
    output reg  [63:0] perf_cycles,
    output reg  [63:0] perf_instret,
    output reg  [31:0] perf_load_use_stalls,
    output reg  [31:0] perf_control_xfers,
    output reg  [31:0] perf_mispredicts
);
    // ------------------------------------------------------------------
    // Pipeline registers
    // ------------------------------------------------------------------
    // IF/ID
    reg        ifid_valid;
    reg [31:0] ifid_pc, ifid_insn;
    reg        ifid_pred_taken;
    reg [31:0] ifid_pred_target;

    // ID/EX
    reg        idex_valid;
    reg [31:0] idex_pc, idex_insn, idex_imm, idex_rs1_val, idex_rs2_val;
    reg [4:0]  idex_rs1, idex_rs2, idex_rd;
    reg [3:0]  idex_alu_op;
    reg [1:0]  idex_alu_a_sel, idex_wb_sel;
    reg [2:0]  idex_funct3;
    reg        idex_alu_b_imm, idex_reg_write, idex_mem_read, idex_mem_write;
    reg        idex_is_branch, idex_is_jal, idex_is_jalr;
    reg        idex_is_ecall, idex_is_ebreak, idex_illegal;
    reg        idex_pred_taken;
    reg [31:0] idex_pred_target;

    // EX/MEM
    reg        exmem_valid, exmem_trap;
    reg [3:0]  exmem_cause;
    reg [31:0] exmem_pc, exmem_insn, exmem_result, exmem_store_data;
    reg [4:0]  exmem_rd;
    reg [2:0]  exmem_funct3;
    reg        exmem_reg_write, exmem_mem_read, exmem_mem_write;

    // MEM/WB
    reg        memwb_valid, memwb_trap;
    reg [3:0]  memwb_cause;
    reg [31:0] memwb_pc, memwb_insn, memwb_result, memwb_load_data;
    reg [4:0]  memwb_rd;
    reg        memwb_reg_write, memwb_is_load;
    reg [31:0] memwb_mem_addr, memwb_mem_wdata;
    reg [3:0]  memwb_mem_rmask, memwb_mem_wmask;

    // Signals that cross stages (declared early)
    wire        stall;        // load-use hazard: hold IF and ID one cycle
    wire        ex_redirect;  // misprediction: refetch from ex_next_pc
    wire        ex_trap;      // exception in EX: squash and stop fetching
    wire [31:0] ex_next_pc;
    wire [31:0] wb_data;
    reg         fetch_stopped;

    // ------------------------------------------------------------------
    // IF
    // ------------------------------------------------------------------
    reg  [31:0] pc;
    wire        bp_taken;
    wire [31:0] bp_target;
    wire        bp_update_en;
    wire        bp_update_taken;
    wire [31:0] bp_update_target;

    generate
        if (BRANCH_PREDICTOR) begin : g_bp
            branch_predictor #(.ENTRIES(BTB_ENTRIES)) u_bp (
                .clk           (clk),
                .rst           (rst),
                .lookup_pc     (pc),
                .pred_taken    (bp_taken),
                .pred_target   (bp_target),
                .update_en     (bp_update_en),
                .update_pc     (idex_pc),
                .update_taken  (bp_update_taken),
                .update_target (bp_update_target)
            );
        end else begin : g_no_bp
            assign bp_taken  = 1'b0;
            assign bp_target = 32'd0;
        end
    endgenerate

    wire [31:0] if_next_pc = bp_taken ? bp_target : pc + 32'd4;
    assign imem_addr = pc;

    always @(posedge clk) begin
        if (rst)
            pc <= RESET_PC;
        else if (ex_redirect)
            pc <= ex_next_pc;
        else if (!stall && !fetch_stopped && !ex_trap)
            pc <= if_next_pc;
    end

    always @(posedge clk) begin
        if (rst)
            fetch_stopped <= 1'b0;
        else if (ex_trap)
            fetch_stopped <= 1'b1;
    end

    always @(posedge clk) begin
        if (rst || ex_redirect || ex_trap) begin
            ifid_valid <= 1'b0;
        end else if (!stall) begin
            ifid_valid       <= !fetch_stopped;
            ifid_pc          <= pc;
            ifid_insn        <= imem_rdata;
            ifid_pred_taken  <= bp_taken;
            ifid_pred_target <= bp_target;
        end
    end

    // ------------------------------------------------------------------
    // ID
    // ------------------------------------------------------------------
    wire [4:0]  d_rs1, d_rs2, d_rd;
    wire [31:0] d_imm;
    wire        d_uses_rs1, d_uses_rs2, d_reg_write, d_alu_b_imm;
    wire [3:0]  d_alu_op;
    wire [1:0]  d_alu_a_sel, d_wb_sel;
    wire        d_mem_read, d_mem_write;
    wire [2:0]  d_funct3;
    wire        d_is_branch, d_is_jal, d_is_jalr;
    wire        d_is_ecall, d_is_ebreak, d_illegal;

    decoder u_dec (
        .insn      (ifid_insn),
        .rs1       (d_rs1),
        .rs2       (d_rs2),
        .rd        (d_rd),
        .imm       (d_imm),
        .uses_rs1  (d_uses_rs1),
        .uses_rs2  (d_uses_rs2),
        .reg_write (d_reg_write),
        .alu_op    (d_alu_op),
        .alu_a_sel (d_alu_a_sel),
        .alu_b_imm (d_alu_b_imm),
        .wb_sel    (d_wb_sel),
        .mem_read  (d_mem_read),
        .mem_write (d_mem_write),
        .funct3    (d_funct3),
        .is_branch (d_is_branch),
        .is_jal    (d_is_jal),
        .is_jalr   (d_is_jalr),
        .is_ecall  (d_is_ecall),
        .is_ebreak (d_is_ebreak),
        .illegal   (d_illegal)
    );

    wire [31:0] rf_rdata1, rf_rdata2;
    wire        wb_we = memwb_valid && memwb_reg_write;

    regfile u_rf (
        .clk    (clk),
        .raddr1 (d_rs1),
        .raddr2 (d_rs2),
        .rdata1 (rf_rdata1),
        .rdata2 (rf_rdata2),
        .we     (wb_we),
        .waddr  (memwb_rd),
        .wdata  (wb_data)
    );

    // A load in EX whose destination is a source of the instruction in ID:
    // the value only exists at the end of MEM, so ID waits one cycle and the
    // value is then forwarded from MEM/WB.
    assign stall = ifid_valid && idex_valid && idex_mem_read && idex_rd != 5'd0 &&
                   ((d_uses_rs1 && d_rs1 == idex_rd) || (d_uses_rs2 && d_rs2 == idex_rd));

    always @(posedge clk) begin
        if (rst || ex_redirect || ex_trap || stall) begin
            idex_valid <= 1'b0;
        end else begin
            idex_valid <= ifid_valid;
        end
        idex_pc          <= ifid_pc;
        idex_insn        <= ifid_insn;
        idex_imm         <= d_imm;
        idex_rs1         <= d_rs1;
        idex_rs2         <= d_rs2;
        idex_rd          <= d_rd;
        idex_rs1_val     <= rf_rdata1;
        idex_rs2_val     <= rf_rdata2;
        idex_alu_op      <= d_alu_op;
        idex_alu_a_sel   <= d_alu_a_sel;
        idex_alu_b_imm   <= d_alu_b_imm;
        idex_wb_sel      <= d_wb_sel;
        idex_funct3      <= d_funct3;
        idex_reg_write   <= d_reg_write;
        idex_mem_read    <= d_mem_read;
        idex_mem_write   <= d_mem_write;
        idex_is_branch   <= d_is_branch;
        idex_is_jal      <= d_is_jal;
        idex_is_jalr     <= d_is_jalr;
        idex_is_ecall    <= d_is_ecall;
        idex_is_ebreak   <= d_is_ebreak;
        idex_illegal     <= d_illegal;
        idex_pred_taken  <= ifid_pred_taken;
        idex_pred_target <= ifid_pred_target;
    end

    // ------------------------------------------------------------------
    // EX
    // ------------------------------------------------------------------
    wire fwd_a_mem = exmem_valid && exmem_reg_write && exmem_rd != 5'd0 && exmem_rd == idex_rs1;
    wire fwd_a_wb  = memwb_valid && memwb_reg_write && memwb_rd != 5'd0 && memwb_rd == idex_rs1;
    wire fwd_b_mem = exmem_valid && exmem_reg_write && exmem_rd != 5'd0 && exmem_rd == idex_rs2;
    wire fwd_b_wb  = memwb_valid && memwb_reg_write && memwb_rd != 5'd0 && memwb_rd == idex_rs2;

    wire [31:0] rs1_val = fwd_a_mem ? exmem_result : fwd_a_wb ? wb_data : idex_rs1_val;
    wire [31:0] rs2_val = fwd_b_mem ? exmem_result : fwd_b_wb ? wb_data : idex_rs2_val;

    wire [31:0] alu_a = (idex_alu_a_sel == `A_PC)   ? idex_pc :
                        (idex_alu_a_sel == `A_ZERO) ? 32'd0   : rs1_val;
    wire [31:0] alu_b = idex_alu_b_imm ? idex_imm : rs2_val;
    wire [31:0] alu_y;

    alu u_alu (.op(idex_alu_op), .a(alu_a), .b(alu_b), .y(alu_y));

    reg br_cond;
    always @(*) begin
        case (idex_funct3)
            3'b000:  br_cond = rs1_val == rs2_val;
            3'b001:  br_cond = rs1_val != rs2_val;
            3'b100:  br_cond = $signed(rs1_val) <  $signed(rs2_val);
            3'b101:  br_cond = $signed(rs1_val) >= $signed(rs2_val);
            3'b110:  br_cond = rs1_val <  rs2_val;
            default: br_cond = rs1_val >= rs2_val;
        endcase
    end

    wire [31:0] ex_pc4       = idex_pc + 32'd4;
    wire        is_xfer      = idex_is_branch || idex_is_jal || idex_is_jalr;
    wire        taken        = (idex_is_branch && br_cond) || idex_is_jal || idex_is_jalr;
    wire [31:0] xfer_target  = idex_is_jalr ? ((rs1_val + idex_imm) & ~32'd1) : idex_pc + idex_imm;
    assign      ex_next_pc   = taken ? xfer_target : ex_pc4;
    wire [31:0] pred_next_pc = idex_pred_taken ? idex_pred_target : ex_pc4;

    // Exceptions, in priority order.
    wire [1:0] mem_size       = idex_funct3[1:0];
    wire       mem_misaligned = (mem_size == 2'd1 && alu_y[0]) ||
                                (mem_size == 2'd2 && alu_y[1:0] != 2'b00);
    wire       target_misaligned = taken && xfer_target[1:0] != 2'b00;

    reg [3:0] ex_cause;
    reg       ex_fault;
    always @(*) begin
        ex_fault = 1'b1;
        ex_cause = 4'd0;
        if (idex_illegal)                          ex_cause = `CAUSE_ILLEGAL_INSN;
        else if (idex_is_ecall)                    ex_cause = `CAUSE_ECALL_M;
        else if (idex_is_ebreak)                   ex_cause = `CAUSE_BREAKPOINT;
        else if (target_misaligned)                ex_cause = `CAUSE_INSN_MISALIGNED;
        else if (idex_mem_read && mem_misaligned)  ex_cause = `CAUSE_LOAD_MISALIGNED;
        else if (idex_mem_write && mem_misaligned) ex_cause = `CAUSE_STORE_MISALIGNED;
        else                                       ex_fault = 1'b0;
    end

    assign ex_trap     = idex_valid && ex_fault;
    assign ex_redirect = idex_valid && !ex_fault && (ex_next_pc != pred_next_pc);

    assign bp_update_en     = idex_valid && !ex_fault && is_xfer;
    assign bp_update_taken  = taken;
    assign bp_update_target = xfer_target;

    // Counter CSRs. instret must include the two older instructions still in
    // MEM and WB: they can no longer fault, so they are certain to retire.
    wire [63:0] instret_now = perf_instret +
                              {63'd0, exmem_valid && !exmem_trap} +
                              {63'd0, memwb_valid && !memwb_trap};
    reg [31:0] csr_val;
    always @(*) begin
        case (idex_insn[31:20])
            12'hC00, 12'hC01: csr_val = perf_cycles[31:0];
            12'hC80, 12'hC81: csr_val = perf_cycles[63:32];
            12'hC02:          csr_val = instret_now[31:0];
            default:          csr_val = instret_now[63:32];
        endcase
    end

    wire [31:0] ex_result = (idex_wb_sel == `WB_PC4) ? ex_pc4  :
                            (idex_wb_sel == `WB_CSR) ? csr_val : alu_y;

    always @(posedge clk) begin
        if (rst) begin
            exmem_valid     <= 1'b0;
            exmem_trap      <= 1'b0;
            exmem_reg_write <= 1'b0;
            exmem_mem_read  <= 1'b0;
            exmem_mem_write <= 1'b0;
        end else begin
            exmem_valid     <= idex_valid;
            exmem_trap      <= ex_trap;
            exmem_reg_write <= idex_valid && !ex_fault && idex_reg_write;
            exmem_mem_read  <= idex_valid && !ex_fault && idex_mem_read;
            exmem_mem_write <= idex_valid && !ex_fault && idex_mem_write;
        end
        exmem_cause      <= ex_cause;
        exmem_pc         <= idex_pc;
        exmem_insn       <= idex_insn;
        exmem_result     <= ex_result;
        exmem_store_data <= rs2_val;
        exmem_rd         <= idex_rd;
        exmem_funct3     <= idex_funct3;
    end

    // ------------------------------------------------------------------
    // MEM
    // ------------------------------------------------------------------
    wire [1:0] byte_off = exmem_result[1:0];
    reg  [3:0]  size_mask;
    reg  [31:0] store_wdata;
    always @(*) begin
        case (exmem_funct3[1:0])
            2'd0: begin
                size_mask   = 4'b0001 << byte_off;
                store_wdata = {4{exmem_store_data[7:0]}};
            end
            2'd1: begin
                size_mask   = byte_off[1] ? 4'b1100 : 4'b0011;
                store_wdata = {2{exmem_store_data[15:0]}};
            end
            default: begin
                size_mask   = 4'b1111;
                store_wdata = exmem_store_data;
            end
        endcase
    end

    assign dmem_addr  = exmem_result;
    assign dmem_re    = exmem_mem_read;
    assign dmem_wmask = exmem_mem_write ? size_mask : 4'b0000;
    assign dmem_wdata = store_wdata;

    // Only the low halfword of the shifted word is needed (lb/lh/lbu/lhu).
    /* verilator lint_off UNUSEDSIGNAL */
    wire [31:0] shifted = dmem_rdata >> {byte_off, 3'b000};
    /* verilator lint_on UNUSEDSIGNAL */
    reg  [31:0] load_data;
    always @(*) begin
        case (exmem_funct3)
            3'b000:  load_data = {{24{shifted[7]}},  shifted[7:0]};
            3'b001:  load_data = {{16{shifted[15]}}, shifted[15:0]};
            3'b100:  load_data = {24'd0, shifted[7:0]};
            3'b101:  load_data = {16'd0, shifted[15:0]};
            default: load_data = dmem_rdata;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            memwb_valid     <= 1'b0;
            memwb_trap      <= 1'b0;
            memwb_reg_write <= 1'b0;
        end else begin
            memwb_valid     <= exmem_valid;
            memwb_trap      <= exmem_trap;
            memwb_reg_write <= exmem_reg_write;
        end
        memwb_cause     <= exmem_cause;
        memwb_pc        <= exmem_pc;
        memwb_insn      <= exmem_insn;
        memwb_result    <= exmem_result;
        memwb_load_data <= load_data;
        memwb_rd        <= exmem_rd;
        memwb_is_load   <= exmem_mem_read;
        memwb_mem_addr  <= (exmem_mem_read || exmem_mem_write) ? exmem_result : 32'd0;
        memwb_mem_rmask <= exmem_mem_read ? size_mask : 4'b0000;
        memwb_mem_wmask <= dmem_wmask;
        memwb_mem_wdata <= exmem_mem_write ? (store_wdata & {{8{size_mask[3]}}, {8{size_mask[2]}},
                                                             {8{size_mask[1]}}, {8{size_mask[0]}}})
                                           : 32'd0;
    end

    // ------------------------------------------------------------------
    // WB
    // ------------------------------------------------------------------
    assign wb_data = memwb_is_load ? memwb_load_data : memwb_result;

    assign rvfi_valid     = memwb_valid;
    assign rvfi_trap      = memwb_trap;
    assign rvfi_pc        = memwb_pc;
    assign rvfi_insn      = memwb_insn;
    assign rvfi_rd_addr   = memwb_reg_write ? memwb_rd : 5'd0;
    assign rvfi_rd_wdata  = (memwb_reg_write && memwb_rd != 5'd0) ? wb_data : 32'd0;
    assign rvfi_mem_addr  = memwb_mem_addr;
    assign rvfi_mem_rmask = memwb_mem_rmask;
    assign rvfi_mem_wmask = memwb_mem_wmask;
    assign rvfi_mem_wdata = memwb_mem_wdata;

    always @(posedge clk) begin
        if (rst) begin
            halted     <= 1'b0;
            trap_cause <= 4'd0;
            trap_pc    <= 32'd0;
        end else if (memwb_valid && memwb_trap && !halted) begin
            halted     <= 1'b1;
            trap_cause <= memwb_cause;
            trap_pc    <= memwb_pc;
        end
    end

    // ------------------------------------------------------------------
    // Performance counters
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            perf_cycles          <= 64'd0;
            perf_instret         <= 64'd0;
            perf_load_use_stalls <= 32'd0;
            perf_control_xfers   <= 32'd0;
            perf_mispredicts     <= 32'd0;
        end else begin
            perf_cycles <= perf_cycles + 64'd1;
            if (memwb_valid && !memwb_trap)       perf_instret <= perf_instret + 64'd1;
            if (stall && !ex_redirect && !ex_trap) perf_load_use_stalls <= perf_load_use_stalls + 32'd1;
            if (bp_update_en)                     perf_control_xfers <= perf_control_xfers + 32'd1;
            if (ex_redirect)                      perf_mispredicts <= perf_mispredicts + 32'd1;
        end
    end
endmodule
