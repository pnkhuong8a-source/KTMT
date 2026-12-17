`timescale 1ns/1ps
`default_nettype none
// Chạy cùng một chương trình (sim/rand.hex) trên 5 cấu hình CPU, rồi ghi
// toàn bộ thanh ghi, bộ nhớ dữ liệu và bộ đếm ra sim/rand_out.txt.
// File này KHÔNG bắt đầu bằng tb_ nên scripts/test.py không tự chạy nó.
// Dùng qua: python scripts/random_test.py
module rand_compare;
    parameter HIST_LEN = 6;   // đổi bằng: iverilog -Prand_compare.HIST_LEN=2
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    wire [4:0]  h;
    wire [31:0] cyc [0:4], br [0:4], fl [0:4], ins [0:4], ub [0:4], uf [0:4];
    integer stalls [0:4];
    integer fd, c, r;

`define CPU(I, BP, SPEC, GS) \
    mips_pipeline_bp #(.ENABLE_BP(BP), .IMEM_FILE("sim/rand.hex"), .GHR_SPEC(SPEC), .USE_GSHARE(GS), .HIST_LEN(HIST_LEN)) u``I ( \
        .clk(clk), .rst_n(rst_n), .halt(h[I]), .reg_s0_out(), \
        .total_cycles(cyc[I]), .total_branches(br[I]), .total_flushes(fl[I]), \
        .correct_preds(), .total_instrs(ins[I]), .total_uncond(ub[I]), .uncond_flushes(uf[I])); \
    initial stalls[I] = 0; \
    always @(posedge clk) if (rst_n && !h[I] && u``I.stall_if) stalls[I] = stalls[I] + 1;

    `CPU(0, 0, 0, 1)   // ANT
    `CPU(1, 1, 0, 1)   // Gshare
    `CPU(2, 1, 1, 1)   // Gshare + GHR suy đoán
    `CPU(3, 1, 0, 0)   // Bimodal
    `CPU(4, 2, 0, 1)   // BTFN tĩnh (ENABLE_BP = 2)

    task dump;
        input integer i;
        begin
            $fdisplay(fd, "cfg %0d %0d %0d %0d %0d %0d %0d %0d", i, cyc[i], ins[i], br[i], fl[i], stalls[i], ub[i], uf[i]);
            for (r = 0; r < 32; r = r + 1)
                case (i)
                    0: $fdisplay(fd, "reg %0d %h", r, u0.regs[r]);
                    1: $fdisplay(fd, "reg %0d %h", r, u1.regs[r]);
                    2: $fdisplay(fd, "reg %0d %h", r, u2.regs[r]);
                    3: $fdisplay(fd, "reg %0d %h", r, u3.regs[r]);
                    4: $fdisplay(fd, "reg %0d %h", r, u4.regs[r]);
                endcase
            for (r = 0; r < 64; r = r + 1)
                case (i)
                    0: $fdisplay(fd, "mem %0d %h", r, u0.dmem[r]);
                    1: $fdisplay(fd, "mem %0d %h", r, u1.dmem[r]);
                    2: $fdisplay(fd, "mem %0d %h", r, u2.dmem[r]);
                    3: $fdisplay(fd, "mem %0d %h", r, u3.dmem[r]);
                    4: $fdisplay(fd, "mem %0d %h", r, u4.dmem[r]);
                endcase
        end
    endtask

    initial begin
        @(negedge clk) rst_n = 1;
        wait (&h);
        repeat (2) @(negedge clk);
        fd = $fopen("sim/rand_out.txt", "w");
        for (c = 0; c < 5; c = c + 1) dump(c);
        $fclose(fd);
        $finish;
    end
    initial begin
        #200000;
        fd = $fopen("sim/rand_out.txt", "w");
        $fdisplay(fd, "timeout %b", h);
        $fclose(fd);
        $finish;
    end
endmodule
`default_nettype wire
