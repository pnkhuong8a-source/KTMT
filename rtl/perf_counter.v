`timescale 1ns/1ps
`default_nettype none

module perf_counter (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        halt,             // 1 khi chương trình chạy xong (gặp lệnh kết thúc)
    input  wire        ex_is_branch,     // 1 khi có lệnh beq/bne tại tầng EX
    input  wire        stall_ex,         // 1 nếu tầng EX đang bị stall
    input  wire        mispredict_flush, // Tín hiệu báo đoán sai từ bp_top

    output reg  [31:0] total_cycles,     // Tổng số chu kỳ xung nhịp thực thi
    output reg  [31:0] total_branches,   // Tổng số lệnh nhánh đã thực thi
    output reg  [31:0] total_flushes,    // Tổng số lần đoán sai phải xóa đường ống
    output wire [31:0] correct_preds     // Số lần dự đoán đúng
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            total_cycles   <= 32'd0;
            total_branches <= 32'd0;
            total_flushes  <= 32'd0;
        end else if (!halt) begin
            total_cycles <= total_cycles + 32'd1;

            if (ex_is_branch && !stall_ex) begin
                total_branches <= total_branches + 32'd1;
                if (mispredict_flush)
                    total_flushes <= total_flushes + 32'd1;
            end
        end
    end

    assign correct_preds = total_branches - total_flushes;

endmodule
`default_nettype wire
