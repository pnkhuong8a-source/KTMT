`timescale 1ns/1ps

module tb_perf_counter;
    reg         clk;
    reg         rst_n;
    reg         halt;
    reg         ex_is_branch;
    reg         stall_ex;
    reg         mispredict_flush;

    wire [31:0] total_cycles;
    wire [31:0] total_branches;
    wire [31:0] total_flushes;
    wire [31:0] correct_preds;

    // Kết nối với module perf_counter của bạn
    perf_counter uut (
        .clk              (clk),
        .rst_n            (rst_n),
        .halt             (halt),
        .ex_is_branch     (ex_is_branch),
        .stall_ex         (stall_ex),
        .mispredict_flush (mispredict_flush),
        .total_cycles     (total_cycles),
        .total_branches   (total_branches),
        .total_flushes    (total_flushes),
        .correct_preds    (correct_preds)
    );

    // Tạo xung nhịp chu kỳ 10ns (100 MHz)
    always #5 clk = ~clk;

    initial begin
        // Xuất file dạng sóng để mở bằng GTKWave
        $dumpfile("sim/perf_counter.vcd");
        $dumpvars(0, tb_perf_counter);

        // Khởi tạo ban đầu
        clk = 0; rst_n = 0; halt = 0;
        ex_is_branch = 0; stall_ex = 0; mispredict_flush = 0;
        #15 rst_n = 1;

        // Chu kỳ 1: Lệnh thường (không phải nhánh)
        @(posedge clk);
        ex_is_branch = 0;

        // Chu kỳ 2: Lệnh nhánh ĐOÁN ĐÚNG
        @(posedge clk);
        ex_is_branch = 1; mispredict_flush = 0;

        // Chu kỳ 3: Lệnh nhánh ĐOÁN SAI (Flush)
        @(posedge clk);
        ex_is_branch = 1; mispredict_flush = 1;

        // Chu kỳ 4: Lệnh nhánh nhưng đang bị STALL (không được đếm trùng)
        @(posedge clk);
        ex_is_branch = 1; stall_ex = 1; mispredict_flush = 0;

        // Chu kỳ 5: Hết stall, lệnh nhánh ĐOÁN ĐÚNG
        @(posedge clk);
        ex_is_branch = 1; stall_ex = 0; mispredict_flush = 0;

        // Chu kỳ 6: Kết thúc chương trình (halt = 1)
        @(posedge clk);
        ex_is_branch = 0; halt = 1;

        #20;
        $display("=== KET QUA MO PHONG PERF_COUNTER ===");
        $display("Tong chu ky (total_cycles)    = %d", total_cycles);
        $display("Tong lenh nhanh (branches)    = %d (Ky vong: 3)", total_branches);
        $display("So lan doan dung (correct)    = %d (Ky vong: 2)", correct_preds);
        $display("So lan flush (flushes)        = %d (Ky vong: 1)", total_flushes);
        $finish;
    end
endmodule