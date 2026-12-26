## Basys 3 (xc7a35tcpg236-1). Verify pins against Digilent's Basys-3-Master.xdc before building.
set_property -dict {PACKAGE_PIN W5  IOSTANDARD LVCMOS33} [get_ports CLK100MHZ]
create_clock -period 10.0 [get_ports CLK100MHZ]
set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33} [get_ports {btn[0]}] ;# BTNC: write test tile
set_property -dict {PACKAGE_PIN T18 IOSTANDARD LVCMOS33} [get_ports {btn[1]}] ;# BTNU: reset
set_property -dict {PACKAGE_PIN W19 IOSTANDARD LVCMOS33} [get_ports {btn[2]}] ;# BTNL: read back
set_property -dict {PACKAGE_PIN T17 IOSTANDARD LVCMOS33} [get_ports {btn[3]}] ;# BTNR: inject 1-bit fault
set_property -dict {PACKAGE_PIN V17 IOSTANDARD LVCMOS33} [get_ports {sw[0]}]
set_property -dict {PACKAGE_PIN V16 IOSTANDARD LVCMOS33} [get_ports {sw[1]}]
set_property -dict {PACKAGE_PIN W16 IOSTANDARD LVCMOS33} [get_ports {sw[2]}]
set_property -dict {PACKAGE_PIN W17 IOSTANDARD LVCMOS33} [get_ports {sw[3]}]
set_property -dict {PACKAGE_PIN U16 IOSTANDARD LVCMOS33} [get_ports {led[0]}] ;# corrected
set_property -dict {PACKAGE_PIN E19 IOSTANDARD LVCMOS33} [get_ports {led[1]}] ;# degraded
set_property -dict {PACKAGE_PIN U19 IOSTANDARD LVCMOS33} [get_ports {led[2]}] ;# uncorrectable
set_property -dict {PACKAGE_PIN V19 IOSTANDARD LVCMOS33} [get_ports {led[3]}] ;# match
