`timescale 1ns/1ps

// Testbench tích hợp: so sánh ANT và Gshare trên 3 chương trình, thêm bimodal và BTFN ở P3.
//   P1: sw/imem.hex          (2 vòng lặp lồng nhau, kỳ vọng $s0 = 12)
//   P2: sw/imem_loaduse.hex  (lw ngay trước beq -> load-use stall, kỳ vọng $s0 = 10)
//   P3: sw/imem_long.hex     (2 vòng lặp 10 x 8, kỳ vọng $s0 = 160)
// Chạy từ thư mục gốc repo:
//   iverilog -g2012 -y rtl -s tb_mips_bp -o sim/mips_sim.vvp tb/tb_mips_bp.v
//   vvp sim/mips_sim.vvp
module tb_mips_bp;
    reg clk;
    reg rst_n;
    integer errors = 0;
`ifdef GHR_SPEC
    localparam SPEC = 1;              // python scripts/test.py --spec
`else
    localparam SPEC = 0;
`endif
    localparam P1_BP_FLUSHES = SPEC ? 12 : 14;
    localparam P3_BP_FLUSHES = SPEC ? 23 : 26;

    wire        h1b, h1p, h2b, h2p, h3b, h3p, h3m;
    wire [31:0] s1b, s1p, s2b, s2p, s3b, s3p, s3m;
    wire [31:0] c1b, b1b, f1b, k1b, n1b,  c1p, b1p, f1p, k1p, n1p;
    wire [31:0] c2b, b2b, f2b, k2b, n2b,  c2p, b2p, f2p, k2p, n2p;
    wire [31:0] c3b, b3b, f3b, k3b, n3b,  c3p, b3p, f3p, k3p, n3p;
    wire [31:0] c3m, b3m, f3m, k3m, n3m;  // P3 với bimodal (USE_GSHARE = 0)
    wire        halt_btfn;
    wire [31:0] s0_btfn, branches_btfn, flushes_btfn;

    mips_pipeline_bp #(.ENABLE_BP(0), .IMEM_FILE("sw/imem.hex"), .GHR_SPEC(SPEC)) u_p1_base (
        .clk(clk), .rst_n(rst_n), .halt(h1b), .reg_s0_out(s1b),
        .total_cycles(c1b), .total_branches(b1b), .total_flushes(f1b), .correct_preds(k1b),
        .total_instrs(n1b));
    mips_pipeline_bp #(.ENABLE_BP(1), .IMEM_FILE("sw/imem.hex"), .GHR_SPEC(SPEC)) u_p1_bp (
        .clk(clk), .rst_n(rst_n), .halt(h1p), .reg_s0_out(s1p),
        .total_cycles(c1p), .total_branches(b1p), .total_flushes(f1p), .correct_preds(k1p),
        .total_instrs(n1p));
    mips_pipeline_bp #(.ENABLE_BP(0), .IMEM_FILE("sw/imem_loaduse.hex"), .GHR_SPEC(SPEC)) u_p2_base (
        .clk(clk), .rst_n(rst_n), .halt(h2b), .reg_s0_out(s2b),
        .total_cycles(c2b), .total_branches(b2b), .total_flushes(f2b), .correct_preds(k2b),
        .total_instrs(n2b));
    mips_pipeline_bp #(.ENABLE_BP(1), .IMEM_FILE("sw/imem_loaduse.hex"), .GHR_SPEC(SPEC)) u_p2_bp (
        .clk(clk), .rst_n(rst_n), .halt(h2p), .reg_s0_out(s2p),
        .total_cycles(c2p), .total_branches(b2p), .total_flushes(f2p), .correct_preds(k2p),
        .total_instrs(n2p));

    // P3: vòng lặp dài 10 x 8 để bộ dự đoán kịp học; thêm bản bimodal để so với Gshare.
    mips_pipeline_bp #(.ENABLE_BP(0), .IMEM_FILE("sw/imem_long.hex"), .GHR_SPEC(SPEC)) u_p3_base (
        .clk(clk), .rst_n(rst_n), .halt(h3b), .reg_s0_out(s3b),
        .total_cycles(c3b), .total_branches(b3b), .total_flushes(f3b), .correct_preds(k3b),
        .total_instrs(n3b));
    mips_pipeline_bp #(.ENABLE_BP(1), .IMEM_FILE("sw/imem_long.hex"), .GHR_SPEC(SPEC)) u_p3_bp (
        .clk(clk), .rst_n(rst_n), .halt(h3p), .reg_s0_out(s3p),
        .total_cycles(c3p), .total_branches(b3p), .total_flushes(f3p), .correct_preds(k3p),
        .total_instrs(n3p));
    mips_pipeline_bp #(.ENABLE_BP(1), .IMEM_FILE("sw/imem_long.hex"), .GHR_SPEC(SPEC),
                       .USE_GSHARE(0)) u_p3_bimodal (
        .clk(clk), .rst_n(rst_n), .halt(h3m), .reg_s0_out(s3m),
        .total_cycles(c3m), .total_branches(b3m), .total_flushes(f3m), .correct_preds(k3m),
        .total_instrs(n3m));
    mips_pipeline_bp #(.ENABLE_BP(2), .IMEM_FILE("sw/imem_long.hex")) u_p3_btfn (
        .clk(clk), .rst_n(rst_n), .halt(halt_btfn), .reg_s0_out(s0_btfn),
        .total_branches(branches_btfn), .total_flushes(flushes_btfn));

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
            u_p2_bp.ex_pht_idx !== issued_index) begin
            $display("FAIL @%0t: nhanh PC=%h dung ex_index=%0d, ky vong %0d (lech do stall)",
                     $time, u_p2_bp.ex_pc, u_p2_bp.ex_pht_idx,
                     issued_index);
            errors = errors + 1;
        end
    end

    initial begin
        #50000;
        $display("TIMEOUT: chuong trinh chua chay xong sau 50000ns!");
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
        input [31:0] cb, cp, bb, bp, kb, kp, fb, fp, nb, np;
        begin
            $display("%0s", name);
            $display("  Tong chu ky (Cycles)| %10d | %12d", cb, cp);
            $display("  So lenh hoan tat    | %10d | %12d", nb, np);
            $display("  CPI                 | %10.3f | %12.3f", 1.0 * cb / nb, 1.0 * cp / np);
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

        wait(h1b && h1p && h2b && h2p && h3b && h3p && h3m && halt_btfn);
        #20;

        $display("==========================================================");
        $display("      KET QUA SO SANH HIEU NANG MIPS PIPELINE (GSHARE+BTB) ");
        $display("==========================================================");
        $display("Thong so              | MIPS Co so | Gshare + BTB");
        $display("----------------------------------------------------------");
        print_row("P1: test_program", c1b, c1p, b1b, b1p, k1b, k1p, f1b, f1p, n1b, n1p);
        $display("----------------------------------------------------------");
        print_row("P2: test_loaduse", c2b, c2p, b2b, b2p, k2b, k2p, f2b, f2p, n2b, n2p);
        $display("  So nhip load-use stall (Gshare+BTB) = %0d", stalls_p2);
        $display("----------------------------------------------------------");
        print_row("P3: test_long", c3b, c3p, b3b, b3p, k3b, k3p, f3b, f3p, n3b, n3p);
        $display("  Bimodal (khong XOR GHR): %0d chu ky, doan dung %0d/%0d, CPI %0.3f",
                 c3m, k3m, b3m, 1.0 * c3m / n3m);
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
        check(n1b == 69 && n1p == 69 && n2b == 38 && n2p == 38, "P1/P2: so lenh hoan tat");
        check(s3b == 160 && s3p == 160 && s3m == 160 && s0_btfn == 160, "P3: $s0 = 160 (ca bon cau hinh)");
        check(b3b == 170 && b3p == 170 && n3b == 396 && n3p == 396, "P3: 170 nhanh, 396 lenh");
        check(f3b == 119 && f3p == P3_BP_FLUSHES && f3m == 93, "P3: flush cua ANT, Gshare, bimodal");
        // BTFN sai ở 40 lần beq nhảy tới và ở lần thoát của 10 vòng trong, 1 vòng ngoài.
        check(branches_btfn == 170 && flushes_btfn == 40 + 10 + 1, "P3: BTFN doan sai 51/170 nhanh");
        check(c3b == 396 + 3 + 2*f3b && c3p == 396 + 3 + 2*f3p, "P3: chu ky theo so lenh va flush");
        if (errors) $fatal(1, "CO %0d LOI", errors);
        $display("ALL PASS");
        $finish;
    end
endmodule
