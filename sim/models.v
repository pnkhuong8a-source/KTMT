`timescale 1ns/1ps
`default_nettype none
// CHỈ DÙNG MÔ PHỎNG. Bỏ file này khi biên dịch với hai module thật của TV3, TV4.
// Lịch sử chỉ đổi khi nhánh tới EX, nên lệnh sai đường chưa từng được ghi.
module ghr_gshare(input wire clk, rst_n, input wire [31:0] if_pc,
    output wire [5:0] lookup_index, input wire update_en, actual_taken);
    reg [5:0] history;
    assign lookup_index = if_pc[7:2] ^ history;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) history <= 0;
        else if (update_en) history <= {history[4:0], actual_taken};
endmodule

// BTB ánh xạ trực tiếp: 6 bit chọn dòng, 24 bit cao phân biệt PC trùng dòng.
module btb_cache(input wire clk, rst_n, input wire [31:0] if_pc,
    output wire hit, output wire [31:0] target_pc, input wire update_en,
    input wire [31:0] update_pc, update_target);
    reg [63:0] valid;
    reg [23:0] tags [0:63];
    reg [31:0] targets [0:63];
    wire [5:0] rd = if_pc[7:2], wr = update_pc[7:2];
    assign hit = valid[rd] && (tags[rd] == if_pc[31:8]);
    assign target_pc = hit ? targets[rd] : 32'd0;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) valid <= 0;
        else if (update_en) begin
            valid[wr] <= 1;
            tags[wr] <= update_pc[31:8];
            targets[wr] <= update_target;
        end
endmodule
`default_nettype wire
