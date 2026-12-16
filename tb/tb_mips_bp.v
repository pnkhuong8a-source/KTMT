`timescale 1ns/1ps

// Testbench tích hợp: chạy song song MIPS cơ sở (ENABLE_BP=0) và MIPS + Gshare/BTB
// (ENABLE_BP=1) trên 2 chương trình, tự kiểm tra $s0 và in bảng hiệu năng.
//   P1: sw/imem.hex          (2 vòng lặp lồng nhau, kỳ vọng $s0 = 12)
//   P2: sw/imem_loaduse.hex  (lw ngay trước beq -> load-use stall, kỳ vọng $s0 = 10)
// Chạy từ thư mục gốc repo:
//   iverilog -g2012 -y rtl -s tb_mips_bp -o sim/mips_sim.vvp tb/tb_mips_bp.v
//   vvp sim/mips_sim.vvp
module tb_mips_bp;
    reg clk;
    reg rst_n;
    integer errors = 0;
`ifdef GHR_SPEC
    localparam P1_BP_FLUSHES = 12;
`else
    localparam P1_BP_FLUSHES = 14;
`endif

    wire        h1b, h1p, h2b, h2p;
    wire [31:0] s1b, s1p, s2b, s2p;
    wire [31:0] c1b, b1b, f1b, k1b,  c1p, b1p, f1p, k1p;
    wire [31:0] c2b, b2b, f2b, k2b,  c2p, b2p, f2p, k2p;

    mips_pipeline_bp #(.ENABLE_BP(0), .IMEM_FILE("sw/imem.hex")) u_p1_base (
        .clk(clk), .rst_n(rst_n), .halt(h1b), .reg_s0_out(s1b),
        .total_cycles(c1b), .total_branches(b1b), .total_flushes(f1b), .correct_preds(k1b));
    mips_pipeline_bp #(.ENABLE_BP(1), .IMEM_FILE("sw/imem.hex")) u_p1_bp (
        .clk(clk), .rst_n(rst_n), .halt(h1p), .reg_s0_out(s1p),
        .total_cycles(c1p), .total_branches(b1p), .total_flushes(f1p), .correct_preds(k1p));
    mips_pipeline_bp #(.ENABLE_BP(0), .IMEM_FILE("sw/imem_loaduse.hex")) u_p2_base (
        .clk(clk), .rst_n(rst_n), .halt(h2b), .reg_s0_out(s2b),
        .total_cycles(c2b), .total_branches(b2b), .total_flushes(f2b), .correct_preds(k2b));
    mips_pipeline_bp #(.ENABLE_BP(1), .IMEM_FILE("sw/imem_loaduse.hex")) u_p2_bp (
        .clk(clk), .rst_n(rst_n), .halt(h2p), .reg_s0_out(s2p),
        .total_cycles(c2p), .total_branches(b2p), .total_flushes(f2p), .correct_preds(k2p));

    always #5 clk = ~clk;

    // Đếm số nhịp load-use stall của P2 (bản có BP) để chứng minh tình huống đã xảy ra.
    integer stalls_p2 = 0;
    always @(posedge clk) if (rst_n && !h2p && u_p2_bp.stall_if) stalls_p2 = stalls_p2 + 1;

    // Hồi quy đồng bộ chỉ số: lệnh nhánh ở EX phải dùng đúng chỉ số Gshare đã chụp
    // ở IF. Theo dõi từng lần nạp lệnh, kể cả khi PC xuất hiện lại trong vòng lặp.
    reg [5:0] fetched_index, issued_index;
    always @(posedge clk) begin
        if (rst_n && !u_p2_bp.stall_id && !u_p2_bp.mispredict_flush && !h2p) begin
            fetched_index <= u_p2_bp.u_bp_top.lookup_index;
            issued_index <= fetched_index;
        end
        if (rst_n && !h2p && u_p2_bp.ex_is_branch &&
            u_p2_bp.u_bp_top.ex_index !== issued_index) begin
            $display("FAIL @%0t: nhanh PC=%h dung ex_index=%0d, ky vong %0d (lech do stall)",
                     $time, u_p2_bp.ex_pc, u_p2_bp.u_bp_top.ex_index,
                     issued_index);
            errors = errors + 1;
        end
    end

    initial begin
        #20000;
        $display("TIMEOUT: chuong trinh chua chay xong sau 20000ns!");
        $fatal(1);
    end

    task check;
        input ok;
        input [8*60-1:0] msg;
        begin
            if (ok !== 1'b1) begin
                $display("FAIL: %0s", msg);
                errors = errors + 1;
            end else
                $display("PASS: %0s", msg);
        end
    endtask

    task print_row;
        input [8*20-1:0] name;
        input [31:0] cb, cp, bb, bp, kb, kp, fb, fp;
        begin
            $display("%0s", name);
            $display("  Tong chu ky (Cycles)| %10d | %12d", cb, cp);
            $display("  Tong lenh nhanh     | %10d | %12d", bb, bp);
            $display("  Doan dung (Correct) | %10d | %12d", kb, kp);
            $display("  So lan Flush        | %10d | %12d", fb, fp);
            $display("  Ty le doan dung (%%) | %10.1f | %12.1f",
                     100.0 * kb / bb, 100.0 * kp / bp);
        end
    endtask

    initial begin
        $dumpfile("sim/mips_bp_wave.vcd");
        $dumpvars(0, tb_mips_bp);

        clk = 0; rst_n = 0;
        @(negedge clk); rst_n = 1;

        wait(h1b && h1p && h2b && h2p);
        #20;

        $display("==========================================================");
        $display("      KET QUA SO SANH HIEU NANG MIPS PIPELINE (GSHARE+BTB) ");
        $display("==========================================================");
        $display("Thong so              | MIPS Co so | Gshare + BTB");
        $display("----------------------------------------------------------");
        print_row("P1: test_program", c1b, c1p, b1b, b1p, k1b, k1p, f1b, f1p);
        $display("----------------------------------------------------------");
        print_row("P2: test_loaduse", c2b, c2p, b2b, b2p, k2b, k2p, f2b, f2p);
        $display("  So nhip load-use stall (Gshare+BTB) = %0d", stalls_p2);
        $display("==========================================================");
        check(s1b == 32'd12 && s1p == 32'd12, "P1: $s0 = 12 (ca hai cau hinh)");
        check(s2b == 32'd10 && s2p == 32'd10, "P2: $s0 = 10 (ca hai cau hinh)");
        check(b1b == 27 && b1p == 27, "P1: 27 nhanh (ca hai cau hinh)");
        check(b2b == 11 && b2p == 11, "P2: 11 nhanh (ca hai cau hinh)");
        check(f1b == 17 && f1p == P1_BP_FLUSHES, "P1: so lan flush cua ANT va Gshare");
        check(f2b == 6 && f2p == 5, "P2: so lan flush cua ANT va Gshare");
        check(stalls_p2 == 6, "P2: 6 nhip load-use stall");
        check(c1b == 69 + 3 + 2*f1b && c1p == 69 + 3 + 2*f1p, "P1: chu ky theo so lenh va flush");
        check(c2b == 38 + 3 + 6 + 2*f2b && c2p == 38 + 3 + 6 + 2*f2p, "P2: chu ky theo so lenh, stall va flush");
        if (errors) $fatal(1, "CO %0d LOI", errors);
        $display("ALL PASS");
        $finish;
    end
endmodule
