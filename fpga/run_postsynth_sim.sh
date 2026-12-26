#!/usr/bin/env bash
# Post-synthesis functional simulation of fpga_top (DEBOUNCE=3) with tb/tb_fpga.v.
# Usage: fpga/run_postsynth_sim.sh [part]     (default: Basys 3 part)
set -eo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
XR=${XILINX_ROOT:-$HOME/Desktop/2026.1}
PART=${1:-xc7a35tcpg236-1}
source "$XR/Vivado/settings64.sh"
d=$ROOT/fpga/build/postsynth_$PART; mkdir -p "$d"; cd "$d"
cat > synth.tcl <<TCL
read_verilog [concat [glob {$ROOT/rtl/*.v}] [list {$ROOT/fpga/fpga_top.v}]]
synth_design -top fpga_top -part $PART -generic DEBOUNCE=3
write_verilog -force -mode funcsim netlist.v
TCL
vivado -mode batch -nojournal -log synth.log -source synth.tcl > synth.out || { grep '^ERROR' synth.out; exit 1; }
# the netlist has DEBOUNCE already baked in, so drop the testbench's parameter override
sed 's/fpga_top #(\.DEBOUNCE(3)) dut/fpga_top dut/' "$ROOT/tb/tb_fpga.v" > tb_fpga_netlist.v
xvlog netlist.v tb_fpga_netlist.v "$XILINX_VIVADO/data/verilog/src/glbl.v" > xvlog.out
xelab tb_fpga glbl -L unisims_ver -timescale 1ns/1ps -s snap > xelab.out
xsim snap -R > xsim.out
grep -E '^(ok|FAIL)|FPGA WRAPPER' xsim.out
grep -q 'FPGA WRAPPER PASS' xsim.out
