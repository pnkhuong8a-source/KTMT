`timescale 1ns/1ps
`default_nettype none

module perf_counter (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        halt,             // 1 khi chương trình chạy xong (gặp lệnh kết thúc)
    input  wire        ex_is_branch,     // 1 khi có lệnh beq/bne tại tầng EX
    input  wire        ex_is_uncond,     // 1 khi nhánh ở EX là nhảy vô điều kiện (beq $zero, $zero)
    input  wire        retire,           // 1 khi một lệnh thật đi vào tầng WB
    input  wire        mispredict_flush, // Tín hiệu báo đoán sai từ bp_top

    output reg  [31:0] total_cycles,     // Tổng số chu kỳ xung nhịp thực thi
    output reg  [31:0] total_branches,   // Tổng số lệnh nhánh đã thực thi
    output reg  [31:0] total_flushes,    // Tổng số lần đoán sai phải xóa đường ống
    output wire [31:0] correct_preds,    // Số lần dự đoán đúng
    output reg  [31:0] total_instrs,     // Số lệnh hoàn tất, CPI = total_cycles / total_instrs
    output reg  [31:0] total_uncond,     // Số nhảy vô điều kiện (đã tính trong total_branches)
    output reg  [31:0] uncond_flushes    // Số lần đoán sai trên nhảy vô điều kiện (đã tính trong total_flushes)
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            total_cycles   <= 32'd0;
            total_branches <= 32'd0;
            total_flushes  <= 32'd0;
            total_instrs   <= 32'd0;
            total_uncond   <= 32'd0;
            uncond_flushes <= 32'd0;
        end else if (!halt) begin
            total_cycles <= total_cycles + 32'd1;
            if (retire)
                total_instrs <= total_instrs + 32'd1;
            // Lệnh nhánh ở EX không bao giờ bị stall (stall chỉ giữ IF/ID),
            // nên mỗi nhánh chỉ có mặt ở EX đúng một chu kỳ.
            if (ex_is_branch) begin
                total_branches <= total_branches + 32'd1;
                if (mispredict_flush)
                    total_flushes <= total_flushes + 32'd1;
                if (ex_is_uncond) begin
                    total_uncond <= total_uncond + 32'd1;
                    if (mispredict_flush)
                        uncond_flushes <= uncond_flushes + 32'd1;
                end
            end
        end
    end

    assign correct_preds = total_branches - total_flushes;

endmodule
`default_nettype wire
