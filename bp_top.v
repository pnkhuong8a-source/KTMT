`timescale 1ns/1ps
`default_nettype none
// TV2 | Mặc định giữ nguyên 13 cổng mà mips_pipeline_bp.v đang dùng.
// Định nghĩa BP_STALL khi cả CPU và bp_top đã nối thêm stall_if (xem README).
module bp_top (
    input  wire        clk,
    input  wire        rst_n,           // Reset bất đồng bộ, tích cực thấp
    input  wire [31:0] if_pc,           // PC đang được đọc tại IF
`ifdef BP_STALL
    input  wire        stall_if,        // Giữ IF/ID và chèn bubble vào EX
`endif
    output wire        pred_taken,      // Chỉ nhảy khi có cả hướng và đích
    output wire [31:0] pred_target_pc,  // Chỉ có ý nghĩa khi pred_taken = 1
    input  wire        ex_is_branch,    // EX đang giải quyết beq/bne
    input  wire [31:0] ex_pc,
    input  wire        ex_actual_taken,
    input  wire [31:0] ex_actual_target,
    input  wire        ex_pred_taken,   // Do chính pipeline chuyển từ IF tới EX
    input  wire [31:0] ex_pred_target,
    output wire        mispredict_flush,
    output wire [31:0] recover_pc
);
    wire resolve = rst_n && ex_is_branch;
    wire [5:0] lookup_index;
    reg  [5:0] id_index, ex_index;
    wire pht_taken, btb_hit;
    wire [31:0] btb_target;

    // 1. Giao diện đề xuất cho TV3. Mô hình thử chỉ ghi lịch sử đã xác nhận.
    // Nếu TV3 dùng lịch sử suy đoán, cần thống nhất thêm giao diện rollback.
    ghr_gshare u_ghr (
        .clk(clk), .rst_n(rst_n), .if_pc(if_pc), .lookup_index(lookup_index),
        .update_en(resolve), .actual_taken(ex_actual_taken)
    );

    // 2. Chụp chỉ số Gshare ở IF rồi chuyển qua đúng hai thanh ghi như CPU.
    // Nhánh trước có thể đổi GHR khi nhánh sau đang ở ID. Tính lại chỉ số
    // bằng GHR mới tại EX sẽ làm cập nhật nhầm bộ đếm của nhánh sau.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || mispredict_flush) begin
            id_index <= 6'd0;
            ex_index <= 6'd0;
`ifdef BP_STALL
        end else if (stall_if) begin
            // id_index giữ nguyên. Bubble không được cập nhật PHT vì ex_is_branch=0.
            ex_index <= 6'd0;
`endif
        end else begin
            id_index <= lookup_index;
            ex_index <= id_index;
        end
    end

    // 3. Dùng đúng cổng PHT của TV5. Dù đoán sai vẫn phải học kết quả thực.
    // Tại cạnh flush, PHT nhận ex_index cũ trước khi thanh ghi bị xóa.
    pht_2bit u_pht (
        .clk(clk), .rst_n(rst_n), .lookup_index(lookup_index),
        .pred_taken(pht_taken), .update_en(resolve),
        .update_index(ex_index), .actual_taken(ex_actual_taken)
    );

    // 4. Giao diện đề xuất cho TV4. BTB chỉ ghi đích khi nhánh thực sự nhảy.
    btb_cache u_btb (
        .clk(clk), .rst_n(rst_n), .if_pc(if_pc), .hit(btb_hit),
        .target_pc(btb_target), .update_en(resolve && ex_actual_taken),
        .update_pc(ex_pc), .update_target(ex_actual_target)
    );

    // BTB miss: CPU đi tiếp PC+4 kể cả khi bộ đếm thiên về Taken.
    assign pred_taken = rst_n && pht_taken && btb_hit;
    assign pred_target_pc = (rst_n && btb_hit) ? btb_target : 32'd0;

    // 5. CPU ưu tiên recover_pc hơn dự đoán mới và tự xóa IF/ID, ID/EX.
    bp_controller u_ctrl (
        .ex_is_branch(resolve), .ex_pc(ex_pc),
        .ex_actual_taken(ex_actual_taken), .ex_actual_target(ex_actual_target),
        .ex_pred_taken(ex_pred_taken), .ex_pred_target(ex_pred_target),
        .mispredict_flush(mispredict_flush), .recover_pc(recover_pc)
    );
endmodule
`default_nettype wire
