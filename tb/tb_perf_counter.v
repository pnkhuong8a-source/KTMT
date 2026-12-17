`timescale 1ns/1ps
`default_nettype none

module tb_perf_counter;
    reg         clk = 0;
    reg         rst_n = 0;
    reg         halt = 0;
    reg         ex_is_branch = 0;
    reg         ex_is_uncond = 0;
    reg         retire = 0;
    reg         mispredict_flush = 0;

    wire [31:0] total_cycles, total_branches, total_flushes, correct_preds, total_instrs;
    wire [31:0] total_uncond, uncond_flushes;

    integer errors = 0;
    task check;
        input ok;
        input [8*64-1:0] msg;
        begin
            if (ok !== 1'b1) begin
                errors = errors + 1;
                $display("FAIL: %0s", msg);
            end
        end
    endtask

    perf_counter uut (
        .clk              (clk),
        .rst_n            (rst_n),
        .halt             (halt),
        .ex_is_branch     (ex_is_branch),
        .ex_is_uncond     (ex_is_uncond),
        .retire           (retire),
        .mispredict_flush (mispredict_flush),
        .total_cycles     (total_cycles),
        .total_branches   (total_branches),
        .total_flushes    (total_flushes),
        .correct_preds    (correct_preds),
        .total_instrs     (total_instrs),
        .total_uncond     (total_uncond),
        .uncond_flushes   (uncond_flushes)
    );

    always #5 clk = ~clk; // Chu kỳ 10 ns

    initial begin
        $dumpfile("sim/perf_counter.vcd");
        $dumpvars(0, tb_perf_counter);

        // Đổi đầu vào ở cạnh xuống, DUT lấy mẫu ở cạnh lên.
        @(negedge clk); rst_n = 1;
        // Chu kỳ 1: lệnh thường hoàn tất
        retire = 1;
        // Chu kỳ 2: nhánh đoán đúng, một lệnh hoàn tất
        @(negedge clk); ex_is_branch = 1; mispredict_flush = 0; retire = 1;
        // Chu kỳ 3: nhảy vô điều kiện đoán sai (flush), WB nhận bubble
        @(negedge clk); ex_is_branch = 1; ex_is_uncond = 1; mispredict_flush = 1; retire = 0;
        // Chu kỳ 4: không có nhánh, một lệnh hoàn tất
        @(negedge clk); ex_is_branch = 0; ex_is_uncond = 0; mispredict_flush = 0; retire = 1;
        // Chu kỳ 5: nhảy vô điều kiện đoán đúng, một lệnh hoàn tất
        @(negedge clk); ex_is_branch = 1; ex_is_uncond = 1; retire = 1;
        // Kết thúc: halt = 1, các bộ đếm phải đứng yên dù đầu vào vẫn bật
        @(negedge clk); halt = 1; mispredict_flush = 1;
        repeat (2) @(negedge clk);

        check(total_cycles   === 5, "5 chu ky truoc halt");
        check(total_branches === 3, "3 lenh nhanh");
        check(total_flushes  === 1, "1 lan flush");
        check(correct_preds  === 2, "2 lan doan dung");
        check(total_instrs   === 4, "4 lenh hoan tat (bubble khong tinh)");
        check(total_uncond   === 2, "2 nhay vo dieu kien");
        check(uncond_flushes === 1, "1 lan doan sai nhay vo dieu kien");
        if (errors) $fatal(1, "CO %0d LOI", errors);
        $display("ALL PASS: 5 cycles, 3 branches (2 uncond), 2 correct, 1 flush, 4 instrs");
        $finish;
    end
endmodule
`default_nettype wire