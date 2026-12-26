`timescale 1ns/1ps
// Assert reset at every cycle offset of each operation, then check the design comes back clean:
// idle, counters zero, all ids miss, and all 4 + 2 slots allocatable with exact read-back.
module tb_reset;
    reg clk = 0, rst_n = 0; always #5 clk = ~clk;
    reg         s_valid = 0; wire s_ready; reg [15:0] s_data = 0; reg [2:0] s_id = 0;
    reg         rq_valid = 0; wire rq_ready; reg [2:0] rq_id = 0, rq_age = 0; reg [1:0] rq_cmd = 0;
    wire        m_valid; reg m_ready = 0; wire [15:0] m_data; wire m_last; wire [3:0] m_status;
    reg  [5:0]  awaddr = 0, araddr = 0; reg [31:0] wdata = 0; reg awvalid = 0, wvalid = 0, arvalid = 0;
    wire        awready, wready, bvalid, arready, rvalid, busy;
    wire [1:0]  bresp, rresp; wire [31:0] rdata;

    pk_top dut (.clk(clk), .rst_n(rst_n),
        .s_valid(s_valid), .s_ready(s_ready), .s_data(s_data), .s_id(s_id),
        .rq_valid(rq_valid), .rq_ready(rq_ready), .rq_id(rq_id), .rq_age(rq_age), .rq_cmd(rq_cmd),
        .m_valid(m_valid), .m_ready(m_ready), .m_data(m_data), .m_last(m_last), .m_status(m_status),
        .awaddr(awaddr), .awvalid(awvalid), .awready(awready), .wdata(wdata), .wvalid(wvalid), .wready(wready),
        .bresp(bresp), .bvalid(bvalid), .bready(1'b1),
        .araddr(araddr), .arvalid(arvalid), .arready(arready), .rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(1'b1),
        .busy(busy));

    integer errors = 0, trials = 0, busy_hits = 0;

    function [15:0] word(input [2:0] id, input integer t);
        reg [31:0] h;
        begin
            h = (id * 16 + t + 1) * 32'h9E37_79B1;
            word = (id < 4) ? (16'h4040 ^ (t * 5 + id)) : h[31:16];   // ids 0-3 pool A, 4-6 pool B
        end
    endfunction

    task wait_idle; integer t; begin
        t = 0; @(negedge clk);
        while (busy && t < 500) begin @(negedge clk); t = t + 1; end
        if (t >= 500) begin $display("stuck busy"); errors = errors + 1; end
    end endtask

    task do_write(input [2:0] id); integer b, t; reg done; begin
        for (b = 0; b < 16; b = b + 1) begin
            done = 0; t = 0;
            while (!done && t < 500) begin
                @(negedge clk); s_valid = 1; s_id = id; s_data = word(id, b); #4; done = s_ready; t = t + 1;
            end
        end
        @(negedge clk); s_valid = 0; wait_idle;
    end endtask

    task do_read(input [2:0] id, input [1:0] cmd, input hit); integer b, t; reg done; begin
        done = 0; t = 0;
        while (!done && t < 500) begin
            @(negedge clk); rq_valid = 1; rq_id = id; rq_age = 0; rq_cmd = cmd; #4; done = rq_ready; t = t + 1;
        end
        @(negedge clk); rq_valid = 0; m_ready = 1; b = 0; t = 0;
        while (b < 16 && t < 500) begin
            #4;
            if (m_valid) begin
                if (m_status !== (hit ? 4'h0 : 4'h8) || m_data !== (hit ? word(id, b) : 16'h0)) begin
                    $display("read id=%0d beat=%0d data=%h status=%h", id, b, m_data, m_status); errors = errors + 1;
                end
                b = b + 1;
            end
            @(negedge clk); t = t + 1;
        end
        if (b < 16) begin $display("read timeout id=%0d", id); errors = errors + 1; end
        m_ready = 0; wait_idle;
    end endtask

    task csr_chk(input [5:0] a, input [31:0] exp); integer t; begin
        @(negedge clk); araddr = a; arvalid = 1; t = 0;
        while (!rvalid && t < 50) begin @(negedge clk); t = t + 1; end
        arvalid = 0;
        if (rdata !== exp) begin $display("csr %h got=%0d exp=%0d", a, rdata, exp); errors = errors + 1; end
        @(negedge clk);
    end endtask

    task csr_wr(input [5:0] a, input [31:0] d); integer t; begin
        @(negedge clk); awaddr = a; wdata = d; awvalid = 1; wvalid = 1; t = 0;
        while (!bvalid && t < 50) begin @(negedge clk); t = t + 1; end
        awvalid = 0; wvalid = 0; @(negedge clk);
    end endtask

    task reset_now; begin
        rst_n = 0; s_valid = 0; rq_valid = 0; m_ready = 0; awvalid = 0; wvalid = 0; arvalid = 0;
        repeat (3) @(negedge clk); rst_n = 1; repeat (2) @(negedge clk);
    end endtask

    // run one operation and cut it with reset after `off` cycles
    task trial(input integer kind, input integer off); begin
        reset_now;
        do_write(3'd0); do_write(3'd4);                        // some state to disturb
        fork : op
            begin
                case (kind)
                    0: do_write(3'd1);                          // new tile, pool A
                    1: do_write(3'd5);                          // new tile, pool B
                    2: do_write(3'd0);                          // overwrite
                    3: do_read(3'd4, 2'd0, 1'b1);
                    4: do_read(3'd4, 2'd1, 1'b1);               // read and free
                    5: do_read(3'd0, 2'd2, 1'b1);               // free only (no beats)
                    6: begin csr_wr(6'h28, 32'd3); csr_wr(6'h2C, 32'h20); csr_wr(6'h30, 32'd1); end
                endcase
                wait (0);
            end
            begin
                repeat (off) @(negedge clk);
                if (busy) busy_hits = busy_hits + 1;
            end
        join_any
        disable op;
        reset_now;
        trials = trials + 1;
        check_clean;
    end endtask

    task check_clean; integer i; begin
        if (busy !== 1'b0 || m_valid !== 1'b0) begin $display("not idle after reset"); errors = errors + 1; end
        csr_chk(6'h04, 0); csr_chk(6'h08, 0); csr_chk(6'h0C, 0); csr_chk(6'h10, 0);
        csr_chk(6'h1C, 0); csr_chk(6'h20, 0); csr_chk(6'h24, 0);
        for (i = 0; i < 8; i = i + 1) do_read(i[2:0], 2'd0, 1'b0);
        for (i = 0; i < 6; i = i + 1) do_write(i[2:0]);        // fills 4 x A and 2 x B
        csr_chk(6'h10, 0);
        for (i = 0; i < 6; i = i + 1) do_read(i[2:0], 2'd0, 1'b1);
        do_write(3'd6); csr_chk(6'h10, 1);                     // pool B full: exactly one drop
    end endtask

    integer kind, off;
    initial begin
        repeat (4) @(negedge clk);
        for (kind = 0; kind < 7; kind = kind + 1)
            for (off = 0; off < ((kind == 5 || kind == 6) ? 16 : 50); off = off + 1) trial(kind, off);
        $display("trials=%0d (reset while busy in %0d), errors=%0d", trials, busy_hits, errors);
        if (errors == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
        $finish;
    end
endmodule
