`timescale 1ns/1ps
`default_nettype none
module tb_pht_2bit;
    reg clk = 0;
    reg rst_n = 1;
    reg [5:0] lookup_index = 0, update_index = 0;
    reg update_en = 0, actual_taken = 0;
    wire pred_taken;
    wire [1:0] lookup_state = dut.counters[lookup_index];
    integer checks = 0, i;
    pht_2bit dut (.clk(clk), .rst_n(rst_n), .lookup_index(lookup_index),
        .pred_taken(pred_taken), .update_en(update_en),
        .update_index(update_index), .actual_taken(actual_taken));
    always #5 clk = ~clk;

    task check_state;
        input [5:0] idx;
        input [1:0] expected;
        begin
            lookup_index = idx;
            #1;
            if (dut.counters[idx] !== expected || pred_taken !== expected[1]) begin
                $display("FAIL index=%0d state=%b expected=%b pred=%b", idx,
                         dut.counters[idx], expected, pred_taken);
                $fatal(1);
            end
            checks = checks + 1;
        end
    endtask

    task train;
        input [5:0] idx;
        input en;
        input outcome;
        input [1:0] expected;
        begin
            @(negedge clk);
            update_index = idx; update_en = en; actual_taken = outcome;
            @(posedge clk); #1;
            update_en = 0; // Hết chu kỳ ghi: đọc lại giá trị đã lưu (không bypass)
            check_state(idx, expected);
            $display("PASS idx=%0d en=%b actual=%b state=%b pred=%b",
                     idx, en, outcome, expected, pred_taken);
            @(negedge clk);
        end
    endtask

    initial begin
        $dumpfile("sim/pht_2bit.vcd");
        $dumpvars(0,tb_pht_2bit);
        #1 rst_n = 0;
        #2;
        for (i = 0; i < 64; i = i + 1) check_state(i[5:0], 2'b01);
        @(negedge clk); rst_n = 1;
        $display("PASS reset: all 64 entries = 01");
        // All eight FSM edges, including saturation self loops.
        train(0,1,0,2'b00); // 01 -> 00
        train(0,1,0,2'b00); // 00 -> 00
        train(0,1,1,2'b01); // 00 -> 01
        train(0,1,1,2'b10); // 01 -> 10
        train(0,1,1,2'b11); // 10 -> 11
        train(0,1,1,2'b11); // 11 -> 11
        train(0,1,0,2'b10); // 11 -> 10
        train(0,1,0,2'b01); // 10 -> 01
        train(0,0,1,2'b01); // disabled update
        // Separate lookup/update addresses; entry 0 must stay unchanged.
        train(63,1,1,2'b10);
        check_state(0,2'b01);
        // Check write/read and isolation across every address.
        for (i = 1; i < 63; i = i + 1) check_state(i[5:0],2'b01);
        for (i = 0; i < 63; i = i + 1) begin
            @(negedge clk);
            lookup_index = 63; update_index = i[5:0];
            update_en = 1; actual_taken = 1;
            @(posedge clk); #1;
            if (pred_taken !== 1'b1) $fatal(1,"Independent lookup failed");
            checks = checks + 1;
            update_en = 0;
            check_state(i[5:0], 2'b10);
            @(negedge clk);
        end
        for (i = 0; i < 64; i = i + 1) check_state(i[5:0],2'b10);
        // Read-during-write bypass: IF đọc đúng dòng EX đang ghi trong cùng chu kỳ.
        // Trước cạnh lên, bộ nhớ vẫn giữ giá trị cũ nhưng pred_taken phải là giá trị mới.
        @(negedge clk);
        lookup_index = 5; update_index = 5; update_en = 1; actual_taken = 0; #1;
        if (dut.counters[5] !== 2'b10 || pred_taken !== 1'b0) $fatal(1,"Bypass 10->01 failed");
        checks = checks + 1;
        @(posedge clk); #1; update_en = 0; check_state(5, 2'b01);
        @(negedge clk);
        update_en = 1; actual_taken = 1; #1;
        if (dut.counters[5] !== 2'b01 || pred_taken !== 1'b1) $fatal(1,"Bypass 01->10 failed");
        checks = checks + 1;
        @(posedge clk); #1; update_en = 0; check_state(5, 2'b10);
        // Khác dòng: không bypass, đọc giá trị đã lưu.
        @(negedge clk);
        lookup_index = 6; update_index = 5; update_en = 1; actual_taken = 0; #1;
        if (pred_taken !== 1'b1) $fatal(1,"No-bypass on different index failed");
        checks = checks + 1;
        @(posedge clk); #1; update_en = 0; check_state(5, 2'b01);
        $display("PASS read-during-write bypass");
        // Reset priority even when update_en is asserted.
        @(negedge clk); update_en = 1; actual_taken = 1; rst_n = 0;
        #1;
        for (i = 0; i < 64; i = i + 1) check_state(i[5:0],2'b01);
        $display("ALL PASS: %0d checks; 8/8 FSM transitions; 64/64 entries; bypass.",checks);
        $finish;
    end
    initial begin #20000; $fatal(1,"TIMEOUT"); end
endmodule
`default_nettype wire

