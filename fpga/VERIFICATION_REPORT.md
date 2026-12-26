# PlaneKV FPGA verification report

Date: 2026-12-25. Tool: Vivado v2026.1 (SW build 6511674), Linux.

## Status

**Basys 3 bitstream built with timing met, loaded onto the board, and reported working by the user.**

| Item | Result |
|---|---|
| Behavioural regression (xsim) | Pass |
| FPGA wrapper simulation (xsim) | Pass |
| Pin check against Digilent master XDC | All match |
| Basys 3 (`xc7a35tcpg236-1`) synthesis, implementation, bitstream | Pass, WNS 0.162 ns |
| Post-synthesis functional simulation (Basys 3 netlist) | Pass |
| Board programming (JTAG, SRAM) | Pass: `xc7a35t_0`, DONE = 1 |
| On-board test | Pass, as reported by the user |

Artix-7 device support was missing on the first attempt and was added by the user. An earlier dry run
on Zynq `xc7z010clg400-1` (WNS 0.245 ns) is superseded by the Basys 3 results below.

## Simulation

Icarus Verilog is not installed, so Vivado xsim was used (`fpga/run_xsim.sh`). Vectors came from
`model/gen_vectors.py`, run with the Python 3.13 and numpy 2.2.2 shipped with Vivado.

| Seed | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | Total |
|---|---|---|---|---|---|---|---|---|---|
| Checks (700 ops each) | 597 | 534 | 549 | 547 | 536 | 622 | 514 | 501 | 4400 |
| Errors | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

`tb/tb_fpga.v` (DEBOUNCE=3), same LED values for the RTL and for the post-synthesis Basys 3 netlist
(`fpga/run_postsynth_sim.sh`):

| Step | led3..0 |
|---|---|
| Read exact | 1000 |
| Read after 1-bit fault | 1001 |
| Read at old age, masked match | 1000 |
| Random-pattern tile | 1000 |
| Constant tile | 1000 |

Result: `FPGA WRAPPER PASS`.

## Pins

Compared with
<https://raw.githubusercontent.com/Digilent/digilent-xdc/master/Basys-3-Master.xdc>:
clk W5; sw V17, V16, W16, W17; led U16, E19, U19, V19; btnC U18, btnU T18, btnL W19, btnR T17.
No mismatch; `basys3.xdc` is unchanged. `build.tcl` also sets `CONFIG_VOLTAGE 3.3` and
`CFGBVS VCCO` for the Basys 3 part, as the master file does.

## Basys 3 implementation

`vivado -mode batch -source fpga/build.tcl`. Bitstream and reports: `results/fpga/`.

| Timing at 100 MHz (post-route) | Value |
|---|---|
| WNS / TNS | 0.162 ns / 0.000 ns (0 of 1556 endpoints failing) |
| WHS / THS | 0.122 ns / 0.000 ns |
| Worst setup path | `rd_base_reg[1]` to `buf_r_reg[150]`, 9.809 ns (74% routing), 10 logic levels |

| Resource | Used | Available |
|---|---|---|
| Slice LUTs | 1245 (66 as distributed RAM) | 20800 |
| Flip-flops | 534 | 41600 |
| Slices | 383 | 8150 |
| Block RAM | 0 | 50 |
| DSP48 | 2 | 90 |
| I/O | 13 | 106 |

* The 76 x 22 slot memory was inferred as distributed RAM.
* Routing: all 1623 routable nets, 0 errors.
* No errors or critical warnings. Warnings: `Synth 8-589` (`!==` treated as `!=`, fpga_top.v:108),
  `Synth 8-7129` (unused `araddr[1:0]`), `Synth 8-3936` (`w_q` trimmed to 22 bits), `Netlist 29-101`.
* DRC: `DPIP-1`, `DPOP-1`, `DPOP-2` (DSP pipelining advice, in the test pattern generator's multiplier).
* Methodology: 12 x `TIMING-18` (no input/output delay constraints on buttons, switches, LEDs).

The setup margin is small (about 1.6% of the period).

## RTL changes

One fix in `rtl/pk_csr.v` (see Additional tests). Added: `tb/tb_ecc.v`, `tb/tb_axi.v`, `tb/tb_reset.v`,
`tb/run_extra_xsim.sh`, `fpga/run_power.sh`, `fpga/build.tcl`, `fpga/run_xsim.sh`, `fpga/run_postsynth_sim.sh`, this report.
Generated output is in `fpga/build/`.

## Limitations

* The data study uses a synthetic KV proxy, not real model data (see `README.md`).
* The wrapper test exercises one tile ID, four data patterns and one single-bit fault. It does not
  exercise degraded or uncorrectable errors on the board.
* Post-synthesis simulation is functional only (no timing back-annotation).

## Programming

The user installed the Xilinx cable drivers (`sudo ./install_drivers`) and replugged the board.
Vivado Hardware Manager then found the board's Digilent cable, device `xc7a35t_0`, and programmed
`fpga_top.bit`: end of startup status HIGH, DONE = 1. This loads the FPGA's volatile configuration
memory, so it is lost at power-off. 

## On-board test

The user ran the five tests on the Basys 3 and reported: "yes perfectly working". This is recorded as
all five matching the expected LEDs; the user did not list the readings one by one.

| Test | Switches (SW3..SW0) | Buttons | Expected led3..0 |
|---|---|---|---|
| 1. Write and read | 0000 | BTNU, BTNC, BTNL | 1000 |
| 2. 1-bit fault | 0000 | BTNR, BTNL | 1001 |
| 3. Old data | 1000 | BTNU, BTNC, BTNL | 1000 |
| 4. Hard-to-compress data | 0010 | BTNU, BTNC, BTNL | 1000 |
| 5. Constant data | 0001 | BTNU, BTNC, BTNL | 1000 |

Tests 3 to 5 add a reset (BTNU) to the steps in `BASYS3_TEST.md`, so that each result is visibly new.

## Additional tests

Run with `tb/run_extra_xsim.sh` (Vivado xsim).

| Test | Before fix | After fix (current `rtl/`) |
|---|---|---|
| ECC: 65536 clean, 1,441,792 1-bit, 15,138,816 2-bit cases (`tb/tb_ecc.v`) | Pass | Pass, 0 failures |
| AXI4-Lite handshakes: 1500 writes, 2500 reads (`tb/tb_axi.v`) | **Fail** (2500 early `RVALID`) | Pass |
| Reset at every cycle offset: 282 trials, 183 while busy (`tb/tb_reset.v`) | Pass | Pass, 0 errors |

### Bug found and fixed: AXI4-Lite read channel

`rtl/pk_csr.v` raised `RVALID` in the same cycle as `ARREADY`, before the AR handshake had completed,
which AXI4 forbids. A master that does not expect a response that early can miss it and hang.
The fix (`fpga/pk_csr_rvalid_fix.patch`) was applied to `rtl/pk_csr.v` with the user's approval; the
patch records the change.

Rerun after the fix: seeds 1-8 (4400 checks, 0 errors), wrapper simulation, the three tests above,
Basys 3 build (WNS 0.162 ns, resource counts unchanged), post-synthesis simulation and power
estimates: all pass. The board was not reprogrammed or retested: the on-board result below is for the
bitstream built before the fix (the demo wrapper never issues AXI reads).
`results/` (GDSII, netlist, ASIC area/timing/power) predates the fix and was not regenerated.

## Power (Vivado estimates, not measurements)

`fpga/run_power.sh`, `xc7a35tcpg236-1`, 100 MHz, Vivado default environment and process settings.
Reports are in `results/fpga/`.

| | Demo (`fpga_top`, as on the board) | Core (`pk_top`, out-of-context) |
|---|---|---|
| Switching activity | Vivado defaults (vectorless) | Simulation of routed netlist, seed-1 workload (SAIF) |
| Total on-chip | 88 mW | 80 mW |
| Dynamic | 17 mW | 12 mW |
| Device static | 72 mW | 68 mW |
| Junction temperature | 25.4 C | 25.4 C |
| Vivado confidence | Low | High |

* Most of the total is static power of the whole FPGA, so it is not a property of this design.
* The two columns differ in design and method and should not be compared directly. For the core, quote the
  dynamic figure.
* SAIF matched 1397 of 2404 nets; Vivado estimates the rest, and takes the clock from the constraint.
* The routed core netlist passed the seed-1 testbench (597 checks, 0 errors, functional, no timing
  back-annotation). Core WNS: 0.570 ns.
* Board power was not measured. The 72 mW ASIC figure in `README.md` is a different technology and method.
