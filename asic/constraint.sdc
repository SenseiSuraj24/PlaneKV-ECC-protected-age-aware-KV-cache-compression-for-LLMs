current_design pk_top
set clk_period 10.0
create_clock -name clk -period $clk_period [get_ports clk]
set_clock_uncertainty 0.2 [get_clocks clk]
set non_clock_inputs [lsearch -inline -all -not -exact [all_inputs] [get_ports clk]]
set_input_delay  2.0 -clock clk $non_clock_inputs
set_output_delay 2.0 -clock clk [all_outputs]
