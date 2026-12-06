`timescale 1ns/1ps
`default_nettype none
// TV2 | Mạch tổ hợp tại EX. Tất cả dữ liệu phải thuộc CÙNG một lệnh.
// Không dùng dự đoán hiện tại ở IF vì IF đang đọc một lệnh khác.
module bp_controller (
    input  wire        ex_is_branch,     // Nhánh hợp lệ, đã loại reset và bubble
    input  wire [31:0] ex_pc,            // Địa chỉ của lệnh beq/bne
    input  wire        ex_actual_taken,  // Kết quả so sánh thanh ghi tại EX
    input  wire [31:0] ex_actual_target, // Đích thực nếu nhảy
    input  wire        ex_pred_taken,    // Hướng mà CPU đã chọn tại IF
    input  wire [31:0] ex_pred_target,   // Đích dự đoán đi kèm lệnh
    output wire        mispredict_flush, // Yêu cầu CPU hủy các lệnh trẻ hơn
    output wire [31:0] recover_pc        // CPU chỉ dùng khi flush = 1
);
    wire wrong_direction = ex_pred_taken ^ ex_actual_taken;
    // Khi cả hai đều không nhảy, sự khác nhau giữa hai địa chỉ đích vô nghĩa.
    wire wrong_target = ex_pred_taken && ex_actual_taken &&
                        (ex_pred_target != ex_actual_target);
    assign mispredict_flush = ex_is_branch && (wrong_direction || wrong_target);

    // Mỗi lệnh MIPS dài 4 byte. Phải cộng 4 vào PC ở EX, không phải PC ở IF.
    assign recover_pc = ex_actual_taken ? ex_actual_target : ex_pc + 32'd4;
endmodule
`default_nettype wire
