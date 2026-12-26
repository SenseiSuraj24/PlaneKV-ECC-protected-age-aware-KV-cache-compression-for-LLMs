# OpenROAD-Flow-Scripts design config. Paths are relative to this file.
PLANEKV_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))..)
export DESIGN_NICKNAME = planekv
export DESIGN_NAME = pk_top
export PLATFORM = sky130hd
export VERILOG_FILES = $(wildcard $(PLANEKV_ROOT)/rtl/*.v)
export SDC_FILE = $(PLANEKV_ROOT)/asic/constraint.sdc
export CORE_UTILIZATION = 35
export PLACE_DENSITY_LB_ADDON = 0.20
export TNS_END_PERCENT = 100
export ABC_AREA = 1
# Do not remove: the sky130hd adder mapping (yosys extract_fa) miscompiled this design. The netlist built
# with it failed gate-level simulation; without it, it passes (see asic/run_signoff.sh).
export ADDER_MAP_FILE :=
export POST_DETAIL_ROUTE_TCL := $(PLANEKV_ROOT)/asic/antenna_repair.tcl
