#!/bin/bash
# Gate-level simulation, Magic DRC and Netgen LVS of the ORFS result. Run asic/run_flow.sh first.
# Needs openroad, magic, netgen, iverilog on PATH and PDK_ROOT pointing at the directory holding sky130A/.
# PYTHON may name a python3 with numpy.
# Usage: asic/run_signoff.sh [gls|drc|lvs|all]      Output: asic/work/signoff/
set -eo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
: "${PDK_ROOT:?set PDK_ROOT to the directory that contains sky130A/}"
OPENROAD_EXE=${OPENROAD_EXE:-$(command -v openroad)}
R=$ROOT/asic/work/results/sky130hd/planekv/base
CELLS=$PDK_ROOT/sky130A/libs.ref/sky130_fd_sc_hd
OUT=$ROOT/asic/work/signoff; mkdir -p "$OUT"
what=${1:-all}

gls() {  # gate-level simulation of the final netlist against the model vectors (functional, no SDF timing)
    local d=$OUT/gls; mkdir -p "$d"
    # copy of the cell library without the dfxtp models; asic/gls_dff.v supplies them with a defined start value
    awk '/^module sky130_fd_sc_hd__dfxtp_[124] \(/{skip=1} !skip{print} skip && /^endmodule/{skip=0}' \
        "$CELLS/verilog/sky130_fd_sc_hd.v" > "$d/cells.v"
    for init in INIT_ZERO INIT_ONE INIT_RANDOM; do
        for seed in 1 2 3 4 5 6 7 8; do
            local s=$d/$init/seed$seed; mkdir -p "$s"
            "${PYTHON:-python3}" "$ROOT/model/gen_vectors.py" "$seed" 700 "$s/vectors.vh" > "$s/gen.out"
            cp "$ROOT/tb/tb_pk.v" "$s/"
            ( cd "$s"
              iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY='#1' -D$init -I . -o sim.vvp tb_pk.v "$R/6_final.v" \
                  "$ROOT/asic/gls_dff.v" "$CELLS/verilog/primitives.v" "$d/cells.v" 2> compile.log
              vvp sim.vvp > run.out )
            echo "gate-level $init seed $seed: $(grep -E '^(PASS|FAIL)|TIMEOUT' "$s/run.out" | head -1)"
        done
    done | tee "$d/summary.txt"
    ! grep -qvE ': PASS' "$d/summary.txt"
}

drc() {  # Magic full DRC on the merged GDS
    local d=$OUT/drc; mkdir -p "$d"; cd "$d"
    cat > drc.tcl <<TCL
gds read $R/6_final.gds
load pk_top
select top cell
drc euclidean on
drc style drc(full)
drc check
drc catchup
set total 0
set f [open drc_errors.txt w]
foreach {rule boxes} [drc listall why] {
    set n [llength \$boxes]
    puts \$f "\$n  \$rule"
    incr total \$n
}
puts \$f "TOTAL \$total"
close \$f
quit -noprompt
TCL
    magic -dnull -noconsole -rcfile "$PDK_ROOT/sky130A/libs.tech/magic/sky130A.magicrc" drc.tcl > magic.log 2>&1
    sort -rn drc_errors.txt | head -15
}

lvs() {  # extract a netlist from the layout with Magic and compare it with the powered netlist in Netgen
    local d=$OUT/lvs; mkdir -p "$d"; cd "$d"
    cat > pwr.tcl <<TCL
read_db $R/6_final.odb
write_verilog -include_pwr_gnd pk_top_powered.v
exit
TCL
    "$OPENROAD_EXE" -no_splash pwr.tcl > openroad.log 2>&1
    cat > ext.tcl <<TCL
gds read $R/6_final.gds
load pk_top
select top cell
extract do local
extract no capacitance
extract no resistance
extract all
ext2spice lvs
ext2spice -o pk_top_layout.spice
quit -noprompt
TCL
    magic -dnull -noconsole -rcfile "$PDK_ROOT/sky130A/libs.tech/magic/sky130A.magicrc" ext.tcl > magic.log 2>&1
    # the library writes the antenna diode as a D device, Magic extracts it as an X device: use one notation
    sed -E 's/^D0 (VNB DIODE sky130_fd_pr__diode_pw2nd_05v5) pj=([^ ]+) (area=.*)$/X0 \1 perim=\2 \3/' \
        "$CELLS/spice/sky130_fd_sc_hd.spice" > cells_lvs.spice
    cat > lvs.tcl <<TCL
set layout  [readnet spice pk_top_layout.spice]
set source  [readnet spice cells_lvs.spice]
readnet verilog pk_top_powered.v \$source
lvs "\$layout pk_top" "\$source pk_top" $PDK_ROOT/sky130A/libs.tech/netgen/sky130A_setup.tcl lvs_report.txt
quit
TCL
    netgen -batch source lvs.tcl > netgen.log 2>&1 || true
    grep -q 'Circuits match uniquely' lvs_report.txt || echo 'LVS FAILED'
    grep -E 'Circuits match|do not match|Netlists|Final result|Property errors|Device classes|Cells? have' lvs_report.txt | tail -8
}

case $what in
    gls) gls ;; drc) (drc) ;; lvs) (lvs) ;;
    all) gls; (drc); (lvs) ;;
    *) echo "unknown: $what"; exit 1 ;;
esac
