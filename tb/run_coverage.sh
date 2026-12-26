#!/usr/bin/env bash
# Code coverage of rtl/ with Verilator: seeds 1-8 regression plus the AXI and reset tests, merged.
# Run fpga/run_xsim.sh first (it generates the per-seed vectors). Needs verilator, make and g++ on PATH.
set -eo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
d=$ROOT/fpga/build/coverage; rm -rf "$d"; mkdir -p "$d"
cov() {  # cov <name> <top> <testbench> <include dir>
    local b=$d/$1
    verilator --binary --timing --coverage -Wno-fatal -j 0 --top-module "$2" -I"$4" \
        "$3" "$ROOT"/rtl/*.v --Mdir "$b" -o sim > "$d/$1.build" 2>&1 || { tail -20 "$d/$1.build"; exit 1; }
    ( cd "$b" && ./sim > run.out ) || { tail "$b/run.out"; exit 1; }
    echo "$1: $(grep -E '^PASS|^FAIL|RESULT' "$b/run.out")"
}
for s in 1 2 3 4 5 6 7 8; do
    mkdir -p "$d/src$s"; cp "$ROOT/tb/tb_pk.v" "$ROOT/fpga/build/sim/seed$s/vectors.vh" "$d/src$s/"
    cov seed$s tb_pk "$d/src$s/tb_pk.v" "$d/src$s"
done
cov axi   tb_axi   "$ROOT/tb/tb_axi.v"   "$ROOT/tb"
cov reset tb_reset "$ROOT/tb/tb_reset.v" "$ROOT/tb"
# per-type totals for rtl/, merging the same point across testbenches (hierarchy field removed)
for t in line branch expr toggle; do
    verilator_coverage --filter-type $t --write "$d/t_$t.dat" "$d"/*/coverage.dat > /dev/null
    awk -v t=$t '/^C / && /\/rtl\// { n=$NF; k=$0; sub(/ [0-9]+$/,"",k); sub(/\001h\002[^\001\047]*/,"",k); c[k]+=n }
        END { for (k in c) { tot++; if (c[k]>0) hit++ } printf "%-6s points %d/%d (%.1f%%)\n", t, hit, tot, 100*hit/tot }' "$d/t_$t.dat"
done | tee "$d/summary.txt"
