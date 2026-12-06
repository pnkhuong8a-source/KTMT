`timescale 1ns/1ps
`default_nettype none
// 64-entry direction table for Gshare. Indices are computed outside PHT.
// train_index MUST be the index captured when the resolved branch was fetched.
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
    assign pred_taken = counters[lookup_index][1];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 64; i = i + 1)
                counters[i] <= 2'b01; // weakly not taken
        end else if (update_en) begin
            if (actual_taken) begin
                if (counters[update_index] != 2'b11)
                    counters[update_index] <= counters[update_index] + 2'b01;
            end else begin
                if (counters[update_index] != 2'b00)
                    counters[update_index] <= counters[update_index] - 2'b01;
            end
        end
    end
endmodule
`default_nettype wire
