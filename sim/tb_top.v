// Testbench: core + 64 KiB RAM + two memory-mapped registers.
//
//   0x0001_0000  TOHOST   a store ends the test; value = (exit_code << 1) | 1
//   0x0001_0004  CONSOLE  a byte store prints one character
//
// Plusargs:
//   +hex=<file>        program image, one 32-bit word per line ($readmemh)
//   +trace=<file>      write one line per retired instruction (for cosim)
//   +max_cycles=<n>    give up after n cycles (default 2,000,000)
//   +quiet             do not echo console output
module tb_top;
    parameter BRANCH_PREDICTOR = 1;

    localparam [31:0] TOHOST  = 32'h0001_0000;
    localparam [31:0] CONSOLE = 32'h0001_0004;
    localparam [31:0] RAM_END = 32'h0001_0000;

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    wire [31:0] imem_addr, imem_rdata;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire        dmem_re;
    wire [3:0]  dmem_wmask;
    wire        halted;
    wire [3:0]  trap_cause;
    wire [31:0] trap_pc;

    wire        rvfi_valid, rvfi_trap;
    wire [31:0] rvfi_pc, rvfi_insn, rvfi_rd_wdata, rvfi_mem_addr, rvfi_mem_wdata;
    wire [4:0]  rvfi_rd_addr;
    wire [3:0]  rvfi_mem_rmask, rvfi_mem_wmask;

    wire [63:0] cycles, instret;
    wire [31:0] load_use_stalls, control_xfers, mispredicts;

    rv32i_core #(.BRANCH_PREDICTOR(BRANCH_PREDICTOR)) dut (
        .clk(clk), .rst(rst),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_wmask(dmem_wmask),
        .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .halted(halted), .trap_cause(trap_cause), .trap_pc(trap_pc),
        .rvfi_valid(rvfi_valid), .rvfi_trap(rvfi_trap), .rvfi_pc(rvfi_pc),
        .rvfi_insn(rvfi_insn), .rvfi_rd_addr(rvfi_rd_addr), .rvfi_rd_wdata(rvfi_rd_wdata),
        .rvfi_mem_addr(rvfi_mem_addr), .rvfi_mem_rmask(rvfi_mem_rmask),
        .rvfi_mem_wmask(rvfi_mem_wmask), .rvfi_mem_wdata(rvfi_mem_wdata),
        .perf_cycles(cycles), .perf_instret(instret),
        .perf_load_use_stalls(load_use_stalls), .perf_control_xfers(control_xfers),
        .perf_mispredicts(mispredicts)
    );

    // Stores outside the RAM never reach it.
    wire in_ram = dmem_addr < RAM_END;

    sim_memory u_mem (
        .clk(clk),
        .i_addr(imem_addr), .i_rdata(imem_rdata),
        .d_addr(dmem_addr), .d_wmask(in_ram ? dmem_wmask : 4'b0000),
        .d_wdata(dmem_wdata), .d_rdata(dmem_rdata)
    );

    // Cause of the trap currently in WB (the core latches it one cycle later).
    wire [3:0] trap_cause_now = dut.memwb_cause;

    reg [1023:0] hexfile, tracefile;
    integer trace_fd = 0;
    integer probe_fd;
    integer max_cycles;
    reg quiet;
    reg done = 1'b0;

    initial begin
        if (!$value$plusargs("hex=%s", hexfile)) begin
            $display("ERROR: missing +hex=<file>");
            $finish;
        end
        probe_fd = $fopen(hexfile, "r");
        if (probe_fd == 0) begin
            $display("ERROR: cannot open %0s", hexfile);
            $display("RESULT: FAIL (no program)");
            $finish;
        end
        $fclose(probe_fd);
        $readmemh(hexfile, u_mem.mem);
        if ($value$plusargs("trace=%s", tracefile)) trace_fd = $fopen(tracefile, "w");
        if (!$value$plusargs("max_cycles=%d", max_cycles)) max_cycles = 2000000;
        quiet = $test$plusargs("quiet");
        repeat (3) @(posedge clk);
        #1 rst = 1'b0;
    end

    task finish_run(input integer code, input [8*16-1:0] why);
        real cpi;
        begin
            cpi = (instret == 0) ? 0.0 : $itor(cycles) / $itor(instret);
            $display("");
            $display("---- %0s ----", why);
            $display("cycles=%0d instret=%0d cpi=%0.3f load_use_stalls=%0d control_xfers=%0d mispredicts=%0d",
                     cycles, instret, cpi, load_use_stalls, control_xfers, mispredicts);
            if (code == 0) $display("RESULT: PASS");
            else           $display("RESULT: FAIL (code %0d)", code);
            if (trace_fd != 0) $fclose(trace_fd);
            $finish;
        end
    endtask

    always @(posedge clk) begin
        if (!rst && !done) begin
            // Side effects of the store happen when it is in MEM.
            if (dmem_wmask != 4'b0000) begin
                if (dmem_addr == CONSOLE) begin
                    if (!quiet) $write("%c", dmem_wdata[7:0]);
                end else if (!in_ram && dmem_addr != TOHOST) begin
                    $display("ERROR: store to unmapped address %08x", dmem_addr);
                    done <= 1'b1;
                    finish_run(-1, "BUS ERROR");
                end
            end
            if (dmem_re && !in_ram) begin
                $display("ERROR: load from unmapped address %08x", dmem_addr);
                done <= 1'b1;
                finish_run(-1, "BUS ERROR");
            end

            if (rvfi_valid) begin
                if (rvfi_trap) begin
                    if (trace_fd != 0) $fdisplay(trace_fd, "%08x %08x TRAP %0d", rvfi_pc, rvfi_insn, trap_cause_now);
                    $display("TRAP cause=%0d pc=%08x insn=%08x", trap_cause_now, rvfi_pc, rvfi_insn);
                    done <= 1'b1;
                    finish_run(-2, "TRAP");
                end else begin
                    if (trace_fd != 0)
                        $fdisplay(trace_fd, "%08x %08x %02d %08x %08x %1x %1x %08x",
                                  rvfi_pc, rvfi_insn, rvfi_rd_addr, rvfi_rd_wdata,
                                  rvfi_mem_addr, rvfi_mem_rmask, rvfi_mem_wmask, rvfi_mem_wdata);
                    if (rvfi_mem_wmask != 4'b0000 && rvfi_mem_addr == TOHOST) begin
                        done <= 1'b1;
                        finish_run(rvfi_mem_wdata >> 1, "TOHOST");
                    end
                end
            end

            if (cycles >= max_cycles) begin
                done <= 1'b1;
                finish_run(-3, "TIMEOUT");
            end
        end
    end
endmodule
