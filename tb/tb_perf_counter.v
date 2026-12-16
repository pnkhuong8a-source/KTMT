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
        // Đổi đầu vào ở cạnh xuống, DUT lấy mẫu ở cạnh lên. Chu kỳ 1 là lệnh thường.
        @(negedge clk); rst_n = 1;

        // Chu kỳ 2: Lệnh nhánh ĐOÁN ĐÚNG
        @(negedge clk);
        ex_is_branch = 1; mispredict_flush = 0;

        // Chu kỳ 3: Lệnh nhánh ĐOÁN SAI (Flush)
        @(negedge clk);
        ex_is_branch = 1; mispredict_flush = 1;

        // Chu kỳ 4: Lệnh nhánh nhưng đang bị STALL (không được đếm trùng)
        @(negedge clk);
        ex_is_branch = 1; stall_ex = 1; mispredict_flush = 0;

        // Chu kỳ 5: Hết stall, lệnh nhánh ĐOÁN ĐÚNG
        @(negedge clk);
        ex_is_branch = 1; stall_ex = 0; mispredict_flush = 0;

        // Chu kỳ 6: Kết thúc chương trình (halt = 1)
        @(negedge clk);
        halt = 1; mispredict_flush = 1;

        repeat (2) @(negedge clk);
        if (total_cycles !== 5 || total_branches !== 3 || correct_preds !== 2 || total_flushes !== 1)
            $fatal(1, "cycles=%0d branches=%0d correct=%0d flushes=%0d",
                   total_cycles, total_branches, correct_preds, total_flushes);
        $display("ALL PASS: 5 cycles, 3 branches, 2 correct, 1 flush");
        $finish;
    end
endmodule
