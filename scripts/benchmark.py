"""Bảng so sánh các bộ dự đoán trên nhiều chương trình.

Chạy từ thư mục gốc repo (cần tb/rand_compare.v và scripts/random_test.py):
    python scripts/benchmark.py              # lịch sử Gshare 6 bit (mặc định)
    python scripts/benchmark.py --hist 2     # thử Gshare với 2 bit lịch sử

Mỗi chương trình được chạy trên mô hình tham chiếu Python để chắc chắn
5 cấu hình CPU đều ra đúng kết quả trước khi in số liệu hiệu năng.
"""

import argparse
import random
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import random_test as rt                     # noqa: E402  (mô hình + mã hoá lệnh)
from random_test import i_type, r_type       # noqa: E402

ROOT = Path(__file__).resolve().parents[1]


def bubble_sort(data):
    """Bubble sort n phần tử trong dmem[0..n-1]. Dữ liệu nạp bằng addi + sw."""
    p = []
    for k, v in enumerate(data):
        p += [i_type("addi", 8, 0, v), i_type("sw", 8, 0, 4 * k)]   # $t0 = v ; mem[k] = $t0
    p += [i_type("addi", 17, 0, len(data) - 1)]                     # $s1 = n - 1
    outer = len(p)
    p += [i_type("addi", 9, 0, 0),                                  # OUTER: $t1 = 0 (địa chỉ)
          r_type("add", 10, 17, 0)]                                 #        $t2 = $s1
    inner = len(p)
    p += [i_type("lw", 11, 9, 0),                                   # INNER: $t3 = a[j]
          i_type("lw", 12, 9, 4),                                   #        $t4 = a[j+1]
          r_type("slt", 13, 12, 11),                                #        $t5 = a[j+1] < a[j]
          i_type("beq", 0, 13, 2),                                  #        beq $t5,$zero,NOSWAP
          i_type("sw", 12, 9, 0),                                   #        a[j]   = $t4
          i_type("sw", 11, 9, 4),                                   #        a[j+1] = $t3
          i_type("addi", 9, 9, 4),                                  # NOSWAP: $t1 += 4
          i_type("addi", 10, 10, -1)]                               #        $t2 -= 1
    p += [i_type("bne", 0, 10, inner - (len(p) + 1))]               #        bne $t2,$zero,INNER
    p += [i_type("addi", 17, 17, -1)]                               # $s1 -= 1
    p += [i_type("bne", 0, 17, outer - (len(p) + 1))]               # bne $s1,$zero,OUTER
    p += [i_type("addi", 2, 0, 10), 0x0000000C]                     # addi $v0,$zero,10 ; syscall
    return p


def load_hex(name):
    return [int(x, 16) for x in (ROOT / "sw" / name).read_text().split()]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hist", type=int, default=6, help="so bit lich su Gshare (1..6)")
    args = ap.parse_args()

    sim = ROOT / "sim"
    sim.mkdir(exist_ok=True)
    vvp = sim / "bench.vvp"
    rtl = sorted((ROOT / "rtl").glob("*.v"))
    subprocess.run(["iverilog", "-g2012", "-o", str(vvp), "-s", "rand_compare",
                    f"-Prand_compare.HIST_LEN={args.hist}",
                    *map(str, rtl), str(ROOT / "tb" / "rand_compare.v")], cwd=ROOT, check=True)

    rng = random.Random(2026)
    data = [rng.randint(-50, 50) for _ in range(16)]    # 16 phần tử cố định, lặp lại được
    programs = [
        ("P1 test_program", load_hex("imem.hex")),
        ("P2 test_loaduse", load_hex("imem_loaduse.hex")),
        ("P3 test_long", load_hex("imem_long.hex")),
        ("Bubble ngau nhien", bubble_sort(data)),
        ("Bubble da sap xep", bubble_sort(sorted(data))),
        ("Bubble dao nguoc", bubble_sort(sorted(data, reverse=True))),
    ]

    print(f"Gshare dung {args.hist} bit lich su.")
    print("Cot 'Co DK' / 'Vo DK': so nhanh co dieu kien / so nhay vo dieu kien (beq $zero,$zero).")
    print("O moi o: ty le doan dung tren nhanh CO DIEU KIEN / CPI (CPI tinh tren ca chuong trinh).")
    print(f"{'Chuong trinh':20s} {'Co DK':>5s} {'Vo DK':>5s} | " + " | ".join(f"{n:>13s}" for n in rt.NAMES))
    uncond_rows = []
    for name, words in programs:
        ref = rt.reference(words)
        (sim / "rand.hex").write_text("\n".join(f"{w:08x}" for w in words) + "\n")
        subprocess.run(["vvp", "-n", str(vvp)], cwd=ROOT, check=True, capture_output=True)
        cfgs = rt.parse_output(sim / "rand_out.txt")
        errs = rt.check(0, ref, cfgs)
        if errs:
            sys.exit(f"{name}: RTL khac mo hinh tham chieu: {errs[0]}")
        n_cond = ref["branches"] - ref["uncond"]
        cells = []
        for i in range(len(rt.NAMES)):
            c = cfgs[i]
            ok = (c["branches"] - c["uncond"]) - (c["flushes"] - c["uncond_flushes"])
            acc = 100.0 * ok / max(n_cond, 1)
            cells.append(f"{acc:5.1f}% / {c['cycles'] / c['retired']:.3f}")
        print(f"{name:20s} {n_cond:5d} {ref['uncond']:5d} | " + " | ".join(f"{x:>13s}" for x in cells))
        if ref["uncond"]:
            uncond_rows.append((name, ref["uncond"],
                                [cfgs[i]["uncond"] - cfgs[i]["uncond_flushes"] for i in range(len(rt.NAMES))]))
    if uncond_rows:
        print()
        print("Nhay vo dieu kien: so lan doan dung / tong")
        for name, n, oks in uncond_rows:
            print(f"{name:20s} | " + " | ".join(f"{f'{k}/{n}':>13s}" for k in oks))

if __name__ == "__main__":
    main()
