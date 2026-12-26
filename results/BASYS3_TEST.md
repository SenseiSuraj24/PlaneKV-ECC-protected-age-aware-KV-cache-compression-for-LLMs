# Basys 3 build and test
Vivado: new RTL project, part xc7a35tcpg236-1. Add rtl/*.v and fpga/fpga_top.v (top = fpga_top, DEBOUNCE default), constraints fpga/basys3.xdc.
Run synthesis, implementation, bitstream; program via Hardware Manager. Check timing summary (WNS >= 0).
Expected LEDs (led3..led0 = match, uncorrectable, degraded, corrected):
1. BTNU (reset), SW=0000, BTNC (write), BTNL (read)  -> 1000
2. BTNR (inject fault), BTNL (read)                  -> 1001 (corrected, data still matches)
3. SW=1000, BTNC, BTNL (old age, fewer planes)      -> 1000 (masked match)
4. SW=0010 (random-like tile), BTNC, BTNL           -> 1000
5. SW=0001 (constant tile), BTNC, BTNL              -> 1000
