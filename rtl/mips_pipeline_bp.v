`timescale 1ns/1ps
`default_nettype none

module mips_pipeline_bp #(
    parameter ENABLE_BP = 1,            // 1: Gshare + BTB | 0: Always Not Taken | 2: tĩnh BTFN
    parameter IMEM_FILE = "sw/imem.hex", // Đường dẫn tính từ thư mục gốc repo (nơi chạy vvp)
    parameter GHR_SPEC   = 0,           // 1: GHR suy đoán tại IF + rollback khi flush
    parameter USE_GSHARE = 1,           // 1: Gshare | 0: bimodal (để so sánh)
    parameter HIST_LEN   = 6            // Số bit lịch sử Gshare (1..6)
)(
    input  wire        clk,
    input  wire        rst_n,
    output wire        halt,            // 1 khi lệnh syscall tới tầng WB
    output wire [31:0] reg_s0_out,      // Xuất thanh ghi $s0 để kiểm tra kết quả
    output wire [31:0] total_cycles,
    output wire [31:0] total_branches,
    output wire [31:0] total_flushes,
    output wire [31:0] correct_preds,
    output wire [31:0] total_instrs,    // Số lệnh hoàn tất (tới WB), dùng để tính CPI
    output wire [31:0] total_uncond,    // Số nhảy vô điều kiện (beq $zero, $zero) trong total_branches
    output wire [31:0] uncond_flushes   // Số lần đoán sai trên các nhảy vô điều kiện đó
);

    // ================= 1. TẦNG IF (INSTRUCTION FETCH) =================
    reg  [31:0] if_pc;
    wire [31:0] pc_plus_4 = if_pc + 32'd4;
    wire [31:0] next_pc;

    wire        bp_pred_taken;
    wire [31:0] bp_pred_target;
    wire [5:0]  bp_lookup_index;        // Chỉ số PHT tính tại IF

    wire        mispredict_flush;
    wire [31:0] recover_pc;
    wire        stall_if, stall_id, flush_id_ex;
    wire        draining_halt;
    wire        fetch_enable = !stall_if && !draining_halt;

    // Bộ nhớ lệnh (64 từ 32-bit)
    // Khởi tạo toàn bộ về 0 (nop) để vùng sau chương trình không chứa X.
    reg [31:0] imem [0:63];
    integer k;
    initial begin
        for (k = 0; k < 64; k = k + 1) imem[k] = 32'd0;
        $readmemh(IMEM_FILE, imem);
    end
    wire [31:0] if_instr = imem[if_pc[7:2]];

    // ENABLE_BP = 2: dự đoán tĩnh BTFN (Backward Taken, Forward Not taken).
    // Giải mã sơ bộ tại IF: nhánh nhảy lùi (offset âm) thì đoán Taken.
    wire        if_is_branch   = (if_instr[31:26] == 6'b000100) || (if_instr[31:26] == 6'b000101);
    wire        btfn_taken     = if_is_branch && if_instr[15];
    wire [31:0] btfn_target    = pc_plus_4 + {{14{if_instr[15]}}, if_instr[15:0], 2'b00};
    wire        pred_taken     = (ENABLE_BP == 1) ? bp_pred_taken  :
                                 (ENABLE_BP == 2) ? btfn_taken     : 1'b0;
    wire [31:0] pred_target_pc = (ENABLE_BP == 1) ? bp_pred_target :
                                 (ENABLE_BP == 2) ? btfn_target    : 32'd0;

    assign next_pc = mispredict_flush ? recover_pc :
                     pred_taken       ? pred_target_pc :
                                        pc_plus_4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            if_pc <= 32'd0;
        else if (mispredict_flush || fetch_enable)
            if_pc <= next_pc;
    end

    // ================= THANH GHI ỐNG DẪN IF/ID =================
    reg [31:0] id_pc, id_instr, id_pred_target;
    reg        id_pred_taken;
    reg        id_valid;                // 1: lệnh thật, 0: bubble do reset/flush

    reg [5:0]  id_pht_idx;              // Chỉ số PHT đi cùng lệnh, dùng khi nhánh tới EX

    // rst_n: reset bất đồng bộ. mispredict_flush: xóa đồng bộ tại cạnh lên clk.
    // Khi flush chỉ xóa phần điều khiển (id_instr giải mã ra bit điều khiển, id_pred_taken, id_valid).
    // id_pc, id_pred_target là dữ liệu, không cần xóa vì lệnh đã thành nop.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            id_pc          <= 32'd0;
            id_instr       <= 32'd0;
            id_pred_taken  <= 1'b0;
            id_pred_target <= 32'd0;
            id_valid       <= 1'b0;
        end else if (mispredict_flush || draining_halt) begin
            id_valid       <= 1'b0;
            id_instr       <= 32'd0;
            id_pred_taken  <= 1'b0;
        end else if (!stall_id) begin
            id_pc          <= if_pc;
            id_instr       <= if_instr;
            id_pred_taken  <= pred_taken;
            id_pred_target <= pred_target_pc;
            id_valid       <= 1'b1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            id_pht_idx <= 6'd0;
        else if (!stall_id)
            id_pht_idx <= bp_lookup_index;
    end

    // ================= 2. TẦNG ID (INSTRUCTION DECODE) =================
    wire [5:0]  id_op      = id_instr[31:26];
    wire [4:0]  id_rs      = id_instr[25:21];
    wire [4:0]  id_rt      = id_instr[20:16];
    wire [4:0]  id_rd      = id_instr[15:11];
    wire [5:0]  id_funct   = id_instr[5:0];
    wire [31:0] id_imm_ext = (id_op == 6'b001100)
                           ? {16'd0, id_instr[15:0]}
                           : {{16{id_instr[15]}}, id_instr[15:0]};

    reg        id_reg_write, id_mem_to_reg, id_mem_write, id_mem_read;
    reg        id_alu_src, id_reg_dst, id_beq, id_bne;
    reg [2:0]  id_alu_ctrl;

    // syscall (0x0000000C) dùng làm lệnh kết thúc chương trình.
    wire id_halt = (id_instr == 32'h0000000c);

    always @(*) begin
        id_reg_write = 0; id_mem_to_reg = 0; id_mem_write = 0; id_mem_read = 0;
        id_alu_src = 0; id_reg_dst = 0; id_beq = 0; id_bne = 0; id_alu_ctrl = 3'b010;
        case (id_op)
            6'b000000: begin // R-type
                id_reg_write = 1; id_reg_dst = 1;
                case (id_funct)
                    6'b100000: id_alu_ctrl = 3'b010; // add
                    6'b100010: id_alu_ctrl = 3'b110; // sub
                    6'b100100: id_alu_ctrl = 3'b000; // and
                    6'b100101: id_alu_ctrl = 3'b001; // or
                    6'b101010: id_alu_ctrl = 3'b111; // slt
                    default:   id_reg_write = 0;     // nop, syscall, funct ngoài tập lệnh
                endcase
            end
            6'b001000: begin // addi
                id_reg_write = 1; id_alu_src = 1; id_alu_ctrl = 3'b010;
            end
            6'b001100: begin // andi
                id_reg_write = 1; id_alu_src = 1; id_alu_ctrl = 3'b000;
            end
            6'b100011: begin // lw
                id_reg_write = 1; id_mem_to_reg = 1; id_mem_read = 1;
                id_alu_src = 1; id_alu_ctrl = 3'b010;
            end
            6'b101011: begin // sw
                id_mem_write = 1; id_alu_src = 1; id_alu_ctrl = 3'b010;
            end
            6'b000100: begin // beq
                id_beq = 1; id_alu_ctrl = 3'b110;
            end
            6'b000101: begin // bne
                id_bne = 1; id_alu_ctrl = 3'b110;
            end
        endcase
    end

    // Tập thanh ghi 32 x 32-bit
    reg  [31:0] regs [0:31];
    integer i;
    wire        wb_reg_write;
    wire [4:0]  wb_write_reg;
    wire [31:0] wb_write_data;

    // Không reset tập thanh ghi (giống bộ nhớ, để công cụ tổng hợp dùng LUTRAM).
    // Giá trị ban đầu 0 chỉ có trên FPGA (bitstream) và khi mô phỏng.
    initial for (i = 0; i < 32; i = i + 1) regs[i] = 32'd0;
    always @(posedge clk) begin
        if (wb_reg_write && (wb_write_reg != 5'd0) && !halt)
            regs[wb_write_reg] <= wb_write_data;
    end

    wire [31:0] id_rd1 = (id_rs == 5'd0) ? 32'd0 :
                         (wb_reg_write && wb_write_reg == id_rs) ? wb_write_data : regs[id_rs];
    wire [31:0] id_rd2 = (id_rt == 5'd0) ? 32'd0 :
                         (wb_reg_write && wb_write_reg == id_rt) ? wb_write_data : regs[id_rt];
    assign reg_s0_out  = regs[16]; // Thanh ghi $s0

    // ================= THANH GHI ỐNG DẪN ID/EX =================
    reg [31:0] ex_pc, ex_rd1, ex_rd2, ex_imm_ext, ex_pred_target;
    reg [4:0]  ex_rs, ex_rt, ex_rd;
    reg        ex_reg_write, ex_mem_to_reg, ex_mem_write, ex_mem_read;
    reg        ex_alu_src, ex_reg_dst, ex_beq, ex_bne, ex_pred_taken, ex_halt;
    reg        ex_valid;
    reg [2:0]  ex_alu_ctrl;
    reg [5:0]  ex_pht_idx;

    // Chỉ R-type được hỗ trợ, store và nhánh đọc rt. Các lệnh tức thời và load ghi rt.
    wire id_reads_rt = (id_reg_write && id_reg_dst) || id_mem_write || id_beq || id_bne;
    wire id_reads_rs = id_reg_write || id_reads_rt;
    assign stall_if    = ex_mem_read && (ex_rt != 5'd0) &&
                         ((id_reads_rs && (ex_rt == id_rs)) || (id_reads_rt && (ex_rt == id_rt)));
    assign stall_id    = stall_if;
    assign flush_id_ex = stall_if;

    // rst_n: reset bất đồng bộ. Flush/bubble (đoán sai hoặc load-use): xóa đồng bộ
    // chỉ các bit điều khiển và valid. Thanh ghi dữ liệu (ex_pc, ex_rd1, ex_imm_ext, ...) giữ nguyên
    // vì bubble không ghi thanh ghi, không ghi bộ nhớ và không phải nhánh.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_pc <= 0; ex_rd1 <= 0; ex_rd2 <= 0; ex_imm_ext <= 0;
            ex_rs <= 0; ex_rt <= 0; ex_rd <= 0;
            ex_reg_write <= 0; ex_mem_to_reg <= 0; ex_mem_write <= 0; ex_mem_read <= 0;
            ex_alu_src <= 0; ex_reg_dst <= 0; ex_beq <= 0; ex_bne <= 0;
            ex_alu_ctrl <= 0; ex_pred_taken <= 0; ex_pred_target <= 0; ex_halt <= 0;
            ex_valid <= 0;
        end else if (mispredict_flush || flush_id_ex) begin
            ex_reg_write <= 0; ex_mem_to_reg <= 0; ex_mem_write <= 0; ex_mem_read <= 0;
            ex_beq <= 0; ex_bne <= 0; ex_pred_taken <= 0; ex_halt <= 0;
            ex_valid <= 0;
        end else if (!halt) begin
            ex_pc <= id_pc; ex_rd1 <= id_rd1; ex_rd2 <= id_rd2; ex_imm_ext <= id_imm_ext;
            ex_rs <= id_rs; ex_rt <= id_rt; ex_rd <= id_rd;
            ex_reg_write <= id_reg_write; ex_mem_to_reg <= id_mem_to_reg;
            ex_mem_write <= id_mem_write; ex_mem_read <= id_mem_read;
            ex_alu_src <= id_alu_src; ex_reg_dst <= id_reg_dst;
            ex_beq <= id_beq; ex_bne <= id_bne; ex_alu_ctrl <= id_alu_ctrl;
            ex_pred_taken <= id_pred_taken; ex_pred_target <= id_pred_target;
            ex_halt <= id_halt;
            ex_valid <= id_valid;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            ex_pht_idx <= 6'd0;
        else if (!halt)
            ex_pht_idx <= id_pht_idx;  // Bubble mang chỉ số bất kỳ nhưng không cập nhật PHT
    end

    // ================= 3. TẦNG EX (EXECUTE & BRANCH RESOLUTION) =================
    // mem_pc, wb_pc chỉ dùng để quan sát trên GTKWave (lệnh nào đang ở MEM/WB), không ảnh hưởng logic.
    reg  [31:0] mem_alu_out, mem_write_data, mem_pc;
    reg  [4:0]  mem_write_reg;
    reg         mem_reg_write, mem_mem_to_reg, mem_mem_write, mem_halt;
    reg         mem_valid;

    // Cho syscall và các lệnh cũ hơn đi tới WB. Nếu syscall nằm sai đường,
    // nhánh ở EX vẫn phục hồi PC và xóa syscall khỏi ID tại cùng cạnh xung.
    assign draining_halt = id_halt || ex_halt || mem_halt || halt;

    wire [1:0] fwd_a = (mem_reg_write && (mem_write_reg != 0) && (mem_write_reg == ex_rs)) ? 2'b10 :
                       (wb_reg_write  && (wb_write_reg  != 0) && (wb_write_reg  == ex_rs)) ? 2'b01 : 2'b00;
    wire [1:0] fwd_b = (mem_reg_write && (mem_write_reg != 0) && (mem_write_reg == ex_rt)) ? 2'b10 :
                       (wb_reg_write  && (wb_write_reg  != 0) && (wb_write_reg  == ex_rt)) ? 2'b01 : 2'b00;

    wire [31:0] alu_in_a  = (fwd_a == 2'b10) ? mem_alu_out :
                            (fwd_a == 2'b01) ? wb_write_data : ex_rd1;
    wire [31:0] reg_b_val = (fwd_b == 2'b10) ? mem_alu_out :
                            (fwd_b == 2'b01) ? wb_write_data : ex_rd2;
    wire [31:0] alu_in_b  = ex_alu_src ? ex_imm_ext : reg_b_val;

    reg [31:0] ex_alu_out;
    always @(*) begin
        case (ex_alu_ctrl)
            3'b000: ex_alu_out = alu_in_a & alu_in_b;
            3'b001: ex_alu_out = alu_in_a | alu_in_b;
            3'b010: ex_alu_out = alu_in_a + alu_in_b;
            3'b110: ex_alu_out = alu_in_a - alu_in_b;
            3'b111: ex_alu_out = ($signed(alu_in_a) < $signed(alu_in_b)) ? 32'd1 : 32'd0;
            default: ex_alu_out = 32'd0;
        endcase
    end

    wire        ex_alu_zero      = (ex_alu_out == 32'd0);
    wire        ex_is_branch     = ex_beq | ex_bne;
    // beq $zero, $zero (lệnh b của MARS) luôn nhảy: đếm riêng để tách khỏi nhánh có điều kiện.
    wire        ex_is_uncond     = ex_beq && (ex_rs == 5'd0) && (ex_rt == 5'd0);
    wire        ex_actual_taken  = (ex_beq & ex_alu_zero) | (ex_bne & ~ex_alu_zero);
    wire [31:0] ex_actual_target = (ex_pc + 32'd4) + (ex_imm_ext << 2);
    wire [4:0]  ex_write_reg     = ex_reg_dst ? ex_rd : ex_rt;

    // Kết nối khối Branch Predictor (bp_top của Thành viên 2, ghép GHR, PHT, BTB của Thành viên 3, 5, 4)
    bp_top #(.GHR_SPEC(GHR_SPEC), .USE_GSHARE(USE_GSHARE), .HIST_LEN(HIST_LEN)) u_bp_top (
        .clk              (clk),
        .rst_n            (rst_n),
        .if_pc            (if_pc),
        .if_branch_accepted(if_is_branch && fetch_enable && !mispredict_flush),
        .if_pred_taken    (pred_taken),
        .pred_taken       (bp_pred_taken),
        .pred_target_pc   (bp_pred_target),
        .lookup_index     (bp_lookup_index),
        .ex_index         (ex_pht_idx),
        .ex_is_branch     (ex_is_branch),
        .ex_pc            (ex_pc),
        .ex_actual_taken  (ex_actual_taken),
        .ex_actual_target (ex_actual_target),
        .ex_pred_taken    (ex_pred_taken),
        .ex_pred_target   (ex_pred_target),
        .mispredict_flush (mispredict_flush),
        .recover_pc       (recover_pc)
    );

    // ================= 4. TẦNG MEM & 5. TẦNG WB =================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_pc <= 0; mem_alu_out <= 0; mem_write_data <= 0; mem_write_reg <= 0;
            mem_reg_write <= 0; mem_mem_to_reg <= 0; mem_mem_write <= 0; mem_halt <= 0;
            mem_valid <= 0;
        end else if (!halt) begin
            mem_halt <= ex_halt;
            mem_valid <= ex_valid;
            mem_pc <= ex_pc; mem_alu_out <= ex_alu_out; mem_write_data <= reg_b_val;
            mem_write_reg <= ex_write_reg; mem_reg_write <= ex_reg_write;
            mem_mem_to_reg <= ex_mem_to_reg; mem_mem_write <= ex_mem_write;
        end
    end

    reg [31:0] dmem [0:63];
    integer m;
    initial for (m = 0; m < 64; m = m + 1) dmem[m] = 32'd0; // Tránh đọc ra X khi lw trước sw
    always @(posedge clk) begin
        if (mem_mem_write && !halt)
            dmem[mem_alu_out[7:2]] <= mem_write_data;
    end
    wire [31:0] mem_read_data = dmem[mem_alu_out[7:2]];

    reg [31:0] wb_pc, wb_alu_out, wb_read_data;
    reg [4:0]  wb_write_reg_r;
    reg        wb_reg_write_r, wb_mem_to_reg, wb_halt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_pc <= 0; wb_alu_out <= 0; wb_read_data <= 0;
            wb_write_reg_r <= 0; wb_reg_write_r <= 0; wb_mem_to_reg <= 0; wb_halt <= 0;
        end else if (!halt) begin
            wb_halt <= mem_halt;
            wb_pc <= mem_pc; wb_alu_out <= mem_alu_out; wb_read_data <= mem_read_data;
            wb_write_reg_r <= mem_write_reg; wb_reg_write_r <= mem_reg_write;
            wb_mem_to_reg <= mem_mem_to_reg;
        end
    end

    assign wb_reg_write  = wb_reg_write_r;
    assign wb_write_reg  = wb_write_reg_r;
    assign wb_write_data = wb_mem_to_reg ? wb_read_data : wb_alu_out;

    // Dừng khi syscall tới WB: mọi lệnh trước nó đã ghi xong, không phụ thuộc
    // độ dài chương trình (trước đây khóa cứng wb_pc == 0x30).
    assign halt = wb_halt;

    // ================= BỘ ĐẾM HIỆU NĂNG PERF_COUNTER =================
    perf_counter u_perf_counter (
        .clk              (clk),
        .rst_n            (rst_n),
        .halt             (halt),
        .ex_is_branch     (ex_is_branch),
        .ex_is_uncond     (ex_is_uncond),
        .retire           (mem_valid),      // Lệnh thật đi từ MEM vào WB ở cạnh này
        .mispredict_flush (mispredict_flush),
        .total_cycles     (total_cycles),
        .total_branches   (total_branches),
        .total_flushes    (total_flushes),
        .correct_preds    (correct_preds),
        .total_instrs     (total_instrs),
        .total_uncond     (total_uncond),
        .uncond_flushes   (uncond_flushes)
    );

endmodule
`default_nettype wire
