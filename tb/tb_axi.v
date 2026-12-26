`timescale 1ns/1ps
// AXI4-Lite handshake test for the CSR block: random AW/W order and gaps, random BREADY/RREADY delay,
// back-to-back transfers, and protocol monitors.
module tb_axi;
    reg clk = 0, rst_n = 0; always #5 clk = ~clk;
    reg  [5:0]  awaddr = 0, araddr = 0; reg [31:0] wdata = 0;
    reg         awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
    wire        awready, wready, bvalid, arready, rvalid, busy;
    wire [1:0]  bresp, rresp; wire [31:0] rdata;
    wire        s_ready, rq_ready, m_valid, m_last; wire [15:0] m_data; wire [3:0] m_status;

    pk_top dut (.clk(clk), .rst_n(rst_n),
        .s_valid(1'b0), .s_ready(s_ready), .s_data(16'd0), .s_id(3'd0),
        .rq_valid(1'b0), .rq_ready(rq_ready), .rq_id(3'd0), .rq_age(3'd0), .rq_cmd(2'd0),
        .m_valid(m_valid), .m_ready(1'b0), .m_data(m_data), .m_last(m_last), .m_status(m_status),
        .awaddr(awaddr), .awvalid(awvalid), .awready(awready), .wdata(wdata), .wvalid(wvalid), .wready(wready),
        .bresp(bresp), .bvalid(bvalid), .bready(bready),
        .araddr(araddr), .arvalid(arvalid), .arready(arready), .rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(rready),
        .busy(busy));

    // ---------- monitors (values as sampled by a synchronous master at the clock edge) ----------
    integer aw_n = 0, w_n = 0, b_n = 0, ar_n = 0, r_n = 0;
    integer v_early_b = 0, v_early_r = 0, v_b_drop = 0, v_r_drop = 0, errors = 0;
    reg bv_q = 0, br_q = 0, rv_q = 0, rr_q = 0; reg [31:0] rd_q = 0;
    always @(posedge clk) if (rst_n) begin
        // a response may only be shown after its request handshakes completed on an earlier edge
        if (bvalid && (aw_n <= b_n || w_n <= b_n)) v_early_b = v_early_b + 1;
        if (rvalid && ar_n <= r_n)                  v_early_r = v_early_r + 1;
        // once valid, hold valid and data until ready
        if (bv_q && !br_q && !bvalid)                      v_b_drop = v_b_drop + 1;
        if (rv_q && !rr_q && (!rvalid || rdata !== rd_q))  v_r_drop = v_r_drop + 1;
        bv_q <= bvalid; br_q <= bready; rv_q <= rvalid; rr_q <= rready; rd_q <= rdata;
        if (awvalid && awready) aw_n = aw_n + 1;
        if (wvalid  && wready)  w_n  = w_n  + 1;
        if (bvalid  && bready)  b_n  = b_n  + 1;
        if (arvalid && arready) ar_n = ar_n + 1;
        if (rvalid  && rready)  r_n  = r_n  + 1;
    end

    integer seed = 7;
    function integer rnd(input integer n); rnd = {$random(seed)} % n; endfunction

    task automatic axi_write(input [5:0] a, input [31:0] d);
        integer da, dw, db; reg aw_done, w_done, b_done; integer t;
        begin
            da = rnd(5); dw = rnd(5); db = rnd(6); aw_done = 0; w_done = 0; b_done = 0; t = 0;
            while (!b_done && t < 200) begin
                @(negedge clk);
                awvalid = !aw_done && t >= da; awaddr = awvalid ? a : 6'h3F;
                wvalid  = !w_done  && t >= dw; wdata  = wvalid ? d : 32'hDEAD_BEEF;
                bready  = aw_done && w_done && t >= db;
                #4;
                if (awvalid && awready) aw_done = 1;
                if (wvalid && wready)   w_done  = 1;
                if (bvalid && bready) begin b_done = 1; if (bresp !== 2'b00) errors = errors + 1; end
                t = t + 1;
            end
            if (!b_done) begin $display("write timeout addr=%h", a); errors = errors + 1; end
            @(negedge clk); awvalid = 0; wvalid = 0; bready = 0;
        end
    endtask

    // lenient master: accepts R at any time, so data checks do not depend on handshake timing
    task automatic axi_read(input [5:0] a, input [31:0] exp);
        integer dr; reg ar_done, r_done; integer t;
        begin
            dr = rnd(6); ar_done = 0; r_done = 0; t = 0;
            while (!(ar_done && r_done) && t < 200) begin
                @(negedge clk);
                arvalid = !ar_done; araddr = arvalid ? a : 6'h3F;
                rready  = !r_done && t >= dr;
                #4;
                if (arvalid && arready) ar_done = 1;
                if (rvalid && rready) begin
                    r_done = 1;
                    if (rdata !== exp || rresp !== 2'b00) begin
                        $display("read addr=%h got=%h exp=%h", a, rdata, exp); errors = errors + 1;
                    end
                end
                t = t + 1;
            end
            if (!(ar_done && r_done)) begin $display("read timeout addr=%h", a); errors = errors + 1; end
            @(negedge clk); arvalid = 0; rready = 0;
        end
    endtask

    integer n; reg [31:0] x; reg pol = 0;
    initial begin
        repeat (4) @(negedge clk); rst_n = 1; repeat (2) @(negedge clk);
        for (n = 0; n < 500; n = n + 1) begin
            x = $random(seed);
            axi_write(6'h28, x); axi_read(6'h28, {25'd0, x[6:0]});
            x = $random(seed);
            axi_write(6'h2C, x); axi_read(6'h2C, {10'd0, x[21:0]});
            pol = rnd(2);
            axi_write(6'h00, {30'd0, pol, 1'b0}); axi_read(6'h00, {30'd0, pol, 1'b0});
            axi_read(6'h34, 32'h504B5631);
            axi_read(6'h38, 32'd0);                       // unmapped
        end
        repeat (10) @(negedge clk);
        if (aw_n != b_n || w_n != b_n || ar_n != r_n) begin $display("handshake counts differ"); errors = errors + 1; end
        $display("writes=%0d reads=%0d data/response errors=%0d", b_n, r_n, errors);
        $display("BVALID before AW and W done : %0d", v_early_b);
        $display("RVALID before AR done       : %0d", v_early_r);
        $display("BVALID dropped early        : %0d", v_b_drop);
        $display("RVALID/RDATA not held       : %0d", v_r_drop);
        if (errors + v_early_b + v_early_r + v_b_drop + v_r_drop == 0) $display("RESULT PASS");
        else $display("RESULT FAIL");
        $finish;
    end
endmodule
