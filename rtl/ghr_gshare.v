`timescale 1ns/1ps
`default_nettype none
// Gshare index generator: lookup_index = PC[7:2] XOR GHR (6 bit).
// GHR = Global History Register, 6 bit, MSB = oldest branch, LSB = newest.
//
// Default build (matches bp_top.v): history holds only RESOLVED outcomes.
//   GHR shifts in actual_taken at EX (update_en = 1). A wrong prediction can never
//   pollute the history, so the architectural GHR is itself the rollback checkpoint.
//
// GHR_SPEC = 1: adds a speculative GHR updated at IF with the predicted outcome.
//   On a mispredict, rollback restores it from the committed GHR:
//       ghr_spec <= {ghr_commit[4:0], actual_taken}
//   bp_top supplies spec_en for an accepted IF branch and rollback on an EX flush.
module ghr_gshare #(
    parameter GHR_SPEC   = 0,         // 1: dùng thêm GHR suy đoán (cập nhật tại IF)
    parameter USE_GSHARE = 1,         // 1: Gshare (PC XOR GHR) | 0: bimodal (chỉ PC)
    parameter HIST_LEN   = 6          // Số bit lịch sử đem XOR với PC (1..6)
)(
    input  wire        clk,
    input  wire        rst_n,         // Async reset, active low
    input  wire [31:0] if_pc,         // PC being fetched at IF
    output wire [5:0]  lookup_index,  // Index into PHT: PC[7:2] ^ GHR
    input  wire        spec_en,       // A prediction was made at IF (bỏ qua nếu GHR_SPEC=0)
    input  wire        spec_taken,    // Predicted direction
    input  wire        rollback,      // mispredict_flush: restore from committed GHR
    input  wire        update_en,     // EX resolved a branch
    input  wire        actual_taken   // Real outcome
);
    reg [5:0] ghr_commit;             // Resolved history
    reg [5:0] ghr_spec;               // Speculative history (chỉ dùng khi GHR_SPEC=1)
    wire [5:0] ghr_used = GHR_SPEC ? ghr_spec : ghr_commit;

    wire [5:0] hist_mask = (6'b111111 >> (6 - HIST_LEN)); // giữ HIST_LEN bit mới nhất
    assign lookup_index = USE_GSHARE ? (if_pc[7:2] ^ (ghr_used & hist_mask)) : if_pc[7:2];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            ghr_commit <= 6'd0;
        else if (update_en)
            ghr_commit <= {ghr_commit[4:0], actual_taken};
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            ghr_spec <= 6'd0;
        else if (GHR_SPEC && rollback) // Highest priority: drop wrong-path history
            ghr_spec <= {ghr_commit[4:0], actual_taken};
        else if (GHR_SPEC && spec_en)
            ghr_spec <= {ghr_spec[4:0], spec_taken};
    end
endmodule
`default_nettype wire
