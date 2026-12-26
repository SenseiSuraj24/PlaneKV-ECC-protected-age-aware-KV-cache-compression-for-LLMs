`timescale 1ns/1ps
module tb_fpga;
    reg clk = 0; always #5 clk = ~clk;
    reg [3:0] btn = 0, sw = 0; wire [3:0] led;
    fpga_top #(.DEBOUNCE(3)) dut (.CLK100MHZ(clk), .btn(btn), .sw(sw), .led(led));
    integer errors = 0;
    task press(input integer which);
        begin btn[which] = 1; repeat (12) @(posedge clk); btn[which] = 0; repeat (12) @(posedge clk); end
    endtask
    task settle; begin repeat (400) @(posedge clk); end endtask
    task expect_led(input [3:0] e, input [127:0] name);
        begin if (led !== e) begin $display("FAIL %0s: led=%b expected %b", name, led, e); errors = errors + 1; end
              else $display("ok   %0s: led=%b", name, led); end
    endtask
    initial begin
        repeat (30) @(posedge clk);
        press(1); settle;                                   // reset button
        sw = 4'b0000; press(0); settle;                     // write key-like tile
        press(2); settle; expect_led(4'b1000, "read exact");
        press(3); settle;                                   // flip one stored bit
        press(2); settle; expect_led(4'b1001, "read after 1-bit fault (corrected)");
        sw = 4'b1000; press(0); settle;                     // rewrite, then read at old age (12 planes kept)
        sw = 4'b1000; press(2); settle; expect_led(4'b1000, "read old age, masked match");
        sw = 4'b0010; press(0); settle; sw = 4'b0010; press(2); settle; expect_led(4'b1000, "random-pattern tile exact");
        sw = 4'b0001; press(0); settle; press(2); settle;   expect_led(4'b1000, "constant tile");
        if (errors == 0) $display("FPGA WRAPPER PASS"); else $display("FPGA WRAPPER FAIL (%0d)", errors);
        $finish;
    end
endmodule
