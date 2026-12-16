`timescale 1ns/1ps
`default_nettype none

module pipeline_hazards_case #(parameter ENABLE_BP = 1, parameter GHR_SPEC = 0) (
    input wire clk, rst_n,
    output reg done
);
    wire halt;
    wire [31:0] s0, cycles, branches, flushes;
    integer stalls = 0, errors = 0;

        mips_pipeline_bp #(.ENABLE_BP(ENABLE_BP), .IMEM_FILE("tb/data/pipeline_hazards.hex"),
                       .GHR_SPEC(GHR_SPEC)) dut (
        .clk(clk), .rst_n(rst_n), .halt(halt), .reg_s0_out(s0),
        .total_cycles(cycles), .total_branches(branches), .total_flushes(flushes),
        .correct_preds()
    );

    always @(posedge clk)
        if (rst_n && !halt && dut.stall_if) stalls <= stalls + 1;

    task check_word;
        input [31:0] actual, expected;
        input [8*48-1:0] label_text;
        begin
            if (actual !== expected) begin
                $display("FAIL BP=%0d %0s: got %h, expected %h", ENABLE_BP, label_text, actual, expected);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        done = 0;
        wait (halt);
        repeat (4) @(negedge clk);
        check_word(s0, 32'h8001, "andi zero extension");
        check_word(dut.regs[9], 7, "addi overwrites load");
        check_word(dut.regs[10], 3, "andi overwrites load");
        check_word(dut.regs[12], 32'h8004, "R-type reads loaded rt");
        check_word(dut.dmem[1], 32'h8001, "forwarded store data");
        check_word(dut.regs[17], 32'h8001, "forwarded load base");
        check_word(dut.dmem[0], 32'h8001, "wrong-path store squashed");
        check_word(dut.regs[18], 9, "unsupported R funct has no writeback");
        check_word(stalls, 4, "load-use stalls");
        check_word(branches, 2, "resolved branches before syscall");
        check_word(flushes, 1, "mispredictions before syscall");
        check_word(dut.u_bp_top.u_ghr.ghr_used, 2, "history at halt (taken, not taken)");
        // 22 instructions, 3 cycles to drain to WB, 4 stalls and a 2-cycle flush.
        check_word(cycles, 31, "cycles to halt");
        if (errors) $fatal(1, "BP=%0d: %0d failed checks", ENABLE_BP, errors);
        done = 1;
    end
endmodule

module tb_pipeline_hazards;
    reg clk = 0, rst_n = 0;
    wire done_base, done_bp;
    always #5 clk = ~clk;

    `ifdef GHR_SPEC
    localparam SPEC = 1;
`else
    localparam SPEC = 0;
`endif
    pipeline_hazards_case #(.ENABLE_BP(0), .GHR_SPEC(SPEC)) base (.clk(clk), .rst_n(rst_n), .done(done_base));
    pipeline_hazards_case #(.ENABLE_BP(1), .GHR_SPEC(SPEC)) bp (.clk(clk), .rst_n(rst_n), .done(done_bp));

    initial begin
        @(negedge clk); rst_n = 1;
        wait (done_base && done_bp);
        $display("ALL PASS: pipeline hazards (ANT and Gshare)");
        $finish;
    end
    initial begin #2000; $fatal(1, "Timeout waiting for syscall"); end
endmodule
`default_nettype wire
