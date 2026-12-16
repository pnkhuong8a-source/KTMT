# KTMT – MIPS Pipeline 5 tầng tích hợp bộ dự đoán rẽ nhánh động (Gshare + PHT 2-bit + BTB)

Bài tập lớn môn Kiến trúc máy tính (HUST). Thiết kế bằng Verilog, mô phỏng bằng Icarus Verilog, xem dạng sóng bằng GTKWave.

## 1. Cấu trúc thư mục

| Thư mục | Nội dung |
| :--- | :--- |
| `rtl/` | Mã thiết kế tổng hợp được: `mips_pipeline_bp.v`, `bp_top.v`, `bp_controller.v`, `ghr_gshare.v`, `pht_2bit.v`, `btb_cache.v`, `perf_counter.v` |
| `tb/`  | Testbench: `tb_mips_bp.v` (tích hợp), `tb_bp_top.v`, `tb_pht_2bit.v`, `tb_btb_cache.v`, `tb_ghr_gshare.v`, `tb_perf_counter.v` |
| `sw/`  | Chương trình kiểm thử: `test_program.asm` ↔ `imem.hex`, `test_loaduse.asm` ↔ `imem_loaduse.hex` |
| `sim/` | Thư mục chứa file `.vvp`, `.vcd` sinh ra khi chạy (đã bỏ qua trong `.gitignore`) |
| `docs/`| Tài liệu phân công, ảnh dạng sóng |

## 2. Thông số vi kiến trúc

- **Pipeline 5 tầng** IF – ID – EX – MEM – WB. Lệnh hỗ trợ: `add, sub, and, or, slt, addi, andi, lw, sw, beq, bne, syscall`.
- **Kết thúc chương trình:** lệnh `syscall` (`0x0000000C`). CPU dừng (`halt = 1`) khi `syscall` tới tầng WB, nên không phụ thuộc độ dài chương trình.
- **GHR:** 6 bit, chỉ cập nhật bằng kết quả thực tại EX (non-speculative). Chỉ số Gshare = `PC[7:2] XOR GHR`.
- **PHT:** 64 mục, bộ đếm bão hòa 2 bit, reset về `01` (weakly not taken). Có bypass đọc–ghi cùng chu kỳ.
- **BTB:** ánh xạ trực tiếp 64 mục, chỉ số `PC[7:2]`, tag `PC[31:8]` (24 bit). Có bypass đọc–ghi cùng chu kỳ.
- **Quy tắc dự đoán:** `pred_taken = PHT dự đoán Taken AND BTB hit`. BTB miss thì đi tiếp `PC + 4`.
- **Phân giải nhánh tại EX:** đoán sai (sai hướng hoặc sai đích) thì flush 2 lệnh (IF/ID, ID/EX), nạp `recover_pc`. Phạt 2 chu kỳ.

## 3. Xử lý hazard

- **Forwarding** từ EX/MEM và MEM/WB về đầu vào ALU.
- **Load-use stall** 1 chu kỳ: `stall_if = ex_mem_read && (ex_rt != 0) && (ex_rt == id_rs || ex_rt == id_rt)`.
  Khi stall, `bp_top` giữ nguyên `id_index` và chèn bubble vào `ex_index`, nên lệnh nhánh luôn huấn luyện đúng dòng PHT đã dùng lúc dự đoán.
- **Reset và flush tách biệt:** `rst_n` là reset bất đồng bộ; `mispredict_flush` và bubble là xóa đồng bộ (chỉ xét tại cạnh lên clk).

## 4. Kết quả mô phỏng (`tb/tb_mips_bp.v`, Icarus Verilog 12)

| Thông số | P1 Cơ sở (ANT) | P1 Gshare + BTB | P2 Cơ sở (ANT) | P2 Gshare + BTB |
| :--- | ---: | ---: | ---: | ---: |
| Tổng chu kỳ (`total_cycles`) | 106 | 100 | 59 | 57 |
| Tổng số nhánh (`total_branches`) | 27 | 27 | 11 | 11 |
| Đoán đúng (`correct_preds`) | 10 | 13 | 5 | 6 |
| Số lần flush (`total_flushes`) | 17 | 14 | 6 | 5 |
| Tỷ lệ đoán đúng | 37,0 % | 48,1 % | 45,5 % | 54,5 % |
| `$s0` (kỳ vọng) | 12 | 12 | 10 | 10 |

P1 = `sw/test_program.asm` (2 vòng lặp lồng nhau). P2 = `sw/test_loaduse.asm` (`lw` ngay trước `beq`, 6 nhịp load-use stall).
ANT = Always Not Taken (`ENABLE_BP = 0`). Mỗi lần flush ít hơn tiết kiệm đúng 2 chu kỳ.

## 5. Chạy mô phỏng (PowerShell hoặc terminal, đứng ở thư mục gốc repo)

```powershell
# Tích hợp toàn CPU (in bảng kết quả và ALL PASS)
iverilog -o sim/mips_sim.vvp rtl/*.v tb/tb_mips_bp.v
vvp sim/mips_sim.vvp

# Từng khối
iverilog -o sim/pht.vvp rtl/pht_2bit.v tb/tb_pht_2bit.v;       vvp sim/pht.vvp
iverilog -o sim/btb.vvp rtl/btb_cache.v tb/tb_btb_cache.v;     vvp sim/btb.vvp
iverilog -o sim/ghr.vvp rtl/ghr_gshare.v tb/tb_ghr_gshare.v;   vvp sim/ghr.vvp
iverilog -o sim/pc.vvp  rtl/perf_counter.v tb/tb_perf_counter.v; vvp sim/pc.vvp
iverilog -o sim/bp.vvp  rtl/bp_top.v rtl/bp_controller.v rtl/ghr_gshare.v rtl/pht_2bit.v rtl/btb_cache.v tb/tb_bp_top.v; vvp sim/bp.vvp

# Xem dạng sóng
gtkwave sim/mips_bp_wave.vcd
```

Trên Windows, nếu `rtl/*.v` không được mở rộng, liệt kê đủ 7 file trong `rtl/`.
Cảnh báo `$readmemh ... Not enough words` là bình thường: chương trình ngắn hơn 64 từ, phần còn lại đã được khởi tạo bằng `nop`.

## 6. Thay đổi chương trình kiểm thử

Sửa file `.asm` trong `sw/`, dịch sang mã máy (MARS: *File → Dump Memory*, dạng *Hexadecimal Text*, đoạn `.text`) và ghi đè file `.hex` tương ứng. Kết thúc chương trình bằng `addi $v0, $zero, 10` + `syscall`.
