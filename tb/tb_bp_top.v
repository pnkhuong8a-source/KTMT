`timescale 1ns/1ps
`default_nettype none

module tb_bp_top;
    reg clk = 0, rst_n = 0;
    reg [31:0] if_pc = 0, ex_pc = 0, ex_actual_target = 0, ex_pred_target = 0;
    reg ex_is_branch = 0, ex_actual_taken = 0, ex_pred_taken = 0;
    wire pred_taken, mispredict_flush;
    wire [31:0] pred_target_pc, recover_pc;
    integer checks = 0, k;
    localparam [31:0] PC = 32'h40, DEST = 32'h80;
    always #5 clk = ~clk; // Chu kỳ 10 ns
    reg stall_if = 0;
    // Chỉ số PHT được CPU chuyển qua IF/ID, ID/EX. Testbench dựng lại đúng hai thanh ghi đó
    // (giống id_pht_idx, ex_pht_idx trong mips_pipeline_bp) rồi đưa ex_index vào bp_top.
    reg [5:0] id_index = 0, ex_index = 0;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            id_index <= 6'd0;
            ex_index <= 6'd0;
        end else begin
            if (!stall_if) id_index <= dut.lookup_index;
            ex_index <= id_index;
        end
    end
    reg [5:0] b_fetch_index;
    reg if_branch_accepted = 0, if_pred_taken = 0;
    `ifdef GHR_SPEC
    localparam SPEC = 1;  // python scripts/test.py --spec
`else
    localparam SPEC = 0;  // python scripts/test.py
`endif
    bp_top #(.GHR_SPEC(SPEC)) dut (
        .clk(clk), .rst_n(rst_n), .if_pc(if_pc),
        .if_branch_accepted(if_branch_accepted), .if_pred_taken(if_pred_taken),
        .pred_taken(pred_taken), .pred_target_pc(pred_target_pc),
        .lookup_index(), .ex_index(ex_index),
        .ex_is_branch(ex_is_branch), .ex_pc(ex_pc),
        .ex_actual_taken(ex_actual_taken), .ex_actual_target(ex_actual_target),
        .ex_pred_taken(ex_pred_taken), .ex_pred_target(ex_pred_target),
        .mispredict_flush(mispredict_flush), .recover_pc(recover_pc)
    );

    // So sánh chặt để tín hiệu X/Z cũng bị báo lỗi trên trình mô phỏng 4 trạng thái.
    task check;
        input ok;
        input [8*80-1:0] label_text;
        begin
            checks = checks + 1;
            if (ok !== 1'b1) $fatal(1, "FAIL #%0d @%0t: %0s", checks, $time, label_text);
            $display("PASS #%0d: %0s", checks, label_text);
        end
    endtask

    // Tiêm dữ liệu EX để cô lập từng trường hợp, kể cả lỗi địa chỉ đích.
    // Các ca này kết thúc trước cạnh ghi, không làm thay đổi PHT/GHR/BTB.
    task try_ex;
        input valid, predicted, actual;
        input [31:0] predicted_pc;
        input expected_flush;
        input [31:0] expected_pc;
        begin
            ex_is_branch = valid; ex_pred_taken = predicted; ex_actual_taken = actual;
            ex_pred_target = predicted_pc; ex_actual_target = DEST; ex_pc = PC;
            #1;
            check(mispredict_flush === expected_flush &&
                  (!expected_flush || recover_pc === expected_pc), "EX: flush and recovery PC");
        end
    endtask

    // Mô phỏng một nhánh qua IF -> ID -> EX. Giữ bản dự đoán lấy ở IF,
    // rồi đổi if_pc để phát hiện lỗi lấy nhầm tín hiệu của lệnh mới.
    task branch;
        input actual;
        input [31:0] target;
        reg saved_taken;
        reg [31:0] saved_target;
        reg [5:0] saved_index;
        begin
            if_pc = PC; #1;
            saved_taken = pred_taken; saved_target = pred_target_pc;
            saved_index = dut.lookup_index;
            if_branch_accepted = 1; if_pred_taken = saved_taken;
            @(negedge clk); if_pc = PC + 4;
            if_branch_accepted = 0;
            @(negedge clk); if_pc = PC + 8;
            ex_pc = PC; ex_pred_taken = saved_taken; ex_pred_target = saved_target;
            ex_is_branch = 1; ex_actual_taken = actual; ex_actual_target = target;
            #1;
            check(ex_index === saved_index, "IF index reaches EX");
            check(mispredict_flush === ((saved_taken != actual) ||
                  (actual && saved_target != target)), "End-to-end flush");
            if (mispredict_flush)
                check(recover_pc === (actual ? target : PC + 4), "End-to-end recovery");
            @(negedge clk); ex_is_branch = 0; if_pc = PC; #1;
        end
    endtask

    initial begin
        $dumpfile("sim/bp_top.vcd"); $dumpvars(0, tb_bp_top);
        @(negedge clk);
        check(!pred_taken && !mispredict_flush, "Reset");
        rst_n = 1; if_pc = PC; #1;
        check(!pred_taken, "Cold start");
        try_ex(0,1,0,DEST,0,0); // Lệnh thường
        try_ex(1,0,0,0,0,0);    // Cùng không nhảy, bỏ qua đích
        try_ex(1,1,1,DEST,0,0); // Đúng hướng và đích
        ex_is_branch = 0;
        @(negedge clk);
        try_ex(1,0,1,0,1,DEST);
        try_ex(1,1,0,DEST,1,PC+4);
        try_ex(1,1,1,32'h90,1,DEST);
        ex_is_branch = 0;
        @(negedge clk);
        // Giữ lệnh ở ID khi IF bị dừng một nhịp, rồi cho đi tiếp.
        if_pc = PC; @(negedge clk); if_pc = PC+4; stall_if = 1;
        @(negedge clk); stall_if = 0;
        @(negedge clk); check(ex_index === 6'h10, "Stall preserves ID index");
        // Sau 6 lần Taken, GHR = 111111. Lần thứ 7 huấn luyện dòng ổn định.
        for (k = 0; k < 7; k = k + 1) branch(1, DEST);
        check(pred_taken && pred_target_pc === DEST, "Warm predictor: Taken and BTB hit");
        if_pc = PC + 32'h100; #1;
        check(dut.pht_taken && !pred_taken, "Same index, different tag: BTB miss blocks Taken");
        branch(1, DEST); // Đúng cả hướng và đích
        branch(1, 32'ha0); // Đúng hướng nhưng sai đích
        check(pred_taken && pred_target_pc === 32'ha0, "Replace stale BTB target");
        branch(0, DEST); // Đã nhảy nhưng phải quay lại PC+4
        rst_n = 0; ex_is_branch = 1; ex_actual_taken = 1; ex_pred_taken = 0; #1;
        check(!pred_taken && pred_target_pc === 32'd0 && !mispredict_flush,
              "Reset suppresses a matching BTB update and EX flush");
        ex_is_branch = 0;
        // Hai nhánh liên tiếp: A được đoán Taken đến B, B được đoán Not Taken.
        // B phải dùng chỉ số đã chụp tại IF dù lịch sử thay đổi trước khi B tới EX.
        @(negedge clk); rst_n = 1; if_pc = PC;
        if_branch_accepted = 1; if_pred_taken = 1;
        @(negedge clk); if_pc = DEST;
        if_pred_taken = 0;
        #1; b_fetch_index = dut.lookup_index;
`ifdef GHR_SPEC
        check(b_fetch_index === 6'h21, "B sees A's prediction before A resolves");
`else
        check(b_fetch_index === 6'h20, "B sees only resolved branches at IF");
`endif
        @(negedge clk); if_pc = DEST + 4;
        if_branch_accepted = 0;
        ex_is_branch = 1; ex_pc = PC; ex_pred_taken = 1; ex_actual_taken = 1;
        ex_pred_target = DEST; ex_actual_target = DEST;
        @(negedge clk); ex_pc = DEST; ex_pred_taken = 0; ex_actual_taken = 1;
        ex_actual_target = 32'hc0; if_pc = DEST; #1;
        check(ex_index === b_fetch_index && dut.lookup_index != b_fetch_index,
              "Consecutive branches: use captured index, not current GHR");
        @(negedge clk); ex_is_branch = 0;
        // Sau hai nhánh Taken, GHR = 3. Đọc lại đúng dòng B đã huấn luyện.
        if_pc = {24'd0, (b_fetch_index ^ 6'h03), 2'b00}; #1;
        check(dut.pht_taken, "Flush still trains the original PHT entry");
        $display("ALL PASS: %0d checks", checks);
        $finish;
    end
    initial begin #5000; $fatal(1, "Timeout"); end
endmodule
`default_nettype wire
