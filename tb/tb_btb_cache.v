`timescale 1ns/1ps
`default_nettype none
module tb_btb_cache;
    reg clk = 0;
    reg rst_n = 1;
    reg [31:0] if_pc = 0, update_pc = 0, update_target = 0;
    reg update_en = 0;
    wire hit;
    wire [31:0] target_pc;
    integer checks = 0, i;

    btb_cache dut (.clk(clk), .rst_n(rst_n), .if_pc(if_pc), .hit(hit),
        .target_pc(target_pc), .update_en(update_en),
        .update_pc(update_pc), .update_target(update_target));
    always #5 clk = ~clk;

    // The BTB returns the target on a hit and zero on a miss.
    task check_lookup;
        input [31:0] pc;
        input exp_hit;
        input [31:0] exp_target;
        begin
            if_pc = pc;
            #1;
            if (hit !== exp_hit || target_pc !== exp_target) begin
                $display("FAIL pc=%h hit=%b target=%h expected hit=%b target=%h",
                         pc, hit, target_pc, exp_hit, exp_target);
                $fatal(1);
            end
            checks = checks + 1;
        end
    endtask

    // Drive one update on the next clock edge.
    task write_btb;
        input en;
        input [31:0] pc;
        input [31:0] tgt;
        begin
            @(negedge clk);
            update_en = en; update_pc = pc; update_target = tgt;
            @(posedge clk); #1;
            @(negedge clk); update_en = 0;
        end
    endtask

    initial begin
        $dumpfile("sim/btb_cache.vcd");
        $dumpvars(0, tb_btb_cache);

        // 1. Reset: every entry must miss.
        #1 rst_n = 0;
        #2;
        for (i = 0; i < 64; i = i + 1) check_lookup({24'h000000, i[5:0], 2'b00}, 0, 0);
        @(negedge clk); rst_n = 1;
        $display("PASS reset: 64/64 entries miss");

        // 2. Miss on empty entry, then Hit after write.
        check_lookup(32'h0000_0040, 0, 0);
        write_btb(1, 32'h0000_0040, 32'h0000_0100);
        check_lookup(32'h0000_0040, 1, 32'h0000_0100);
        $display("PASS miss -> write -> hit");

        // 3. Disabled update must not write.
        write_btb(0, 32'h0000_0044, 32'h0000_0200);
        check_lookup(32'h0000_0044, 0, 0);
        $display("PASS update_en=0 keeps entry empty");

        // 4. Same index, different tag: must miss (aliasing).
        check_lookup(32'h0000_0140, 0, 0);
        $display("PASS tag mismatch -> miss");

        // 5. Overwrite tag: new tag evicts old one.
        write_btb(1, 32'h0000_0140, 32'h0000_0300);
        check_lookup(32'h0000_0140, 1, 32'h0000_0300);
        check_lookup(32'h0000_0040, 0, 0);
        $display("PASS tag overwrite evicts old entry");

        // 6. Same PC, new target: target is updated.
        write_btb(1, 32'h0000_0140, 32'h0000_0400);
        check_lookup(32'h0000_0140, 1, 32'h0000_0400);
        $display("PASS target update on same tag");

        // 7. Isolation: writing one index does not disturb another.
        write_btb(1, 32'h0000_0080, 32'h0000_0500);
        check_lookup(32'h0000_0080, 1, 32'h0000_0500);
        check_lookup(32'h0000_0140, 1, 32'h0000_0400);
        $display("PASS neighbouring entries isolated");

        // 8. Upper tag bits are compared (all 24 bits).
        write_btb(1, 32'h8000_0200, 32'h8000_0600);
        check_lookup(32'h8000_0200, 1, 32'h8000_0600);
        check_lookup(32'h0000_0200, 0, 0);
        check_lookup(32'h8000_0200 ^ 32'h0000_0100, 0, 0);
        $display("PASS full 24-bit tag compare");

        // 8b. Read-during-write bypass: same line, same cycle -> IF sees new entry.
        @(negedge clk);
        if_pc = 32'h0000_00C0; update_pc = 32'h0000_00C0; update_target = 32'h0000_0700;
        update_en = 1; #1;
        if (dut.valid[6'h30] !== 1'b0 || hit !== 1'b1 || target_pc !== 32'h0000_0700) begin
            $display("FAIL bypass: hit=%b target=%h", hit, target_pc); $fatal(1);
        end
        checks = checks + 1;
        // Same line but a different tag is being written: old entry is evicted -> miss.
        update_pc = 32'h0000_01C0; #1;
        if (hit !== 1'b0) begin $display("FAIL bypass tag mismatch"); $fatal(1); end
        checks = checks + 1;
        @(posedge clk); #1; update_en = 0;
        check_lookup(32'h0000_01C0, 1, 32'h0000_0700);
        check_lookup(32'h0000_00C0, 0, 0);
        $display("PASS read-during-write bypass");

        // 9. Fill all 64 entries and read back.
        @(negedge clk); rst_n = 0; #1; @(negedge clk); rst_n = 1;
        for (i = 0; i < 64; i = i + 1)
            write_btb(1, {24'h001234, i[5:0], 2'b00}, 32'h0040_0000 + i*4);
        for (i = 0; i < 64; i = i + 1)
            check_lookup({24'h001234, i[5:0], 2'b00}, 1, 32'h0040_0000 + i*4);
        $display("PASS 64/64 entries write/read");

        // 10. An exact IF/EX address match must miss throughout reset, including
        // before the first rising edge. The attempted update must not survive reset.
        @(negedge clk); update_en = 1; update_pc = 32'h40; update_target = 32'h80; rst_n = 0;
        check_lookup(update_pc, 0, 0);
        @(posedge clk); check_lookup(update_pc, 0, 0);
        for (i = 0; i < 64; i = i + 1) check_lookup({24'h001234, i[5:0], 2'b00}, 0, 0);
        @(negedge clk); update_en = 0; rst_n = 1;
        check_lookup(update_pc, 0, 0);
        write_btb(1, 32'h40, 32'h90);
        check_lookup(32'h40, 1, 32'h90);
        $display("ALL PASS: %0d checks; Hit/Miss/Tag overwrite; 64/64 entries.", checks);
        $finish;
    end
    initial begin #50000; $fatal(1, "TIMEOUT"); end
endmodule
`default_nettype wire
