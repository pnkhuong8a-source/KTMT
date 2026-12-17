`timescale 1ns/1ps
`default_nettype none

module bp_top #(
    parameter GHR_SPEC   = 0,           // 1: GHR suy đoán + rollback
    parameter USE_GSHARE = 1,           // 0: bimodal, để so sánh với Gshare
    parameter HIST_LEN   = 6            // Số bit lịch sử dùng trong phép XOR
)(
    input  wire        clk,
    input  wire        rst_n,           // Reset bất đồng bộ, tích cực thấp
    input  wire [31:0] if_pc,           // PC đang được đọc tại IF
    input  wire        if_branch_accepted, // IF chuyển beq/bne vào ID (chỉ dùng khi GHR_SPEC=1)
    input  wire        if_pred_taken,      // Hướng CPU thực sự chọn (kể cả ENABLE_BP=0)
    output wire        pred_taken,      // Chỉ nhảy khi có cả hướng và đích
    output wire [31:0] pred_target_pc,  // Chỉ có ý nghĩa khi pred_taken = 1
    output wire [5:0]  lookup_index,    // Chỉ số PHT tại IF, CPU chuyển nó qua IF/ID và ID/EX
    input  wire [5:0]  ex_index,        // Chỉ số PHT của nhánh đang ở EX (từ thanh ghi ID/EX của CPU)
    input  wire        ex_is_branch,    // EX đang giải quyết beq/bne
    input  wire [31:0] ex_pc,
    input  wire        ex_actual_taken,
    input  wire [31:0] ex_actual_target,
    input  wire        ex_pred_taken,   // Do chính pipeline chuyển từ IF tới EX
    input  wire [31:0] ex_pred_target,
    output wire        mispredict_flush,
    output wire [31:0] recover_pc
);
    wire resolve = ex_is_branch;      // ex_is_branch đã về 0 khi reset (thanh ghi ID/EX)
    wire pht_taken, btb_hit;
    wire [31:0] btb_target;

    // 1. Mặc định chỉ ghi lịch sử đã xác nhận. GHR_SPEC ghi thêm dự đoán tại IF.
    ghr_gshare #(.GHR_SPEC(GHR_SPEC), .USE_GSHARE(USE_GSHARE), .HIST_LEN(HIST_LEN)) u_ghr (
        .clk(clk), .rst_n(rst_n), .if_pc(if_pc), .lookup_index(lookup_index),
        .spec_en(if_branch_accepted), .spec_taken(if_pred_taken), .rollback(mispredict_flush),
        .update_en(resolve), .actual_taken(ex_actual_taken)
    );

    // 2. Chỉ số Gshare chụp ở IF được CPU chuyển qua thanh ghi IF/ID, ID/EX
    // (id_pht_idx, ex_pht_idx) cùng với lệnh, nên luôn khớp với stall và flush.
    // Nhánh trước có thể đổi GHR khi nhánh sau đang ở ID. Tính lại chỉ số
    // bằng GHR mới tại EX sẽ làm cập nhật nhầm bộ đếm của nhánh sau.

    // 3. Dù đoán sai vẫn phải học kết quả thực.
    // Tại cạnh flush, PHT vẫn học bằng ex_index của nhánh đang ở EX.
    pht_2bit u_pht (
        .clk(clk), .rst_n(rst_n), .lookup_index(lookup_index),
        .pred_taken(pht_taken), .update_en(resolve),
        .update_index(ex_index), .actual_taken(ex_actual_taken)
    );

    // 4. BTB chỉ ghi đích khi nhánh thực sự nhảy.
    btb_cache u_btb (
        .clk(clk), .rst_n(rst_n), .if_pc(if_pc), .hit(btb_hit),
        .target_pc(btb_target), .update_en(resolve && ex_actual_taken),
        .update_pc(ex_pc), .update_target(ex_actual_target)
    );

    // BTB miss: CPU đi tiếp PC+4 kể cả khi bộ đếm thiên về Taken.
    assign pred_taken = pht_taken && btb_hit;
    assign pred_target_pc = btb_hit ? btb_target : 32'd0;

    // 5. CPU ưu tiên recover_pc hơn dự đoán mới và tự xóa IF/ID, ID/EX.
    bp_controller u_ctrl (
        .ex_is_branch(resolve), .ex_pc(ex_pc),
        .ex_actual_taken(ex_actual_taken), .ex_actual_target(ex_actual_target),
        .ex_pred_taken(ex_pred_taken), .ex_pred_target(ex_pred_target),
        .mispredict_flush(mispredict_flush), .recover_pc(recover_pc)
    );
endmodule
`default_nettype wire
