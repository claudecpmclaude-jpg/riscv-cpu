// Branch target buffer with a 2-bit saturating counter per entry.
//
// Looked up in IF with the fetch PC; trained in EX when a branch or JAL
// resolves. Direct-mapped, ENTRIES must be a power of two. A hit with the
// counter in a "taken" state redirects fetch to the stored target, so a
// correctly predicted taken branch costs no bubbles.
module branch_predictor #(
    parameter ENTRIES = 64
) (
    input  wire        clk,
    input  wire        rst,

    // PCs are word aligned, so bits [1:0] are never looked at.
    /* verilator lint_off UNUSEDSIGNAL */
    // Lookup (IF stage)
    input  wire [31:0] lookup_pc,
    output wire        pred_taken,
    output wire [31:0] pred_target,

    // Update (EX stage)
    input  wire        update_en,
    input  wire [31:0] update_pc,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        update_taken,
    input  wire [31:0] update_target
);
    localparam IDX_BITS = $clog2(ENTRIES);
    localparam TAG_BITS = 30 - IDX_BITS;

    // Only the valid bits are reset; the rest can map to LUT RAM or block RAM.
    reg [ENTRIES-1:0]  valid;
    reg [TAG_BITS-1:0] tag     [0:ENTRIES-1];
    reg [31:0]         target  [0:ENTRIES-1];
    reg [1:0]          counter [0:ENTRIES-1];

    wire [IDX_BITS-1:0] l_idx = lookup_pc[IDX_BITS+1:2];
    wire [TAG_BITS-1:0] l_tag = lookup_pc[31:IDX_BITS+2];
    wire [IDX_BITS-1:0] u_idx = update_pc[IDX_BITS+1:2];
    wire [TAG_BITS-1:0] u_tag = update_pc[31:IDX_BITS+2];

    wire hit = valid[l_idx] && tag[l_idx] == l_tag;
    assign pred_taken  = hit && counter[l_idx][1];
    assign pred_target = target[l_idx];

    wire u_hit = valid[u_idx] && tag[u_idx] == u_tag;

    integer i;
    initial begin
        // Simulation only: avoid X in entries that are never written.
        for (i = 0; i < ENTRIES; i = i + 1) begin
            tag[i] = {TAG_BITS{1'b0}};
            target[i] = 32'd0;
            counter[i] = 2'b00;
        end
    end

    always @(posedge clk) begin
        if (rst)
            valid <= {ENTRIES{1'b0}};
        else if (update_en && !u_hit && update_taken)
            valid[u_idx] <= 1'b1;
    end

    always @(posedge clk) begin
        if (!rst && update_en) begin
            if (u_hit) begin
                if (update_taken) begin
                    if (counter[u_idx] != 2'b11) counter[u_idx] <= counter[u_idx] + 2'd1;
                    target[u_idx] <= update_target;
                end else if (counter[u_idx] != 2'b00) begin
                    counter[u_idx] <= counter[u_idx] - 2'd1;
                end
            end else if (update_taken) begin
                // Allocate only on taken: not-taken is the default anyway.
                tag[u_idx]     <= u_tag;
                target[u_idx]  <= update_target;
                counter[u_idx] <= 2'b10;
            end
        end
    end
endmodule
