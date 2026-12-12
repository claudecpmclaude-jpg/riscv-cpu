// Unified simulation RAM with one instruction port and one data port.
// Reads are combinational, writes happen on the rising edge with a byte
// mask. Addresses wrap inside the RAM; the testbench checks the range.
module sim_memory #(
    parameter WORDS = 16384   // 64 KiB
) (
    input  wire        clk,
    input  wire [31:0] i_addr,
    output wire [31:0] i_rdata,
    input  wire [31:0] d_addr,
    input  wire [3:0]  d_wmask,
    input  wire [31:0] d_wdata,
    output wire [31:0] d_rdata
);
    localparam AW = $clog2(WORDS);

    reg [31:0] mem [0:WORDS-1];

    integer i;
    initial begin
        for (i = 0; i < WORDS; i = i + 1) mem[i] = 32'd0;
    end

    wire [AW-1:0] i_idx = i_addr[AW+1:2];
    wire [AW-1:0] d_idx = d_addr[AW+1:2];

    assign i_rdata = mem[i_idx];
    assign d_rdata = mem[d_idx];

    always @(posedge clk) begin
        if (d_wmask[0]) mem[d_idx][7:0]   <= d_wdata[7:0];
        if (d_wmask[1]) mem[d_idx][15:8]  <= d_wdata[15:8];
        if (d_wmask[2]) mem[d_idx][23:16] <= d_wdata[23:16];
        if (d_wmask[3]) mem[d_idx][31:24] <= d_wdata[31:24];
    end
endmodule
