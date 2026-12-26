# Non-project batch build of fpga_top.
#   Basys 3 (bitstream):  vivado -mode batch -source fpga/build.tcl
#   Arty A7 (bitstream):  vivado -mode batch -source fpga/build.tcl -tclargs xc7a35ticsg324-1L
#   Dry run on another installed part (no pin constraints, no bitstream):
#                         vivado -mode batch -source fpga/build.tcl -tclargs xc7z010clg400-1
# Outputs: fpga/build/<part>/
set root    [file normalize [file join [file dirname [info script]] ..]]
set board   xc7a35tcpg236-1        ;# Basys 3
set arty    xc7a35ticsg324-1L      ;# Arty A7-35
set part    [expr {[llength $argv] > 0 ? [lindex $argv 0] : $board}]
set out     [file join $root fpga build $part]
# pin file for a supported board, empty for a dry run
set pins    [expr {$part eq $board ? "basys3.xdc" : $part eq $arty ? "arty_a7.xdc" : ""}]

if {[llength [get_parts -quiet $part]] == 0} {
    puts "ERROR: part $part is not installed. For Basys 3 / Arty A7 add 'Artix-7' device support\
          (Vivado: Help > Add Design Tools or Devices)."
    exit 1
}
file mkdir $out

read_verilog [concat [glob [file join $root rtl *.v]] [list [file join $root fpga fpga_top.v]]]
if {$pins ne ""} {
    read_xdc [file join $root fpga $pins]
} else {
    puts "DRY RUN on $part: clock constraint only, no pins, no bitstream."
    set xdc [file join $out clock_only.xdc]
    set f [open $xdc w]
    puts $f "create_clock -period 10.0 \[get_ports CLK100MHZ\]"
    close $f
    read_xdc $xdc
}

synth_design -top fpga_top -part $part
if {$pins ne ""} {
    # from Digilent's Basys-3-Master.xdc (3.3 V bank 0 on both boards); avoids DRC CFGBVS-1
    set_property CONFIG_VOLTAGE 3.3 [current_design]
    set_property CFGBVS VCCO [current_design]
}
write_checkpoint -force [file join $out post_synth.dcp]
report_utilization    -file [file join $out util_synth.rpt]
report_ram_utilization -file [file join $out ram.rpt]
write_verilog -force -mode funcsim [file join $out fpga_top_funcsim.v]

opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force [file join $out post_route.dcp]

report_timing_summary -delay_type min_max -max_paths 10 -file [file join $out timing.rpt]
report_utilization -file [file join $out util.rpt]
report_drc         -file [file join $out drc.rpt]
report_methodology -file [file join $out methodology.rpt]
report_route_status -file [file join $out route_status.rpt]

set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "RESULT part=$part WNS=$wns WHS=$whs"
if {$wns < 0 || $whs < 0} {
    puts "ERROR: timing not met; no bitstream written."
    exit 1
}
if {$pins ne ""} {
    write_bitstream -force [file join $out fpga_top.bit]
    puts "RESULT bitstream=[file join $out fpga_top.bit]"
}
exit 0
