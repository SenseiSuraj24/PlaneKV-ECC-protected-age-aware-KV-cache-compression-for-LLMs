#!/usr/bin/env bash
# Behavioural regression with Vivado xsim (stand-in for the Icarus flow in README.md).
# Uses only tools shipped with Vivado. All output goes to fpga/build/sim/.
# Usage: XILINX_ROOT=/path/to/2026.1 fpga/run_xsim.sh
set -eo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
XR=${XILINX_ROOT:-$HOME/Desktop/2026.1}
source "$XR/Vivado/settings64.sh"
PY=$XR/tps/lnx64/python-3.13.0
OUT=$ROOT/fpga/build/sim
fail=0

run() {  # run <dir> <top> <verilog files...>
    local dir=$1 top=$2; shift 2
    ( cd "$dir"
      xvlog -i "$dir" "$@" > xvlog.out
      xelab "$top" -s snap -timescale 1ns/1ps > xelab.out
      xsim snap -R > xsim.out )
}

for seed in 1 2 3 4 5 6 7 8; do
    d=$OUT/seed$seed; mkdir -p "$d"
    LD_LIBRARY_PATH=$PY/lib PYTHONDONTWRITEBYTECODE=1 "$PY/bin/python3" \
        "$ROOT/model/gen_vectors.py" "$seed" 700 "$d/vectors.vh" > "$d/gen.out"
    cp "$ROOT/tb/tb_pk.v" "$d/"   # so `include picks up this seed's vectors.vh, not tb/vectors.vh
    run "$d" tb_pk "$d/tb_pk.v" "$ROOT"/rtl/*.v
    echo "seed $seed: $(grep -E '^(PASS|FAIL)|TIMEOUT' "$d/xsim.out" || echo 'NO RESULT')"
    grep -q '^PASS' "$d/xsim.out" || fail=1
done

d=$OUT/fpga_top; mkdir -p "$d"
run "$d" tb_fpga "$ROOT/tb/tb_fpga.v" "$ROOT/fpga/fpga_top.v" "$ROOT"/rtl/*.v
grep -E '^(ok|FAIL)|FPGA WRAPPER' "$d/xsim.out"
grep -q 'FPGA WRAPPER PASS' "$d/xsim.out" || fail=1
exit $fail
