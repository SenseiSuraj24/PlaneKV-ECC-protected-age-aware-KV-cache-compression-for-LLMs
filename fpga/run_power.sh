#!/usr/bin/env bash
# Vivado power ESTIMATES (not measurements) for the Basys 3 part. Needs fpga/build.tcl to have run.
#   demo: routed fpga_top, default (vectorless) switching activity
#   core: pk_top routed out-of-context at 100 MHz, activity from simulating seed-1 vectors on the routed netlist
set -eo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
XR=${XILINX_ROOT:-$HOME/Desktop/2026.1}
source "$XR/Vivado/settings64.sh"
d=$ROOT/fpga/build/power; mkdir -p "$d"; cd "$d"

cat > impl.tcl <<TCL
open_checkpoint {$ROOT/fpga/build/xc7a35tcpg236-1/post_route.dcp}
report_power -file power_demo.rpt
close_design
read_verilog [glob {$ROOT/rtl/*.v}]
set f [open clk.xdc w]; puts \$f "create_clock -period 10.0 \[get_ports clk\]"; close \$f
read_xdc clk.xdc
synth_design -top pk_top -part xc7a35tcpg236-1 -mode out_of_context
opt_design
place_design
route_design
puts "RESULT core WNS=[get_property SLACK [get_timing_paths -setup]]"
report_utilization -file util_core.rpt
write_checkpoint -force core_routed.dcp
write_verilog -force -mode funcsim core_netlist.v
TCL
vivado -mode batch -nojournal -log impl.log -source impl.tcl > impl.out || { grep '^ERROR' impl.out; exit 1; }
grep '^RESULT' impl.out

# seed-1 vectors; hold reset past the 100 ns global set/reset of the netlist models
cp "$ROOT/fpga/build/sim/seed1/vectors.vh" .
sed 's/repeat (4) @(negedge clk);$/repeat (20) @(negedge clk);/' "$ROOT/tb/tb_pk.v" > tb_pk.v
xvlog -i "$d" core_netlist.v tb_pk.v "$XILINX_VIVADO/data/verilog/src/glbl.v" > xvlog.out
xelab tb_pk glbl -L unisims_ver -timescale 1ns/1ps -debug typical -s snap > xelab.out
cat > saif.tcl <<TCL
open_saif core.saif
log_saif [get_objects -r /tb_pk/dut/*]
run all
close_saif
quit
TCL
xsim snap -tclbatch saif.tcl > xsim.out
grep -E '^(PASS|FAIL)|TIMEOUT' xsim.out

cat > power.tcl <<TCL
open_checkpoint core_routed.dcp
read_saif -strip_path tb_pk/dut core.saif
report_power -file power_core.rpt
TCL
vivado -mode batch -nojournal -log power.log -source power.tcl > power.out || { grep '^ERROR' power.out; exit 1; }
grep -iE 'saif|nets matched|matched' power.out | grep -vE '^#' | head
for f in demo core; do
    echo "== $f"
    grep -E '^\| (Total On-Chip Power|Dynamic|Device Static|Confidence Level|Junction Temperature)|^\| (Clocks|Slice Logic|Signals|DSPs|I/O|Block RAM) ' power_$f.rpt
done
