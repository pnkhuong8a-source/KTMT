"""Compile and run the Verilog testbenches with Icarus Verilog."""

import argparse
from pathlib import Path
import subprocess
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--spec", action="store_true", help="enable speculative GHR at fetch")
    args = parser.parse_args()

    root = Path(__file__).resolve().parents[1]
    (root / "sim").mkdir(exist_ok=True)
    rtl = sorted((root / "rtl").glob("*.v"))
    benches = sorted((root / "tb").glob("tb_*.v"))
    if not benches:
        sys.exit("No tb_*.v testbenches found in tb/")
    defines = ["-DGHR_SPEC"] if args.spec else []
    for bench in benches:
        name = bench.stem
        output = root / "sim" / (name + ("_spec.vvp" if args.spec else ".vvp"))
        print(f"Running {name}", flush=True)
        subprocess.run(
            ["iverilog", "-g2012", "-Wall", *defines, "-s", name, "-o", output, *rtl, bench],
            cwd=root, check=True,
        )
        subprocess.run(["vvp", output], cwd=root, check=True)
    print(f"Passed {len(benches)} testbenches")


if __name__ == "__main__":
    try:
        main()
    except FileNotFoundError as exc:
        sys.exit(f"Install Icarus Verilog and add iverilog and vvp to PATH. {exc}")
    except subprocess.CalledProcessError as exc:
        sys.exit(exc.returncode)
