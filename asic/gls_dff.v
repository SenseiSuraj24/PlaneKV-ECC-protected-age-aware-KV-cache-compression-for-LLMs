// Gate-level simulation flip-flops with a defined power-up value (INIT: 0, 1 or random), standing in for
// sky130_fd_sc_hd__dfxtp_*. Real silicon powers up to 0 or 1; the library model starts at X, and X
// spreading through mux/XOR logic fails a netlist that is otherwise correct.
`timescale 1ns/1ps
module pk_gls_dff (output reg Q, input D, input CLK);
`ifdef INIT_ONE
    initial Q = 1'b1;
`elsif INIT_RANDOM
    initial Q = $random;
`else
    initial Q = 1'b0;
`endif
    always @(posedge CLK) Q <= #1 D;
endmodule
module sky130_fd_sc_hd__dfxtp_1 (output Q, input D, input CLK); pk_gls_dff f (.Q(Q), .D(D), .CLK(CLK)); endmodule
module sky130_fd_sc_hd__dfxtp_2 (output Q, input D, input CLK); pk_gls_dff f (.Q(Q), .D(D), .CLK(CLK)); endmodule
module sky130_fd_sc_hd__dfxtp_4 (output Q, input D, input CLK); pk_gls_dff f (.Q(Q), .D(D), .CLK(CLK)); endmodule
