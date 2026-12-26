#!/usr/bin/env bash
# ECC exhaustive, AXI4-Lite handshake and mid-operation reset tests in Vivado xsim.
# Usage: tb/run_extra_xsim.sh [rtl_dir] [tag]     (default: rtl/, "current"). Output: fpga/build/extra_<tag>/
set -eo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
XR=${XILINX_ROOT:-$HOME/Desktop/2026.1}
RTL=$(cd "${1:-$ROOT/rtl}" && pwd)
source "$XR/Vivado/settings64.sh"
fail=0
for t in ecc axi reset; do
    d=$ROOT/fpga/build/extra_${2:-current}/$t; mkdir -p "$d"
    ( cd "$d"
      xvlog -sv "$ROOT/tb/tb_$t.v" "$RTL"/*.v > xvlog.out
      xelab tb_$t -s snap -timescale 1ns/1ps > xelab.out
      xsim snap -R > xsim.out )
    echo "== $t"
    sed -n '/^run -all/,/\$finish called/p' "$d/xsim.out" | grep -vE '^run -all|\$finish called' | tail -12
    grep -q 'RESULT PASS' "$d/xsim.out" || fail=1
done
exit $fail
