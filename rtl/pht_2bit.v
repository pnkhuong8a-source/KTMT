`timescale 1ns/1ps
`default_nettype none
// 64-entry direction table for Gshare. Indices are computed outside PHT.
// update_index MUST be the index captured when the resolved branch was fetched.
// Read (IF) is combinational; write (EX) is synchronous.
// Read-during-write bypass: when IF looks up the same entry that EX is updating
// in this cycle, IF sees the NEW counter value instead of the stale one.
module pht_2bit (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [5:0] lookup_index,
    output wire       pred_taken,
    input  wire       update_en,
    input  wire [5:0] update_index,
    input  wire       actual_taken
);
    reg [1:0] counters [0:63];
    integer i;

    // Next state of the entry being trained (2-bit saturating counter).
    wire [1:0] upd_cur  = counters[update_index];
    wire [1:0] upd_next = actual_taken ? ((upd_cur == 2'b11) ? 2'b11 : upd_cur + 2'b01)
                                       : ((upd_cur == 2'b00) ? 2'b00 : upd_cur - 2'b01);

    wire       bypass   = rst_n && update_en &&  // no write during reset
                          (lookup_index == update_index);
    wire [1:0] rd_state = bypass ? upd_next : counters[lookup_index];
    assign pred_taken = rd_state[1];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 64; i = i + 1)
                counters[i] <= 2'b01; // weakly not taken
        end else if (update_en) begin
            counters[update_index] <= upd_next;
        end
    end
endmodule
`default_nettype wire
