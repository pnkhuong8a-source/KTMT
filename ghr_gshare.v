`timescale 1ns/1ps
`default_nettype none
// Gshare index generator: lookup_index = PC[7:2] XOR GHR (6 bit).
// GHR = Global History Register, 6 bit, MSB = oldest branch, LSB = newest.
//
// Default build (matches bp_top.v): history holds only RESOLVED outcomes.
//   GHR shifts in actual_taken at EX (update_en = 1). A wrong prediction can never
//   pollute the history, so the architectural GHR is itself the rollback checkpoint.
//
// -DGHR_SPEC build: adds a speculative GHR updated at IF with the predicted outcome.
//   On a mispredict, rollback restores it from the committed GHR:
//       ghr_spec <= {ghr_commit[4:0], actual_taken}
//   Needs 3 extra ports (spec_en, spec_taken, rollback); bp_top must connect them.
module ghr_gshare (
    input  wire        clk,
    input  wire        rst_n,         // Async reset, active low
    input  wire [31:0] if_pc,         // PC being fetched at IF
    output wire [5:0]  lookup_index,  // Index into PHT: PC[7:2] ^ GHR
`ifdef GHR_SPEC
    input  wire        spec_en,       // A prediction was made at IF
    input  wire        spec_taken,    // Predicted direction
    input  wire        rollback,      // mispredict_flush: restore from committed GHR
`endif
    input  wire        update_en,     // EX resolved a branch
    input  wire        actual_taken   // Real outcome
);
    reg [5:0] ghr_commit;             // Resolved history

`ifdef GHR_SPEC
    reg [5:0] ghr_spec;               // Speculative history used for lookup
    wire [5:0] ghr_used = ghr_spec;
`else
    wire [5:0] ghr_used = ghr_commit;
`endif

    assign lookup_index = if_pc[7:2] ^ ghr_used;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            ghr_commit <= 6'd0;
        else if (update_en)
            ghr_commit <= {ghr_commit[4:0], actual_taken};
    end

`ifdef GHR_SPEC
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            ghr_spec <= 6'd0;
        else if (rollback)            // Highest priority: drop wrong-path history
            ghr_spec <= {ghr_commit[4:0], actual_taken};
        else if (spec_en)
            ghr_spec <= {ghr_spec[4:0], spec_taken};
    end
`endif
endmodule
`default_nettype wire
