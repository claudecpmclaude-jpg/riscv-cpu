// 32 x 32-bit register file, two read ports, one write port.
// x0 is hard-wired to zero. A write in the same cycle as a read of the
// same register is bypassed to the read port, so WB -> ID needs no
// extra forwarding path.
module regfile (
    input  wire        clk,
    input  wire [4:0]  raddr1,
    input  wire [4:0]  raddr2,
    output wire [31:0] rdata1,
    output wire [31:0] rdata2,
    input  wire        we,
    input  wire [4:0]  waddr,
    input  wire [31:0] wdata
);
    reg [31:0] regs [1:31];

    integer i;
    initial begin
        for (i = 1; i < 32; i = i + 1) regs[i] = 32'd0;
    end

    always @(posedge clk) begin
        if (we && waddr != 5'd0) regs[waddr] <= wdata;
    end

    // Written out as expressions rather than a function: a continuous
    // assignment that calls a function is only re-evaluated when the
    // function's arguments change, which would miss the bypass.
    assign rdata1 = (raddr1 == 5'd0)               ? 32'd0 :
                    (we && waddr == raddr1)        ? wdata : regs[raddr1];
    assign rdata2 = (raddr2 == 5'd0)               ? 32'd0 :
                    (we && waddr == raddr2)        ? wdata : regs[raddr2];
endmodule
