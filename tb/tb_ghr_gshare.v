`timescale 1ns/1ps
`default_nettype none
// Run from the repository root with python scripts/test.py (committed history)
// or python scripts/test.py --spec (speculative history and rollback).
module tb_ghr_gshare;
    reg clk = 0;
    reg rst_n = 1;
    reg [31:0] if_pc = 0;
    reg update_en = 0, actual_taken = 0;
    reg spec_en = 0, spec_taken = 0, rollback = 0;
    wire [5:0] lookup_index;
    integer checks = 0, i;

    `ifdef GHR_SPEC
    localparam SPEC = 1;  // python scripts/test.py --spec
`else
    localparam SPEC = 0;  // python scripts/test.py
`endif

    ghr_gshare #(.GHR_SPEC(SPEC)) dut (.clk(clk), .rst_n(rst_n), .if_pc(if_pc), .lookup_index(lookup_index),
        .spec_en(spec_en), .spec_taken(spec_taken), .rollback(rollback),
        .update_en(update_en), .actual_taken(actual_taken));
    always #5 clk = ~clk;

    task check_idx;
        input [31:0] pc;
        input [5:0] expected;
        begin
            if_pc = pc;
            #1;
            if (lookup_index !== expected) begin
                $display("FAIL pc=%h index=%b expected=%b", pc, lookup_index, expected);
                $fatal(1);
            end
            checks = checks + 1;
        end
    endtask

    // Push one branch outcome into the history. In GHR_SPEC mode the prediction is
    // correct, so the speculative and the committed GHR end up identical.
    task shift_in;
        input taken;
        begin
`ifdef GHR_SPEC
            @(negedge clk); spec_en = 1; spec_taken = taken;
            @(negedge clk); spec_en = 0;
`endif
            @(negedge clk); update_en = 1; actual_taken = taken;
            @(negedge clk); update_en = 0;
        end
    endtask

    initial begin
        $dumpfile("sim/ghr_gshare.vcd");
        $dumpvars(0, tb_ghr_gshare);

        // 1. Reset: GHR = 0 so index = PC[7:2].
        #1 rst_n = 0;
        #2;
        check_idx(32'h0000_0040, 6'h10);
        check_idx(32'h0000_00FC, 6'h3F);
        @(negedge clk); rst_n = 1;
        $display("PASS reset: GHR=000000, index = PC[7:2]");

        // 2. One taken branch: GHR = 000001.
        shift_in(1);
        check_idx(32'h0000_0000, 6'h01);
        check_idx(32'h0000_00FC, 6'h3E);
        $display("PASS XOR with GHR=000001");

        // 3. History 1,0,1,1,0,1 -> GHR = 101101 (oldest bit is the MSB).
        shift_in(0); shift_in(1); shift_in(1); shift_in(0); shift_in(1);
        check_idx(32'h0000_0000, 6'h2D);
        check_idx(32'h0000_00FC, 6'h12);
        $display("PASS shift order: GHR=101101");

        // 4. Seventh outcome pushes the oldest bit out: GHR = 011010.
        shift_in(0);
        check_idx(32'h0000_0000, 6'h1A);
        $display("PASS 6-bit window drops the oldest outcome");

        // 5. No update_en: GHR holds.
        repeat (3) @(negedge clk);
        check_idx(32'h0000_0000, 6'h1A);
        $display("PASS GHR holds when update_en=0");

        // 6. Index depends only on PC[7:2]: upper bits and PC[1:0] are ignored.
        check_idx(32'h0000_0040, 6'h0A);
        check_idx(32'h0000_1040, 6'h0A);
        check_idx(32'h0000_0042, 6'h0A);
        $display("PASS only PC[7:2] is hashed");

        // 7. Same PC under two histories gives two indices (Gshare spreads aliasing).
        check_idx(32'h0000_0040, 6'h0A);   // GHR = 011010
        for (i = 0; i < 6; i = i + 1) shift_in(1);
        check_idx(32'h0000_0000, 6'h3F);   // GHR = 111111
        check_idx(32'h0000_0040, 6'h2F);   // 0x10 ^ 0x3F
        shift_in(0);
        check_idx(32'h0000_0000, 6'h3E);   // GHR = 111110
        $display("PASS same PC maps to different index under different history");

        // 8. Reset clears the history in the middle of a pattern.
        @(negedge clk); rst_n = 0; #1;
        check_idx(32'h0000_00FC, 6'h3F);
        @(negedge clk); rst_n = 1;
        check_idx(32'h0000_0000, 6'h00);
        $display("PASS mid-pattern reset");

`ifdef GHR_SPEC
        // 9. Rollback. spec_push = predict at IF; resolve_rb = EX result.
        // A: three taken predictions, the first one is actually not taken.
        @(negedge clk); spec_en = 1; spec_taken = 1;
        @(negedge clk);
        @(negedge clk);
        @(negedge clk); spec_en = 0;
        check_idx(32'h0000_0000, 6'h07);   // spec = 000111
        @(negedge clk); update_en = 1; actual_taken = 0; rollback = 1;
        @(negedge clk); update_en = 0; rollback = 0;
        check_idx(32'h0000_0000, 6'h00);   // spec = {commit[4:0],0} = 000000
        $display("PASS rollback drops wrong-path history");

        // B: correct prediction, no rollback: spec keeps its value.
        @(negedge clk); spec_en = 1; spec_taken = 1;
        @(negedge clk); spec_en = 0;
        @(negedge clk); update_en = 1; actual_taken = 1;
        @(negedge clk); update_en = 0;
        check_idx(32'h0000_0000, 6'h01);   // spec = 000001, commit = 000001
        $display("PASS correct prediction keeps speculative GHR");

        // C: mispredict again. commit = 000001 -> spec = 000010, commit = 000010.
        @(negedge clk); spec_en = 1; spec_taken = 1;
        @(negedge clk); spec_en = 0;
        @(negedge clk); update_en = 1; actual_taken = 0; rollback = 1;
        @(negedge clk); update_en = 0; rollback = 0;
        check_idx(32'h0000_0000, 6'h02);
        // D: resolve without rollback leaves spec alone, but commit becomes 000101.
        @(negedge clk); update_en = 1; actual_taken = 1;
        @(negedge clk); update_en = 0;
        check_idx(32'h0000_0000, 6'h02);
        // E: next rollback must restore from commit = 000101 -> spec = 001010.
        @(negedge clk); spec_en = 1; spec_taken = 1;
        @(negedge clk); spec_en = 0;
        @(negedge clk); update_en = 1; actual_taken = 0; rollback = 1;
        @(negedge clk); update_en = 0; rollback = 0;
        check_idx(32'h0000_0000, 6'h0A);
        $display("PASS committed GHR tracks resolved outcomes for rollback");
`endif

        $display("ALL PASS: %0d checks; reset, XOR hash, shift window, hold%s.", checks,
`ifdef GHR_SPEC
                 ", rollback");
`else
                 "");
`endif
        $finish;
    end
    initial begin #100000; $fatal(1, "TIMEOUT"); end
endmodule
`default_nettype wire
