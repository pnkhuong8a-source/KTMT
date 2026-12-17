`timescale 1ns/1ps
`default_nettype none
// Kiểm thử độc lập bp_controller: duyệt hết mọi tổ hợp đầu vào điều khiển
// và so với quy tắc viết lại từ đặc tả (không chép biểu thức từ RTL).
module tb_bp_controller;
    reg         ex_is_branch, ex_actual_taken, ex_pred_taken;
    reg  [31:0] ex_pc, ex_actual_target, ex_pred_target;
    wire        mispredict_flush;
    wire [31:0] recover_pc;
    integer errors = 0, checks = 0, v, k;
    reg         exp_flush;
    reg  [31:0] exp_pc;

    bp_controller dut (
        .ex_is_branch(ex_is_branch), .ex_pc(ex_pc),
        .ex_actual_taken(ex_actual_taken), .ex_actual_target(ex_actual_target),
        .ex_pred_taken(ex_pred_taken), .ex_pred_target(ex_pred_target),
        .mispredict_flush(mispredict_flush), .recover_pc(recover_pc));

    // Đặc tả: chỉ lệnh nhánh mới được flush.
    //   Đoán Not Taken, thực tế Taken      -> flush, về đích thực
    //   Đoán Taken, thực tế Not Taken      -> flush, về PC + 4
    //   Cùng Taken nhưng đích dự đoán sai  -> flush, về đích thực
    //   Cùng Not Taken                     -> không flush (đích dự đoán vô nghĩa)
    task run_case;
        begin
            #1;
            exp_flush = 1'b0;
            exp_pc    = 32'hx;
            if (ex_is_branch) begin
                if (!ex_pred_taken && ex_actual_taken) begin exp_flush = 1; exp_pc = ex_actual_target; end
                if ( ex_pred_taken && !ex_actual_taken) begin exp_flush = 1; exp_pc = ex_pc + 4; end
                if ( ex_pred_taken && ex_actual_taken && ex_pred_target != ex_actual_target)
                    begin exp_flush = 1; exp_pc = ex_actual_target; end
            end
            checks = checks + 1;
            if (mispredict_flush !== exp_flush || (exp_flush && recover_pc !== exp_pc)) begin
                errors = errors + 1;
                $display("FAIL br=%b pred=%b act=%b pc=%h ptgt=%h atgt=%h -> flush=%b rec=%h (ky vong %b %h)",
                         ex_is_branch, ex_pred_taken, ex_actual_taken, ex_pc, ex_pred_target,
                         ex_actual_target, mispredict_flush, recover_pc, exp_flush, exp_pc);
            end
        end
    endtask

    initial begin
        // 1. Duyệt hết 16 tổ hợp: 3 bit điều khiển x (đích dự đoán đúng / sai).
        for (v = 0; v < 16; v = v + 1) begin
            ex_is_branch = v[0]; ex_pred_taken = v[1]; ex_actual_taken = v[2];
            ex_pc = 32'h0000_0040; ex_actual_target = 32'h0000_0080;
            ex_pred_target = v[3] ? 32'h0000_0090 : 32'h0000_0080;
            run_case;
        end
        // 2. Giá trị ngẫu nhiên, kể cả PC gần 0xFFFFFFFC (PC + 4 tràn về 0).
        for (k = 0; k < 2000; k = k + 1) begin
            ex_is_branch = $random; ex_pred_taken = $random; ex_actual_taken = $random;
            ex_pc = {$random} & 32'hFFFF_FFFC;
            if (k % 100 == 0) ex_pc = 32'hFFFF_FFFC;
            ex_actual_target = {$random} & 32'hFFFF_FFFC;
            ex_pred_target = ($random & 1) ? ex_actual_target : ({$random} & 32'hFFFF_FFFC);
            run_case;
        end
        if (errors) $fatal(1, "CO %0d/%0d LOI", errors, checks);
        $display("ALL PASS: %0d checks; 16/16 to hop dieu khien + 2000 ca ngau nhien", checks);
        $finish;
    end
endmodule
`default_nettype wire
