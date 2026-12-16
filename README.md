# KTMT – MIPS Pipeline 5 tầng tích hợp bộ dự đoán rẽ nhánh động (Gshare + PHT 2-bit + BTB)

Bài tập lớn môn Kiến trúc máy tính (HUST). Thiết kế bằng Verilog, mô phỏng bằng Icarus Verilog, xem dạng sóng bằng GTKWave.

## 1. Cấu trúc thư mục

| Thư mục | Nội dung |
| :--- | :--- |
| `rtl/` | Mã thiết kế tổng hợp được: `mips_pipeline_bp.v`, `bp_top.v`, `bp_controller.v`, `ghr_gshare.v`, `pht_2bit.v`, `btb_cache.v`, `perf_counter.v` |
| `tb/`  | 5 testbench cho các khối và 2 testbench CPU. `tb_mips_bp.v` so sánh hiệu năng. `tb_pipeline_hazards.v` chạy chương trình hồi quy trong `tb/data/`. |
| `scripts/` | `test.py` biên dịch và chạy các testbench bằng Icarus Verilog |
| `sw/`  | Chương trình kiểm thử: `test_program.asm` ↔ `imem.hex`, `test_loaduse.asm` ↔ `imem_loaduse.hex` |
| `sim/` | Thư mục chứa file `.vvp`, `.vcd` sinh ra khi chạy (đã bỏ qua trong `.gitignore`) |
| `docs/`| Tài liệu phân công, ảnh dạng sóng |

## 2. Thông số vi kiến trúc

- **Pipeline 5 tầng** IF – ID – EX – MEM – WB. Lệnh hỗ trợ: `add, sub, and, or, slt, addi, andi, lw, sw, beq, bne, syscall`.
- `andi` mở rộng hằng 16 bit bằng số 0. Bộ giải mã bỏ qua các mã hàm R-type ngoài tập lệnh trên.
- Khi `syscall` (`0x0000000C`) tới ID, CPU ngừng nhận lệnh mới. Các lệnh cũ hơn hoàn tất và `halt` lên 1 khi `syscall` tới WB. Nếu nhánh ở EX phát hiện đoán sai, nó hủy cả `syscall` trên đường sai và CPU tiếp tục từ `recover_pc`.
- Chỉ số Gshare bằng `PC[7:2] XOR GHR`. GHR mặc định lưu 6 kết quả nhánh đã xác nhận tại EX. Tùy chọn `-DGHR_SPEC` dùng thêm lịch sử dự đoán. Mỗi nhánh được nhận từ IF vào ID dịch lịch sử một lần. Khi flush, GHR khôi phục từ lịch sử đã xác nhận và kết quả thực của nhánh ở EX.
- **PHT:** 64 mục, bộ đếm bão hòa 2 bit, reset về `01` (weakly not taken). Có bypass đọc–ghi cùng chu kỳ.
- **BTB:** ánh xạ trực tiếp 64 mục, chỉ số `PC[7:2]`, tag `PC[31:8]` (24 bit). Có bypass đọc–ghi cùng chu kỳ.
- **Quy tắc dự đoán:** `pred_taken = PHT dự đoán Taken AND BTB hit`. BTB miss thì đi tiếp `PC + 4`.
- **Phân giải nhánh tại EX:** đoán sai (sai hướng hoặc sai đích) thì flush 2 lệnh (IF/ID, ID/EX), nạp `recover_pc`. Phạt 2 chu kỳ.

## 3. Xử lý hazard

- **Forwarding** từ EX/MEM và MEM/WB về đầu vào ALU.
- Sau `lw`, CPU chờ 1 chu kỳ nếu lệnh ở ID đọc thanh ghi mà `lw` sắp ghi và thanh ghi đó khác `$zero`. Các lệnh R-type được hỗ trợ, `sw`, `beq` và `bne` đọc cả `rs` và `rt`. Các lệnh `addi`, `andi` và `lw` chỉ đọc `rs`.
  Khi stall, `bp_top` giữ nguyên `id_index` và chèn bubble vào `ex_index`, nên lệnh nhánh luôn huấn luyện đúng dòng PHT đã dùng lúc dự đoán.
- **Reset và flush tách biệt:** `rst_n` là reset bất đồng bộ; `mispredict_flush` và bubble là xóa đồng bộ (chỉ xét tại cạnh lên clk).

## 4. Kết quả mô phỏng (`tb/tb_mips_bp.v`, Icarus Verilog 13.0)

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

Với `-DGHR_SPEC`, Gshare chạy P1 trong 96 chu kỳ, đoán đúng 15/27 nhánh và flush 12 lần. P2 chạy trong 57 chu kỳ, đoán đúng 6/11 nhánh và flush 5 lần.

## 5. Chạy mô phỏng

Đưa `iverilog` và `vvp` vào `PATH`. Từ thư mục gốc repo, dùng Python 3 để chạy cả 7 testbench. Mỗi lệnh dưới đây chạy một chế độ GHR và trả mã lỗi nếu biên dịch hoặc kiểm tra thất bại.

```powershell
python scripts/test.py
python scripts/test.py --spec
```

Để chạy riêng bài so sánh hiệu năng và xem dạng sóng của lần chạy đó, dùng các lệnh sau.

```powershell
iverilog -g2012 -Wall -y rtl -s tb_mips_bp -o sim/mips_sim.vvp tb/tb_mips_bp.v
vvp sim/mips_sim.vvp
gtkwave sim/mips_bp_wave.vcd
```

Cảnh báo `$readmemh ... Not enough words` xuất hiện khi chương trình mẫu ngắn hơn 64 từ. Bộ nhớ lệnh đã khởi tạo các từ còn lại bằng `nop`.

## 6. Thay đổi chương trình kiểm thử

Sửa file `.asm` trong `sw/`, dịch sang mã máy (MARS: *File → Dump Memory*, dạng *Hexadecimal Text*, đoạn `.text`) và ghi đè file `.hex` tương ứng. Kết thúc chương trình bằng `addi $v0, $zero, 10` + `syscall`.
