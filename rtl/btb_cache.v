`timescale 1ns/1ps
`default_nettype none
// Branch Target Buffer: direct-mapped, 64 entries, each holds Valid + Tag + Target_PC.
// Index = PC[7:2] (same 6 bits as PHT), Tag = PC[31:8] (24 bits).
// Read is combinational at IF; write is synchronous at EX (only for taken branches).
// Same-cycle read/write of one line is bypassed (IF sees the new entry).
module btb_cache (
    input  wire        clk,
    input  wire        rst_n,        // Async reset, active low
    input  wire [31:0] if_pc,        // PC being fetched at IF
    output wire        hit,          // 1 when entry is valid and tag matches
    output wire [31:0] target_pc,    // Meaningful only when hit = 1
    input  wire        update_en,    // EX resolved a taken branch
    input  wire [31:0] update_pc,    // PC of that branch
    input  wire [31:0] update_target // Actual target address
);
    reg        valid  [0:63];
    reg [23:0] tag    [0:63];
    reg [31:0] target [0:63];
    integer i;

    wire [5:0]  lookup_index = if_pc[7:2];
    wire [23:0] lookup_tag   = if_pc[31:8];
    wire [5:0]  write_index  = update_pc[7:2];
    wire [23:0] write_tag    = update_pc[31:8];

    // Read-during-write bypass: if EX writes the same line IF is reading in this
    // cycle, IF uses the data being written (the old line is overwritten anyway).
    wire same_line  = update_en && (write_index == lookup_index);
    wire bypass_hit = same_line && (write_tag == lookup_tag);

    // rst_n gates hit so it is a clean 0 during reset (valid[] is X before the first reset).
    assign hit       = rst_n && (same_line ? bypass_hit
                                           : (valid[lookup_index] && (tag[lookup_index] == lookup_tag)));
    assign target_pc = !hit       ? 32'd0 :
                       bypass_hit ? update_target : target[lookup_index];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 64; i = i + 1) begin
                valid[i]  <= 1'b0;
                tag[i]    <= 24'd0;
                target[i] <= 32'd0;
            end
        end else if (update_en) begin
            valid[write_index]  <= 1'b1;
            tag[write_index]    <= write_tag;
            target[write_index] <= update_target; // Overwrites any entry with a different tag
        end
    end
endmodule
`default_nettype wire
