# KTMT – MIPS Pipeline 5 tầng tích hợp bộ dự đoán rẽ nhánh động (Gshare + PHT 2-bit + BTB)

Bài tập lớn môn Kiến trúc máy tính (HUST). Thiết kế bằng Verilog, mô phỏng bằng Icarus Verilog, xem dạng sóng bằng GTKWave.

## 1. Cấu trúc thư mục

| Thư mục | Nội dung |
| :--- | :--- |
| `rtl/` | Mã thiết kế tổng hợp được: `mips_pipeline_bp.v`, `bp_top.v`, `bp_controller.v`, `ghr_gshare.v`, `pht_2bit.v`, `btb_cache.v`, `perf_counter.v` |
| `tb/`  | 5 testbench cho các khối và 2 testbench CPU. `tb_mips_bp.v` so sánh hiệu năng trên 3 chương trình. `tb_pipeline_hazards.v` chạy chương trình hồi quy trong `tb/data/`. |
| `scripts/` | `test.py` biên dịch và chạy các testbench bằng Icarus Verilog |
| `sw/`  | Chương trình kiểm thử: `test_program.asm` ↔ `imem.hex`, `test_loaduse.asm` ↔ `imem_loaduse.hex`, `test_long.asm` ↔ `imem_long.hex` |
| `sim/` | Thư mục chứa file `.vvp`, `.vcd` sinh ra khi chạy (đã bỏ qua trong `.gitignore`) |
| `docs/`| Tài liệu phân công, ảnh dạng sóng |

## 2. Thông số vi kiến trúc

- **Pipeline 5 tầng** IF – ID – EX – MEM – WB. Lệnh hỗ trợ: `add, sub, and, or, slt, addi, andi, lw, sw, beq, bne, syscall`.
- `andi` mở rộng hằng 16 bit bằng số 0. Bộ giải mã bỏ qua các mã hàm R-type ngoài tập lệnh trên.
- Bộ nhớ lệnh và bộ nhớ dữ liệu mỗi loại 64 từ, đánh địa chỉ bằng `PC[7:2]` / `addr[7:2]`. Bộ nhớ dữ liệu khởi tạo bằng 0.
- Khi `syscall` (`0x0000000C`) tới ID, CPU ngừng nhận lệnh mới. Các lệnh cũ hơn hoàn tất và `halt` lên 1 khi `syscall` tới WB. Nếu nhánh ở EX phát hiện đoán sai, nó hủy cả `syscall` trên đường sai và CPU tiếp tục từ `recover_pc`.
- Chỉ số Gshare bằng `PC[7:2] XOR GHR`. GHR mặc định lưu 6 kết quả nhánh đã xác nhận tại EX. Mỗi nhánh được nhận từ IF vào ID dịch lịch sử một lần. Khi flush, GHR khôi phục từ lịch sử đã xác nhận và kết quả thực của nhánh ở EX.
- **PHT:** 64 mục, bộ đếm bão hòa 2 bit, reset về `01` (weakly not taken). Có bypass đọc–ghi cùng chu kỳ.
- **BTB:** ánh xạ trực tiếp 64 mục, chỉ số `PC[7:2]`, tag `PC[31:8]` (24 bit). Có bypass đọc–ghi cùng chu kỳ.
- **Quy tắc dự đoán:** `pred_taken = PHT dự đoán Taken AND BTB hit`. BTB miss thì đi tiếp `PC + 4`.
- **Phân giải nhánh tại EX:** đoán sai (sai hướng hoặc sai đích) thì flush 2 lệnh (IF/ID, ID/EX), nạp `recover_pc`. Phạt 2 chu kỳ.

### Tham số cấu hình (`parameter` của `mips_pipeline_bp`)

| Tham số | Mặc định | Ý nghĩa |
| :--- | :---: | :--- |
| `ENABLE_BP` | 1 | 1: bật Gshare + BTB. 0: luôn đoán không nhảy (Always Not Taken, ANT) |
| `IMEM_FILE` | `"sw/imem.hex"` | Chương trình nạp vào bộ nhớ lệnh |
| `GHR_SPEC` | 0 | 1: thêm GHR suy đoán, cập nhật ngay tại IF bằng hướng dự đoán, rollback khi đoán sai |
| `USE_GSHARE` | 1 | 1: Gshare (`PC XOR GHR`). 0: bimodal (PHT chỉ dùng `PC[7:2]`), dùng làm đối chứng |

Các tham số được truyền xuống `bp_top` và `ghr_gshare`. Cổng của các module không đổi theo cấu hình, nên mọi công cụ mô phỏng (Icarus, ModelSim, Vivado) đều biên dịch giống nhau.

## 3. Xử lý hazard

- **Forwarding** từ EX/MEM và MEM/WB về đầu vào ALU.
- Sau `lw`, CPU chờ 1 chu kỳ nếu lệnh ở ID đọc thanh ghi mà `lw` sắp ghi và thanh ghi đó khác `$zero`. Các lệnh R-type được hỗ trợ, `sw`, `beq` và `bne` đọc cả `rs` và `rt`. Các lệnh `addi`, `andi` và `lw` chỉ đọc `rs`.
  Khi stall, `bp_top` giữ nguyên `id_index` và chèn bubble vào `ex_index`, nên lệnh nhánh luôn huấn luyện đúng dòng PHT đã dùng lúc dự đoán.
- **Reset và flush tách biệt:** `rst_n` là reset bất đồng bộ; `mispredict_flush` và bubble là xóa đồng bộ (chỉ xét tại cạnh lên clk).

## 4. Bộ đếm hiệu năng

`perf_counter` đếm đến khi `halt` lên 1:

- `total_cycles`: số chu kỳ xung nhịp.
- `total_instrs`: số lệnh hoàn tất (đi tới WB, kể cả `syscall`). Mỗi tầng pipeline mang một bit `valid`, nên bubble do stall hoặc flush không được tính.
- `total_branches`, `total_flushes`: số lệnh nhánh đã phân giải tại EX và số lần đoán sai. `correct_preds = total_branches - total_flushes`.
- **CPI** = `total_cycles / total_instrs`.

## 5. Kết quả mô phỏng (`tb/tb_mips_bp.v`)

- **P1** = `sw/test_program.asm`: 2 vòng lặp lồng nhau 3 × 4, kỳ vọng `$s0 = 12`.
- **P2** = `sw/test_loaduse.asm`: `lw` ngay trước `beq`, 6 nhịp load-use stall, kỳ vọng `$s0 = 10`.
- **P3** = `sw/test_long.asm`: giống P1 nhưng 10 × 8 vòng, đủ dài để bộ dự đoán kịp học, kỳ vọng `$s0 = 160`.

ANT = Always Not Taken (`ENABLE_BP = 0`). Mỗi lần flush ít hơn tiết kiệm đúng 2 chu kỳ.

### Chế độ mặc định (`python scripts/test.py`, GHR chỉ ghi lịch sử đã xác nhận)

| Thông số | P1 ANT | P1 Gshare + BTB | P2 ANT | P2 Gshare + BTB | P3 ANT | P3 Gshare + BTB | P3 Bimodal + BTB |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Tổng chu kỳ | 106 | 100 | 59 | 57 | 637 | 451 | 585 |
| Số lệnh hoàn tất | 69 | 69 | 38 | 38 | 396 | 396 | 396 |
| **CPI** | 1,536 | 1,449 | 1,553 | 1,500 | 1,609 | **1,139** | 1,477 |
| Tổng số nhánh | 27 | 27 | 11 | 11 | 170 | 170 | 170 |
| Đoán đúng | 10 | 13 | 5 | 6 | 51 | 144 | 77 |
| Số lần flush | 17 | 14 | 6 | 5 | 119 | 26 | 93 |
| Tỷ lệ đoán đúng | 37,0 % | 48,1 % | 45,5 % | 54,5 % | 30,0 % | **84,7 %** | 45,3 % |

### Chế độ GHR suy đoán (`python scripts/test.py --spec`)

Chỉ cột Gshare thay đổi. Cột ANT và bimodal giống chế độ mặc định.

| Thông số | P1 Gshare + BTB | P2 Gshare + BTB | P3 Gshare + BTB |
| :--- | ---: | ---: | ---: |
| Tổng chu kỳ | 96 | 57 | 445 |
| **CPI** | 1,391 | 1,500 | **1,124** |
| Đoán đúng | 15 / 27 | 6 / 11 | 147 / 170 |
| Số lần flush | 12 | 5 | 23 |
| Tỷ lệ đoán đúng | 55,6 % | 54,5 % | **86,5 %** |

### Nhận xét

- Hai chương trình P1, P2 quá ngắn nên bộ dự đoán chưa kịp học. Với P3, Gshare đoán đúng 84,7 % (86,5 % khi bật GHR suy đoán) và giảm CPI từ 1,609 xuống 1,139, tức chạy nhanh hơn khoảng 29 % so với ANT.
- So với bimodal (45,3 %), Gshare tốt hơn rõ rệt vì nhánh `beq` trong vòng lặp trong đổi hướng xen kẽ chẵn/lẻ. Bộ đếm 2 bit chỉ theo PC không học được mẫu này, còn Gshare phân biệt được nhờ lịch sử toàn cục.
- Ở P2, bimodal lại đoán đúng nhiều hơn (9/11 so với 6/11). Chương trình quá ngắn nên Gshare chưa kịp tích đủ lịch sử, và mỗi mẫu GHR mới lại rơi vào một dòng PHT chưa được huấn luyện.

## 6. Chạy mô phỏng

Đưa `iverilog` và `vvp` vào `PATH`. Từ thư mục gốc repo, dùng Python 3 để chạy cả 7 testbench. Mỗi lệnh dưới đây chạy một chế độ GHR và trả mã lỗi nếu biên dịch hoặc kiểm tra thất bại.

```powershell
python scripts/test.py          # GHR chỉ ghi lịch sử đã xác nhận (mặc định)
python scripts/test.py --spec   # GHR suy đoán (GHR_SPEC = 1)
```

Script chạy lần lượt từng testbench, nên bảng hiệu năng của `tb_mips_bp` nằm giữa output. Kết thúc thành công sẽ in `Passed 7 testbenches`.

Để chạy riêng bài so sánh hiệu năng và xem dạng sóng của lần chạy đó, dùng các lệnh sau. Thêm `-DGHR_SPEC` sau `-Wall` để chạy chế độ suy đoán.

```powershell
iverilog -g2012 -Wall -y rtl -s tb_mips_bp -o sim/mips_sim.vvp tb/tb_mips_bp.v
vvp sim/mips_sim.vvp
gtkwave sim/mips_bp_wave.vcd
```

Cảnh báo `$readmemh ... Not enough words` xuất hiện khi chương trình mẫu ngắn hơn 64 từ. Bộ nhớ lệnh đã khởi tạo các từ còn lại bằng `nop`.

Khi mô phỏng trên ModelSim/Vivado, chọn cấu hình bằng cách đặt `parameter` khi gọi `mips_pipeline_bp`, ví dụ `#(.ENABLE_BP(1), .GHR_SPEC(1))`, không cần định nghĩa macro.