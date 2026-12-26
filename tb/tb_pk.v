`timescale 1ns/1ps
module tb_pk;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    reg         s_valid = 0; wire s_ready; reg [15:0] s_data = 0; reg [2:0] s_id = 0;
    reg         rq_valid = 0; wire rq_ready; reg [2:0] rq_id = 0, rq_age = 0; reg [1:0] rq_cmd = 0;
    wire        m_valid; reg m_ready = 0; wire [15:0] m_data; wire m_last; wire [3:0] m_status;
    reg  [5:0]  awaddr = 0; reg awvalid = 0; wire awready;
    reg  [31:0] wdata = 0;  reg wvalid = 0;  wire wready;
    wire [1:0]  bresp; wire bvalid; reg bready = 1;
    reg  [5:0]  araddr = 0; reg arvalid = 0; wire arready;
    wire [31:0] rdata; wire [1:0] rresp; wire rvalid; reg rready = 1;
    wire        busy;

    pk_top dut (.clk(clk), .rst_n(rst_n),
        .s_valid(s_valid), .s_ready(s_ready), .s_data(s_data), .s_id(s_id),
        .rq_valid(rq_valid), .rq_ready(rq_ready), .rq_id(rq_id), .rq_age(rq_age), .rq_cmd(rq_cmd),
        .m_valid(m_valid), .m_ready(m_ready), .m_data(m_data), .m_last(m_last), .m_status(m_status),
        .awaddr(awaddr), .awvalid(awvalid), .awready(awready), .wdata(wdata), .wvalid(wvalid), .wready(wready),
        .bresp(bresp), .bvalid(bvalid), .bready(bready),
        .araddr(araddr), .arvalid(arvalid), .arready(arready), .rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(rready),
        .busy(busy));

    integer errors = 0, checks = 0, i, tmo;
    reg [31:0] lfsr = 32'hACE1_2468;
    always @(posedge clk) lfsr <= {lfsr[30:0], lfsr[31]^lfsr[21]^lfsr[1]^lfsr[0]};

    task wait_idle;
        begin
            tmo = 0;
            @(negedge clk);
            while (busy && tmo < 2000) begin @(negedge clk); tmo = tmo + 1; end
            if (tmo >= 2000) begin $display("TIMEOUT waiting idle"); errors = errors + 1; end
        end
    endtask

    task do_write(input [2:0] id, input [255:0] tile);
        integer b;
        reg done;
        begin
            for (b = 0; b < 16; b = b + 1) begin
                if (lfsr[4:2] == 3'd0) begin @(negedge clk); s_valid = 0; end   // random bubble
                done = 0; tmo = 0;
                while (!done && tmo < 2000) begin
                    @(negedge clk);
                    s_valid = 1; s_data = tile[16*b +: 16]; s_id = id;
                    #4; done = s_ready; tmo = tmo + 1;
                end
                if (!done) begin $display("TIMEOUT write beat %0d", b); errors = errors + 1; end
            end
            @(negedge clk); s_valid = 0;
            wait_idle;
        end
    endtask

    task do_read(input [2:0] id, input [2:0] age, input [1:0] cmd, input [255:0] exp, input [3:0] exp_st);
        integer b;
        reg done;
        reg [255:0] got;
        begin
            done = 0; tmo = 0;
            while (!done && tmo < 2000) begin
                @(negedge clk);
                rq_valid = 1; rq_id = id; rq_age = age; rq_cmd = cmd;
                #4; done = rq_ready; tmo = tmo + 1;
            end
            @(negedge clk); rq_valid = 0;
            if (cmd != 2'd2) begin
                got = 256'd0; b = 0; tmo = 0;
                while (b < 16 && tmo < 2000) begin
                    m_ready = lfsr[2] | lfsr[5];
                    #4;
                    if (m_valid && m_ready) begin
                        got[16*b +: 16] = m_data;
                        if (m_last !== (b == 15)) begin $display("m_last wrong at beat %0d", b); errors = errors + 1; end
                        if (m_status !== exp_st) begin
                            $display("STATUS mismatch id=%0d age=%0d cmd=%0d beat=%0d got=%h exp=%h", id, age, cmd, b, m_status, exp_st);
                            errors = errors + 1;
                        end
                        b = b + 1;
                    end
                    @(negedge clk); tmo = tmo + 1;
                end
                if (b < 16) begin $display("TIMEOUT read beats id=%0d got %0d", id, b); errors = errors + 1; end
                m_ready = 0;
                checks = checks + 1;
                if (got !== exp) begin
                    $display("DATA mismatch id=%0d age=%0d cmd=%0d\n  got=%h\n  exp=%h", id, age, cmd, got, exp);
                    errors = errors + 1;
                end
            end
            wait_idle;
        end
    endtask

    task csr_wr(input [5:0] a, input [31:0] d);
        begin
            @(negedge clk);
            awaddr = a; awvalid = 1; wdata = d; wvalid = 1;
            tmo = 0;
            while (!(bvalid) && tmo < 200) begin @(negedge clk); tmo = tmo + 1; end
            awvalid = 0; wvalid = 0;
            @(negedge clk);
            if (tmo >= 200) begin $display("CSR write timeout"); errors = errors + 1; end
        end
    endtask

    task csr_rd_chk(input [5:0] a, input [31:0] exp);
        begin
            @(negedge clk);
            araddr = a; arvalid = 1; tmo = 0;
            while (!rvalid && tmo < 200) begin @(negedge clk); tmo = tmo + 1; end
            arvalid = 0;
            checks = checks + 1;
            if (rdata !== exp) begin
                $display("CSR mismatch addr=%h got=%0d exp=%0d", a, rdata, exp); errors = errors + 1;
            end
            @(negedge clk);
        end
    endtask

    task do_inject(input [6:0] addr, input [21:0] mask);
        begin
            csr_wr(6'h28, {25'd0, addr});
            csr_wr(6'h2C, {10'd0, mask});
            csr_wr(6'h30, 32'd1);
            tmo = 0;
            repeat (4) @(negedge clk);
            csr_rd_chk(6'h04, 32'd0);        // not busy, injection retired
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);
`include "vectors.vh"
        if (errors == 0) $display("PASS: %0d checks, 0 errors", checks);
        else             $display("FAIL: %0d errors in %0d checks", errors, checks);
        $finish;
    end
    initial begin #200000000; $display("GLOBAL TIMEOUT"); $finish; end
endmodule
