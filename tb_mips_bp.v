`timescale 1ns/1ps

module tb_mips_bp;
    reg clk;
    reg rst_n;

    wire        halt_base, halt_bp;
    wire [31:0] s0_base, s0_bp;
    wire [31:0] cyc_base, br_base, fl_base, cor_base;
    wire [31:0] cyc_bp,   br_bp,   fl_bp,   cor_bp;

    // Cấu hình 1: MIPS cơ sở (Always Not Taken)
    mips_pipeline_bp #(.ENABLE_BP(0)) u_mips_base (
        .clk(clk), .rst_n(rst_n), .halt(halt_base), .reg_s0_out(s0_base),
        .total_cycles(cyc_base), .total_branches(br_base),
        .total_flushes(fl_base), .correct_preds(cor_base)
    );

    // Cấu hình 2: MIPS tích hợp Gshare + BTB
    mips_pipeline_bp #(.ENABLE_BP(1)) u_mips_bp (
        .clk(clk), .rst_n(rst_n), .halt(halt_bp), .reg_s0_out(s0_bp),
        .total_cycles(cyc_bp), .total_branches(br_bp),
        .total_flushes(fl_bp), .correct_preds(cor_bp)
    );

    always #5 clk = ~clk;

    // Giới hạn thời gian chống treo mô phỏng nếu mạch có lỗi
    initial begin
        #10000;
        $display("TIMEOUT: Chuong trinh chua chay xong sau 10000ns!");
        $finish;
    end

    initial begin
        $dumpfile("mips_bp_wave.vcd");
        $dumpvars(0, tb_mips_bp);

        clk = 0; rst_n = 0;
        #15 rst_n = 1;

        wait(halt_base && halt_bp);
        #20;

        $display("==========================================================");
        $display("      KET QUA SO SANH HIEU NANG MIPS PIPELINE (GSHARE+BTB) ");
        $display("==========================================================");
        $display("Thanh ghi $s0 (Ky vong = 12): Base = %0d | Gshare+BTB = %0d", s0_base, s0_bp);
        $display("----------------------------------------------------------");
        $display("Thong so            | MIPS Co so | Gshare + BTB");
        $display("----------------------------------------------------------");
        $display("Tong chu ky (Cycles)| %10d | %12d", cyc_base, cyc_bp);
        $display("Tong lenh nhanh     | %10d | %12d", br_base,  br_bp);
        $display("Doan dung (Correct) | %10d | %12d", cor_base, cor_bp);
        $display("So lan Flush        | %10d | %12d", fl_base,  fl_bp);
        $display("==========================================================");
        $finish;
    end
endmodule