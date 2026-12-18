"""Kiểm chứng độc lập: sinh chương trình MIPS ngẫu nhiên, chạy trên mô hình
tham chiếu viết bằng Python (không dùng gì từ RTL) và trên 5 cấu hình CPU
(ANT, Gshare, Gshare + GHR suy đoán, bimodal, BTFN tĩnh), rồi so trạng thái cuối.

Cách chạy từ thư mục gốc repo:
    python scripts/random_test.py            # 200 chương trình, seed 1..200
    python scripts/random_test.py -n 1000 --seed 7
"""

import argparse
from contextlib import contextmanager
import random
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MASK = 0xFFFFFFFF
LOOP_REG = 24          # $t8: bộ đếm vòng lặp, lệnh ngẫu nhiên không được ghi vào
FUNCT = {"add": 0x20, "sub": 0x22, "and": 0x24, "or": 0x25, "slt": 0x2A}
OPC = {"addi": 0x08, "andi": 0x0C, "lw": 0x23, "sw": 0x2B, "beq": 0x04, "bne": 0x05}


# ---------------------------------------------------------------- mã hoá lệnh
def r_type(name, rd, rs, rt):
    return (rs << 21) | (rt << 16) | (rd << 11) | FUNCT[name]


def i_type(name, rt, rs, imm):
    return (OPC[name] << 26) | (rs << 21) | (rt << 16) | (imm & 0xFFFF)


# ------------------------------------------------------- mô hình tham chiếu ISA
def sext16(x):
    x &= 0xFFFF
    return x - 0x10000 if x & 0x8000 else x


def signed32(x):
    x &= MASK
    return x - (1 << 32) if x & 0x80000000 else x


def reference(words, max_steps=10000):
    """Chạy tuần tự từng lệnh theo đặc tả MIPS. Trả về trạng thái và bộ đếm."""
    imem = words + [0] * (64 - len(words))
    regs = [0] * 32
    dmem = [0] * 64
    pc = 0
    retired = branches = taken = stalls = uncond = 0
    btfn_flushes = btfn_uncond_flushes = 0
    prev_load_rt = None                      # rt của lw vừa thực hiện (để đếm stall)
    for _ in range(max_steps):
        ins = imem[(pc >> 2) & 63]
        retired += 1
        if ins == 0x0000000C:                # syscall: dừng
            break
        op, rs, rt, rd = ins >> 26, (ins >> 21) & 31, (ins >> 16) & 31, (ins >> 11) & 31
        imm, funct = ins & 0xFFFF, ins & 0x3F
        a, b = regs[rs], regs[rt]
        # Thanh ghi lệnh này đọc (theo đúng quy ước của bộ giải mã trong README)
        if op == 0 and funct in FUNCT.values():
            reads = {rs, rt}
        elif op in (OPC["sw"], OPC["beq"], OPC["bne"]):
            reads = {rs, rt}
        elif op in (OPC["addi"], OPC["andi"], OPC["lw"]):
            reads = {rs}
        else:
            reads = set()
        if prev_load_rt not in (None, 0) and prev_load_rt in reads:
            stalls += 1
        prev_load_rt = None
        next_pc = (pc + 4) & MASK
        wr, val = None, 0
        if op == 0:
            if funct == 0x20: wr, val = rd, a + b
            elif funct == 0x22: wr, val = rd, a - b
            elif funct == 0x24: wr, val = rd, a & b
            elif funct == 0x25: wr, val = rd, a | b
            elif funct == 0x2A: wr, val = rd, int(signed32(a) < signed32(b))
        elif op == OPC["addi"]: wr, val = rt, a + sext16(imm)
        elif op == OPC["andi"]: wr, val = rt, a & imm
        elif op == OPC["lw"]:
            wr, val = rt, dmem[((a + sext16(imm)) >> 2) & 63]
            prev_load_rt = rt
        elif op == OPC["sw"]:
            dmem[((a + sext16(imm)) >> 2) & 63] = b
        elif op in (OPC["beq"], OPC["bne"]):
            branches += 1
            cond = (a == b) if op == OPC["beq"] else (a != b)
            offset = sext16(imm)
            # BTFN đoán Taken khi offset âm, kể cả với beq $zero,$zero.
            btfn_miss = cond != (offset < 0)
            btfn_flushes += btfn_miss
            if op == OPC["beq"] and rs == 0 and rt == 0:   # beq $zero,$zero: nhảy vô điều kiện
                uncond += 1
                btfn_uncond_flushes += btfn_miss
            if cond:
                taken += 1
                next_pc = (pc + 4 + (offset << 2)) & MASK
        if wr:                                 # bỏ qua ghi vào $zero
            regs[wr] = val & MASK
        pc = next_pc
    else:
        raise RuntimeError("chuong trinh khong dung (vong lap vo han?)")
    return {"regs": regs, "dmem": dmem, "retired": retired,
            "branches": branches, "taken": taken, "stalls": stalls, "uncond": uncond,
            "btfn_flushes": btfn_flushes, "btfn_uncond_flushes": btfn_uncond_flushes}


# ------------------------------------------------------- sinh chương trình ngẫu nhiên
def random_body(rng, length):
    """Khối lệnh không có vòng lặp: nhánh chỉ nhảy tới trong khối."""
    body = []
    regs = [r for r in range(1, 24)]         # chỉ ghi $1..$23, chừa $t8 cho bộ đếm
    src = list(range(0, 26))
    for i in range(length):
        kind = rng.choice(["r", "r", "addi", "andi", "lw", "lw", "sw", "br", "br"])
        remain = length - i - 1
        if kind == "r":
            body.append(r_type(rng.choice(list(FUNCT)), rng.choice(regs),
                               rng.choice(src), rng.choice(src)))
        elif kind in ("addi", "andi"):
            body.append(i_type(kind, rng.choice(regs), rng.choice(src),
                               rng.randint(-40, 40) if kind == "addi" else rng.getrandbits(16)))
        elif kind == "lw":                    # địa chỉ $zero + offset, trong 16 từ đầu
            body.append(i_type("lw", rng.choice(regs), 0, 4 * rng.randint(0, 15)))
        elif kind == "sw":
            body.append(i_type("sw", rng.choice(src), 0, 4 * rng.randint(0, 15)))
        elif remain > 0:                      # nhánh tiến, đích vẫn nằm trong khối
            body.append(i_type(rng.choice(["beq", "bne"]), rng.choice(src),
                               rng.choice(src), rng.randint(0, min(remain, 4))))
        else:
            body.append(r_type("add", rng.choice(regs), rng.choice(src), rng.choice(src)))
    return body


def random_program(rng):
    """Vòng lặp chạy 2..6 lần bao quanh một khối ngẫu nhiên, đủ để bộ dự đoán học."""
    prog = [i_type("addi", LOOP_REG, 0, rng.randint(2, 6))]
    prog += random_body(rng, rng.randint(2, 6))           # đoạn trước vòng lặp
    body = random_body(rng, rng.randint(8, 30))
    body += [i_type("addi", LOOP_REG, LOOP_REG, -1)]
    prog += body
    prog.append(i_type("bne", 0, LOOP_REG, -(len(body) + 1)))  # bne $t8, $zero, LOOP
    # Lưu ý: i_type(name, rt, rs, ...) nên dòng trên là bne rs=$t8, rt=$zero
    prog += random_body(rng, rng.randint(0, 6))           # đoạn sau vòng lặp
    prog += [i_type("addi", 2, 0, 10), 0x0000000C]        # addi $v0,$zero,10 ; syscall
    assert len(prog) <= 64
    return prog


# ------------------------------------------------------------------ chạy và so
@contextmanager
def comparison_run(prefix, hist_len=6):
    """Biên dịch một lần cho mỗi lượt chạy và giữ lại dữ liệu nếu lượt đó lỗi."""
    sim_root = ROOT / "sim"
    sim_root.mkdir(exist_ok=True)
    run_dir = Path(tempfile.mkdtemp(prefix=prefix + "-", dir=sim_root))
    try:
        # rand_compare dùng đường dẫn sim/ tính từ thư mục chạy vvp.
        (run_dir / "sim").mkdir()
        subprocess.run(
            ["iverilog", "-g2012", "-s", "rand_compare", f"-Prand_compare.HIST_LEN={hist_len}",
             "-o", "rand_compare.vvp", *sorted((ROOT / "rtl").glob("*.v")), ROOT / "tb/rand_compare.v"],
            cwd=run_dir, check=True,
        )
        yield run_dir
    except BaseException:
        print(f"Thu muc mo phong duoc giu lai: {run_dir}", file=sys.stderr)
        raise
    else:
        shutil.rmtree(run_dir)


def simulate(run_dir, words):
    sim = run_dir / "sim"
    (sim / "rand.hex").write_text("".join(f"{word:08x}\n" for word in words), encoding="ascii")
    result = sim / "rand_out.txt"
    result.unlink(missing_ok=True)
    with (run_dir / "vvp.log").open("w") as log:
        subprocess.run(["vvp", "-n", "rand_compare.vvp"], cwd=run_dir, check=True,
                       stdout=log, stderr=subprocess.STDOUT)
    return parse_output(result)


def parse_output(path):
    cfgs, cur = {}, None
    for line in path.read_text().split("\n"):
        parts = line.split()
        if not parts:
            continue
        if parts[0] == "timeout":
            raise RuntimeError("RTL timeout, halt = " + parts[1])
        if parts[0] == "cfg":
            i, cyc, ins, br, fl, st, ub, uf = map(int, parts[1:])
            cur = cfgs[i] = {"cycles": cyc, "retired": ins, "branches": br,
                             "flushes": fl, "stalls": st, "uncond": ub, "uncond_flushes": uf,
                             "regs": [0] * 32, "dmem": [0] * 64}
        elif parts[0] == "reg":
            cur["regs"][int(parts[1])] = int(parts[2], 16)
        elif parts[0] == "mem":
            cur["dmem"][int(parts[1])] = int(parts[2], 16)
    return cfgs


NAMES = ["ANT", "Gshare", "Gshare+spec", "Bimodal", "BTFN"]


def check(seed, ref, cfgs):
    errs = []
    for i, name in enumerate(NAMES):
        got = cfgs[i]
        for key in ("regs", "dmem"):
            for idx, (r, g) in enumerate(zip(ref[key], got[key])):
                if r != g:
                    errs.append(f"{name}: {key}[{idx}] = {g:08x}, mo hinh = {r:08x}")
        for key in ("retired", "branches", "stalls", "uncond"):
            if got[key] != ref[key]:
                errs.append(f"{name}: {key} = {got[key]}, mo hinh = {ref[key]}")
        # Bất biến về thời gian: 3 chu kỳ đổ đầy ống, 1 chu kỳ mỗi stall, 2 mỗi flush.
        expect = ref["retired"] + 3 + ref["stalls"] + 2 * got["flushes"]
        if got["cycles"] != expect:
            errs.append(f"{name}: cycles = {got['cycles']}, ky vong {expect}")
        if not 0 <= got["flushes"] <= got["branches"]:
            errs.append(f"{name}: flushes = {got['flushes']} vuot qua so nhanh")
        if not 0 <= got["uncond_flushes"] <= min(got["uncond"], got["flushes"]):
            errs.append(f"{name}: uncond_flushes = {got['uncond_flushes']} khong hop le")
    for name, flushes, uncond_flushes in (
        ("ANT", ref["taken"], ref["uncond"]),
        ("BTFN", ref["btfn_flushes"], ref["btfn_uncond_flushes"]),
    ):
        got = cfgs[NAMES.index(name)]
        if got["flushes"] != flushes:
            errs.append(f"{name}: flushes = {got['flushes']}, mo hinh = {flushes}")
        if got["uncond_flushes"] != uncond_flushes:
            errs.append(f"{name}: uncond_flushes = {got['uncond_flushes']}, mo hinh = {uncond_flushes}")
    return errs


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-n", type=int, default=200, help="so chuong trinh ngau nhien")
    ap.add_argument("--seed", type=int, default=1, help="seed dau tien")
    args = ap.parse_args()
    if args.n < 1:
        ap.error("-n phai lon hon 0")

    totals = {name: [0, 0] for name in NAMES}
    with comparison_run("random") as run_dir:
        for seed in range(args.seed, args.seed + args.n):
            prog = random_program(random.Random(seed))
            ref = reference(prog)
            cfgs = simulate(run_dir, prog)
            errs = check(seed, ref, cfgs)
            if errs:
                print(f"FAIL seed {seed}", file=sys.stderr)
                for error in errs[:10]:
                    print("   ", error, file=sys.stderr)
                sys.exit(1)
            for i, name in enumerate(NAMES):
                totals[name][0] += cfgs[i]["branches"] - cfgs[i]["flushes"]
                totals[name][1] += cfgs[i]["branches"]
    print("Ty le doan dung tren tat ca chuong trinh:")
    for name, (ok, total) in totals.items():
        print(f"  {name:12s} {ok}/{total} = {100.0 * ok / max(total, 1):.1f} %")
    print(f"ALL PASS: {args.n} chuong trinh ngau nhien, {len(NAMES)} cau hinh khop mo hinh tham chieu")


if __name__ == "__main__":
    main()
