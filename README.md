# KTMT – MIPS Pipeline 5 tầng tích hợp bộ dự đoán rẽ nhánh động (Gshare + PHT 2-bit + BTB)

Bài tập lớn môn Kiến trúc máy tính (HUST). Thiết kế bằng Verilog, mô phỏng bằng Icarus Verilog, xem dạng sóng bằng GTKWave.

CPU là **MIPS-like**: dùng mã lệnh MIPS32 cho một tập lệnh con, nhưng **không có delay slot** (lệnh sau nhánh không được thực thi khi nhánh nhảy). Chạy đối chiếu trên MARS cần để chế độ *Delayed Branching* tắt, đây cũng là mặc định của MARS.

## 1. Cấu trúc thư mục

| Thư mục | Nội dung |
| :--- | :--- |
| `rtl/` | Mã thiết kế (chưa kiểm tra bằng công cụ tổng hợp): `mips_pipeline_bp.v`, `bp_top.v`, `bp_controller.v`, `ghr_gshare.v`, `pht_2bit.v`, `btb_cache.v`, `perf_counter.v` |
| `tb/`  | 6 testbench cho các khối (gồm `tb_bp_controller.v`) và 2 testbench CPU. `rand_compare.v` dùng cho kiểm thử ngẫu nhiên. `tb_mips_bp.v` so sánh hiệu năng trên 3 chương trình. `tb_pipeline_hazards.v` chạy chương trình hồi quy trong `tb/data/`. |
| `scripts/` | `test.py` chạy các testbench. `random_test.py` sinh chương trình ngẫu nhiên và so RTL với mô hình tham chiếu Python. `benchmark.py` in bảng so sánh 5 bộ dự đoán |
| `sw/`  | Chương trình kiểm thử: `test_program.asm` ↔ `imem.hex`, `test_loaduse.asm` ↔ `imem_loaduse.hex`, `test_long.asm` ↔ `imem_long.hex` |
| `sim/` | Thư mục chứa file `.vvp`, `.vcd` sinh ra khi chạy (đã bỏ qua trong `.gitignore`) |
| `docs/`| Tài liệu phân công, ảnh dạng sóng |

## 2. Thông số vi kiến trúc

- **Pipeline 5 tầng** IF – ID – EX – MEM – WB. Lệnh hỗ trợ: `add, sub, and, or, slt, addi, andi, lw, sw, beq, bne, syscall`.
- `andi` mở rộng hằng 16 bit bằng số 0. Bộ giải mã bỏ qua các mã hàm R-type ngoài tập lệnh trên.
- Bộ nhớ lệnh và bộ nhớ dữ liệu mỗi loại 64 từ, đánh địa chỉ bằng `PC[7:2]` / `addr[7:2]`. Bộ nhớ dữ liệu khởi tạo bằng 0.
  Bộ nhớ **không kiểm tra biên**: các bit địa chỉ cao bị bỏ qua, nên địa chỉ `0x100` trùng với `0x00`.
- Bộ nhớ lệnh, bộ nhớ dữ liệu và tập thanh ghi lấy giá trị đầu bằng khối `initial` / `$readmemh`, không có reset.
  Cách này chỉ dùng được trên FPGA (giá trị nằm trong bitstream) hoặc khi mô phỏng, không dùng cho ASIC.
- CPU dừng ở mọi `syscall`, không đọc `$v0`. Khi `syscall` (`0x0000000C`) tới ID, CPU ngừng nhận lệnh mới. Các lệnh cũ hơn hoàn tất và `halt` lên 1 khi `syscall` tới WB. Nếu nhánh ở EX phát hiện đoán sai, nó hủy cả `syscall` trên đường sai và CPU tiếp tục từ `recover_pc`.
- Chỉ số Gshare mặc định bằng `PC[7:2] XOR GHR`. GHR lưu 6 kết quả nhánh đã xác nhận tại EX. Với `GHR_SPEC=1`, mỗi nhánh được nhận từ IF vào ID dịch hướng dự đoán vào GHR suy đoán một lần. Khi flush, GHR suy đoán khôi phục từ lịch sử đã xác nhận và kết quả thực của nhánh ở EX.
- **PHT:** 64 mục, bộ đếm bão hòa 2 bit, reset về `01` (weakly not taken). Có bypass đọc–ghi cùng chu kỳ.
- **BTB:** ánh xạ trực tiếp 64 mục, chỉ số `PC[7:2]`, tag `PC[31:8]` (24 bit). Có bypass đọc–ghi cùng chu kỳ. Chỉ bit valid được reset.
  PC của CPU rộng 32 bit. Ví dụ, `0x10` và `0x110` cùng đọc `imem[4]` và tra cùng dòng BTB, với tag lần lượt bằng 0 và 1.
  Khi reset, BTB trả `hit=0` và `target_pc=0` kể cả khi EX yêu cầu ghi đúng địa chỉ IF đang đọc.
  Đích của `beq`/`bne` cố định theo từng PC. Ca ghi đè tag được kiểm tra trong `tb_btb_cache`,
  còn `tb_bp_top` và `tb_bp_controller` cấp một đích dự đoán sai để kiểm tra `wrong_target`.
- **Quy tắc dự đoán:** `pred_taken = PHT dự đoán Taken AND BTB hit`. BTB miss thì đi tiếp `PC + 4`.
- **Phân giải nhánh tại EX:** đoán sai (sai hướng hoặc sai đích) thì flush 2 lệnh (IF/ID, ID/EX), nạp `recover_pc`. Phạt 2 chu kỳ.

### Tham số cấu hình (`parameter` của `mips_pipeline_bp`)

| Tham số | Mặc định | Ý nghĩa |
| :--- | :---: | :--- |
| `ENABLE_BP` | 1 | 1: bật Gshare + BTB. 0: luôn đoán không nhảy (Always Not Taken, ANT). 2: dự đoán tĩnh BTFN (nhánh nhảy lùi đoán Taken) |
| `IMEM_FILE` | `"sw/imem.hex"` | Chương trình nạp vào bộ nhớ lệnh |
| `GHR_SPEC` | 0 | 1: thêm GHR suy đoán, cập nhật ngay tại IF bằng hướng dự đoán, rollback khi đoán sai |
| `HIST_LEN` | 6 | Số bit lịch sử (1..6) đem XOR với PC |
| `USE_GSHARE` | 1 | 1: Gshare (`PC XOR GHR`). 0: bimodal (PHT chỉ dùng `PC[7:2]`), dùng làm đối chứng |

Các tham số được truyền xuống `bp_top` và `ghr_gshare`. Cổng của các module không đổi theo cấu hình, nên mọi công cụ mô phỏng (Icarus, ModelSim, Vivado) đều biên dịch giống nhau.

## 3. Xử lý hazard

- **Forwarding** từ EX/MEM và MEM/WB về đầu vào ALU.
- Sau `lw`, CPU chờ 1 chu kỳ nếu lệnh ở ID đọc thanh ghi mà `lw` sắp ghi và thanh ghi đó khác `$zero`. Các lệnh R-type được hỗ trợ, `sw`, `beq` và `bne` đọc cả `rs` và `rt`. Các lệnh `addi`, `andi` và `lw` chỉ đọc `rs`.
  Chỉ số PHT tính ở IF (`lookup_index` của `bp_top`) đi cùng lệnh qua hai thanh ghi pipeline của CPU (`id_pht_idx`, `ex_pht_idx`) rồi quay lại `bp_top` làm `ex_index`.
  Khi stall, `id_pht_idx` giữ nguyên như các thanh ghi IF/ID khác, nên lệnh nhánh luôn huấn luyện đúng dòng PHT đã dùng lúc dự đoán.
- **Reset và flush tách biệt:** `rst_n` là reset bất đồng bộ; `mispredict_flush` và bubble là xóa đồng bộ (chỉ xét tại cạnh lên clk).
  Khi flush chỉ xóa các bit điều khiển và `valid`. Thanh ghi dữ liệu (`ex_pc`, `ex_rd1`, `ex_imm_ext`, ...) giữ nguyên vì bubble không ghi thanh ghi, không ghi bộ nhớ và không phải nhánh.

## 4. Bộ đếm hiệu năng

`perf_counter` đếm đến khi `halt` lên 1:

- `total_cycles`: số chu kỳ xung nhịp.
- `total_instrs`: số lệnh hoàn tất (đi tới WB, kể cả `syscall`). Mỗi tầng pipeline mang một bit `valid`, nên bubble do stall hoặc flush không được tính.
- `total_branches`, `total_flushes`: số lệnh nhánh đã phân giải tại EX và số lần đoán sai. `correct_preds = total_branches - total_flushes`.
- `total_uncond`, `uncond_flushes`: phần trong hai số trên thuộc về nhảy vô điều kiện `beq $zero, $zero` (lệnh `b` của MARS).
  Nhánh có điều kiện = `total_branches - total_uncond`. Tách ra để tỷ lệ đoán đúng không bị nhảy vô điều kiện làm lệch.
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

### So sánh 5 bộ dự đoán (`python scripts/benchmark.py`)

Cột "Có ĐK" là số nhánh có điều kiện, "Vô ĐK" là số nhảy vô điều kiện (`beq $zero, $zero`). Mỗi ô ghi: tỷ lệ đoán đúng **trên nhánh có điều kiện** / CPI của cả chương trình. Mọi chương trình đều được so với mô hình tham chiếu Python trước khi in. Bubble sort dùng 16 phần tử (255 nhánh) với 3 bộ dữ liệu.

**GHR 6 bit (`HIST_LEN = 6`, mặc định):**

| Chương trình | Có ĐK | Vô ĐK | ANT | Gshare | Gshare + spec | Bimodal | BTFN |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| P1 test_program | 27 | 0 | 37,0 % / 1,536 | 48,1 % / 1,449 | 55,6 % / 1,391 | 33,3 % / 1,565 | 63,0 % / 1,333 |
| P2 test_loaduse | 6 | 5 | 83,3 % / 1,553 | 83,3 % / 1,500 | 83,3 % / 1,500 | 83,3 % / 1,342 | 83,3 % / 1,289 |
| P3 test_long | 170 | 0 | 30,0 % / 1,609 | 84,7 % / 1,139 | 86,5 % / 1,124 | 45,3 % / 1,477 | 70,0 % / 1,265 |
| Bubble ngẫu nhiên | 255 | 0 | 18,8 % / 1,538 | 74,1 % / 1,255 | 74,1 % / 1,255 | **78,8 %** / 1,231 | 59,2 % / 1,331 |
| Bubble đã sắp xếp | 255 | 0 | 6,3 % / 1,643 | 87,8 % / 1,198 | 87,8 % / 1,198 | **92,5 %** / 1,172 | 46,7 % / 1,422 |
| Bubble đảo ngược | 255 | 0 | 53,3 % / 1,307 | 92,2 % / 1,139 | 92,2 % / 1,139 | 92,9 % / 1,135 | **93,7 %** / 1,132 |

Nhảy vô điều kiện ở P2 (số lần đoán đúng / 5): ANT 0, Gshare 1, Gshare + spec 1, Bimodal 4, BTFN 5.

**Thí nghiệm độ dài lịch sử** (`python scripts/benchmark.py --hist 2`):

| Chương trình | Gshare 6 bit | Gshare 2 bit | Bimodal |
| :--- | ---: | ---: | ---: |
| P3 test_long | 84,7 % | **89,4 %** (spec 90,0 %) | 45,3 % |
| Bubble ngẫu nhiên | 74,1 % | 77,3 % | 78,8 % |
| Bubble đã sắp xếp | 87,8 % | 91,4 % | 92,5 % |
| Bubble đảo ngược | 92,2 % | 92,5 % | 92,9 % |

### Nhận xét

- **Không có bộ dự đoán nào thắng ở mọi chương trình.** Gshare thắng rõ ở P3, nơi nhánh `beq` đổi hướng
  xen kẽ (chẵn/lẻ): bimodal đoán sai mọi lần vì bộ đếm dao động 01 ↔ 10. Trên bubble sort, các nhánh chủ yếu
  thiên về một hướng, nên bimodal nhỉnh hơn Gshare 0,7–4,7 điểm %.
- **BTFN là baseline tĩnh cần so.** BTFN đạt 70 % trên P3, cao hơn bimodal (45,3 %), nhưng chỉ 46,7 % trên
  bubble sort đã sắp xếp. Bộ dự đoán động thắng BTFN ở 3/4 chương trình dài.
- **Độ dài lịch sử phải cân với kích thước PHT.** PHT chỉ có 64 dòng. GHR 6 bit rải một nhánh ra nhiều dòng
  nên học chậm. Giảm xuống 2 bit, Gshare đạt 89,4 % trên P3 và gần bằng bimodal trên bubble sort.
- **GHR suy đoán** (`GHR_SPEC = 1`) đạt tỷ lệ đoán đúng bằng hoặc cao hơn chế độ mặc định trên sáu chương trình trong bảng với lịch sử 2 và 6 bit. Trên P3 với lịch sử 1 bit, hai tỷ lệ lần lượt là 68,2 % và 85,3 %.
  IF tra cứu trước cạnh xung ghi kết quả EX vào GHR đã xác nhận. Khi ba nhánh liên tiếp cùng ở trong pipeline, nhánh tại IF có thể tra cứu khi **hai** nhánh cũ hơn ở ID và EX đều chưa ghi kết quả vào GHR.
  Với Gshare mặc định 6 bit, 96/170 nhánh của P3 được nạp khi còn một nhánh cũ hơn chưa cập nhật GHR. Với mỗi bộ dữ liệu bubble sort, cả 255 nhánh đều được nạp sau khi các nhánh trước đã cập nhật GHR.
- Trên P3, Gshare giảm số chu kỳ 29,2 % so với ANT (637 → 451), tức **speedup 1,41×**.
- P1 và P2 chỉ có 27 và 11 nhánh, dùng để kiểm tra chức năng, không dùng để kết luận về hiệu năng.
  Ở P2, 5/11 nhánh là `beq $zero, $zero`. Tính riêng nhánh có điều kiện thì **mọi cấu hình đều đoán đúng 5/6**;
  khác biệt về CPI giữa các cấu hình ở P2 hoàn toàn đến từ nhảy vô điều kiện (BTFN đoán đúng ngay vì nhảy lùi,
  Gshare cần BTB hit và dòng PHT đã học).

### Hạn chế và hướng phát triển

- ISA hẹp: chưa có `j`, `jal`, `jr`, `lui`, `ori`, `slti`, `sll`, nên chưa chạy được chương trình MARS thông thường.
- Chưa có báo cáo tổng hợp (LUT, FF, Fmax) vì chưa chạy Vivado. Đường tổ hợp dài nhất dự kiến đi từ thanh ghi WB qua forwarding, ALU,
  so sánh nhánh, bypass PHT/BTB rồi tới chọn `next_pc`.

## 6. Chạy mô phỏng

Đưa `iverilog` và `vvp` vào `PATH`. Từ thư mục gốc repo, dùng Python 3 để chạy cả 8 testbench. Mỗi lệnh dưới đây chạy một chế độ GHR và trả mã lỗi nếu biên dịch hoặc kiểm tra thất bại.

```powershell
python scripts/test.py          # GHR chỉ ghi lịch sử đã xác nhận (mặc định)
python scripts/test.py --spec   # GHR suy đoán (GHR_SPEC = 1)
python scripts/random_test.py   # 200 chương trình ngẫu nhiên, 5 cấu hình so với mô hình Python
python scripts/benchmark.py     # bảng so sánh 5 bộ dự đoán (thêm --hist 2 để đổi độ dài lịch sử)
```

Script chạy lần lượt từng testbench, nên bảng hiệu năng của `tb_mips_bp` nằm giữa output. Kết thúc thành công sẽ in `Passed 8 testbenches`.

Mỗi lượt chạy `benchmark.py` hoặc `random_test.py` dùng một thư mục riêng trong `sim/`, nên có thể chạy đồng thời. Khi kết quả RTL lệch mô hình, script in đường dẫn thư mục chứa chương trình `sim/rand.hex` và log mô phỏng `vvp.log` của lượt đó.

Để chạy riêng bài so sánh hiệu năng và xem dạng sóng của lần chạy đó, dùng các lệnh sau. Thêm `-DGHR_SPEC` sau `-Wall` để chạy chế độ suy đoán.

```powershell
iverilog -g2012 -Wall -y rtl -s tb_mips_bp -o sim/mips_sim.vvp tb/tb_mips_bp.v
vvp sim/mips_sim.vvp
gtkwave sim/mips_bp_wave.vcd
```

Cảnh báo `$readmemh ... Not enough words` xuất hiện khi chương trình mẫu ngắn hơn 64 từ. Bộ nhớ lệnh đã khởi tạo các từ còn lại bằng `nop`.

Khi mô phỏng trên ModelSim/Vivado, chọn cấu hình bằng cách đặt `parameter` khi gọi `mips_pipeline_bp`, ví dụ `#(.ENABLE_BP(1), .GHR_SPEC(1))`, không cần định nghĩa macro.
