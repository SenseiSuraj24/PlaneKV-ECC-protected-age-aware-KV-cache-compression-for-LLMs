# PlaneKV - precision-elastic, ECC-protected KV-cache tile store (RTL -> sky130 layout)

Motivation: LLM KV caches dominate memory (tens of GB per long-context request) while DRAM/HBM is scarce and expensive.
PlaneKV stores 16-token x 1-channel BF16 tiles as bit-planes; older tiles are read back with fewer planes (age -> planes policy ROM; all non-constant planes stay stored),
every stored word is SECDED(22,16) protected, and errors in low-significance planes are handled differently
(plane zeroed + "degraded" flag) from errors in sign/exponent planes or headers ("uncorrectable").
AXI4-Lite CSRs expose counters and fault injection.

## Layout
- `model/` bit-exact Python model and test-vector generator
- `rtl/` pk_ecc, pk_core (FSM, 76 slot words in two pools), pk_csr (AXI4-Lite), pk_top
- `tb/` self-checking testbenches (core regression, FPGA wrapper)
- `fpga/` demo wrapper, Basys 3 and Arty A7 XDC, Vivado scripts, `VERIFICATION_REPORT.md` (Basys 3 built and board-tested; Arty A7 not built)
- `asic/` OpenROAD-Flow-Scripts config (sky130hd, 10 ns clock), render script
- `results/` GDSII, netlist, layout PNG (from the RTL before the 2026-12-25 AXI fix); `results/fpga/` Basys 3 bitstream and Vivado reports

## Measured results (this workspace)
- RTL regression: seeds 1-8 x 700 ops vs the Python model, ~4,400 checks, 0 errors (corrected/degraded/uncorrectable/miss/drop paths all hit).
- FPGA wrapper sim (debounce shortened): PASS incl. 1-bit injected fault -> corrected LED.
- Code coverage (simulation, `tb/run_coverage.sh`): line 98.0%, branch 99.0%, expression 100%, toggle 84.5%.
- ORFS sky130hd, 100 MHz (place and route only, **not signoff-clean**, see below): WNS 0.00 / TNS 0.00 (worst slack 0.60 ns), detailed routing 0 violations,
  design area 147,759 um^2 at 43% utilization, total power ~72 mW (default activity), ~2,470 flops.

## Honest limitations
- Age-based demotion is applied on reads only: the RTL does not free storage as a tile ages.
- Data study used a **synthetic** KV proxy (real model data was unreachable). Lossless plane packing gives ~no gain;
  capacity gain (~1.3-1.6x) comes from age-based demotion, at attention-output error ~4% (12 planes) to ~16% (10 planes) on the proxy.
- Novelty is only plausible for the combination; related work exists (e.g. TRACE/CXL-NDP, IBEX). Do your own literature pass.
- **ASIC signoff is not clean; the layout is not ready to fabricate.** Netgen LVS failed (top-level pin matching).
  Magic DRC reported 198 markers (`licon.8a`), not yet analysed. Gate-level simulation of the netlist has not run
  successfully. A rebuild with the fixed RTL did not finish routing.
- The area is large because storage is flip-flops (no SRAM macros).
- An AXI4-Lite read-channel bug (RVALID raised before the AR handshake completed) was fixed in `rtl/pk_csr.v` on 2026-12-25
  (change: `fpga/pk_csr_rvalid_fix.patch`). The ASIC results in `results/` predate the fix and have not been regenerated.
- The board test covers one tile ID and a 1-bit fault only; degraded and uncorrectable paths are tested in simulation only.
- Layout PNG shows placed-and-routed metal; the empty lower-right is unused core area.

## FPGA results (Vivado 2026.1, Basys 3)
- 100 MHz: WNS 0.162 ns; 1,245 LUTs, 534 flip-flops, 0 BRAM, 2 DSP48.
- Exhaustive SECDED test (all data words, all 1-bit and 2-bit errors) and 282 mid-operation reset trials: PASS.
- Estimated power (Vivado, not measured): core dynamic ~12 mW at 100 MHz under a simulated workload; ~68-72 mW device static on top.

## Reproduce
`iverilog` regression: `python3 model/gen_vectors.py <seed> 700 tb/vectors.vh` then compile `tb/tb_pk.v` + `rtl/*.v` (recompile per seed).
ASIC: `ORFS_DIR=<OpenROAD-flow-scripts> asic/run_flow.sh finish`; render: `python3 asic/render_layout.py <gds> <sky130hd.lyp> out.png 2400 full`.
Vivado only: `fpga/run_xsim.sh` (regression), `tb/run_extra_xsim.sh` (ECC, AXI, reset), `vivado -mode batch -source fpga/build.tcl` (bitstream).
