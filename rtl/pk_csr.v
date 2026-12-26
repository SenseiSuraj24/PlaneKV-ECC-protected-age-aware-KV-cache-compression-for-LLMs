// AXI4-Lite slave: counters, policy select, fault injection.  Single outstanding transaction.
//   0x00 CTRL    [0] clear counters (self clearing)  [1] policy table select
//   0x04 STATUS  [0] busy  [1] fault-inject pending
//   0x08 TILES_WR   0x0C TILES_RD   0x10 DROPPED
//   0x14 BYTES_STORED   0x18 BYTES_READ
//   0x1C ECC_CORRECTED  0x20 ECC_DEGRADED  0x24 ECC_UNCORRECTABLE
//   0x28 FI_ADDR   0x2C FI_MASK   0x30 FI_GO (write 1)   0x34 VERSION
module pk_csr #(parameter CNT_W = 32, parameter AW = 7) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [5:0]  awaddr,
    input  wire        awvalid,
    output reg         awready,
    input  wire [31:0] wdata,
    input  wire        wvalid,
    output reg         wready,
    output reg  [1:0]  bresp,
    output reg         bvalid,
    input  wire        bready,
    input  wire [5:0]  araddr,
    input  wire        arvalid,
    output reg         arready,
    output reg  [31:0] rdata,
    output reg  [1:0]  rresp,
    output reg         rvalid,
    input  wire        rready,
    // to core
    output reg         policy_sel,
    output reg         fi_req,
    output reg  [AW-1:0] fi_addr,
    output reg  [21:0] fi_mask,
    input  wire        fi_ack,
    input  wire        busy,
    input  wire        ev_wr, input wire [5:0] ev_wr_words, input wire ev_drop,
    input  wire        ev_rd, input wire [5:0] ev_rd_words,
    input  wire        ev_corr, input wire ev_degr, input wire ev_unc
);
    reg [CNT_W-1:0] c_wr, c_rd, c_drop, c_bst, c_brd, c_corr, c_degr, c_unc;
    reg             clr;

    always @(posedge clk) begin
        if (!rst_n || clr) begin
            c_wr <= 0; c_rd <= 0; c_drop <= 0; c_bst <= 0; c_brd <= 0;
            c_corr <= 0; c_degr <= 0; c_unc <= 0;
        end else begin
            if (ev_wr)   begin c_wr  <= c_wr + 1;  c_bst <= c_bst + {ev_wr_words, 1'b0}; end
            if (ev_rd)   begin c_rd  <= c_rd + 1;  c_brd <= c_brd + {ev_rd_words, 1'b0}; end
            if (ev_drop) c_drop <= c_drop + 1;
            if (ev_corr) c_corr <= c_corr + 1;
            if (ev_degr) c_degr <= c_degr + 1;
            if (ev_unc)  c_unc  <= c_unc + 1;
        end
    end

    // write channel
    reg        aw_got, w_got;
    reg [5:0]  aw_q;
    reg [31:0] w_q;
    always @(posedge clk) begin
        clr <= 1'b0;
        if (!rst_n) begin
            awready <= 1'b0; wready <= 1'b0; bvalid <= 1'b0; bresp <= 2'b00;
            aw_got <= 1'b0; w_got <= 1'b0; policy_sel <= 1'b0; fi_req <= 1'b0;
            fi_addr <= 0; fi_mask <= 0;
        end else begin
            awready <= 1'b0; wready <= 1'b0;
            if (fi_ack) fi_req <= 1'b0;
            if (awvalid && !aw_got && !bvalid && !awready) begin awready <= 1'b1; aw_got <= 1'b1; aw_q <= awaddr; end
            if (wvalid  && !w_got  && !bvalid && !wready)  begin wready  <= 1'b1; w_got  <= 1'b1; w_q  <= wdata;  end
            if (aw_got && w_got && !bvalid) begin
                case (aw_q[5:2])
                    4'h0: begin clr <= w_q[0]; policy_sel <= w_q[1]; end
                    4'ha: fi_addr <= w_q[AW-1:0];
                    4'hb: fi_mask <= w_q[21:0];
                    4'hc: if (w_q[0]) fi_req <= 1'b1;
                    default: ;
                endcase
                bvalid <= 1'b1; bresp <= 2'b00; aw_got <= 1'b0; w_got <= 1'b0;
            end
            if (bvalid && bready) bvalid <= 1'b0;
        end
    end

    // read channel
    always @(posedge clk) begin
        if (!rst_n) begin
            arready <= 1'b0; rvalid <= 1'b0; rdata <= 32'd0; rresp <= 2'b00;
        end else begin
            // AXI4: RVALID may only rise after the AR handshake has completed
            arready <= arvalid && !rvalid && !arready;
            if (arvalid && arready) begin
                rvalid <= 1'b1; rresp <= 2'b00;
                case (araddr[5:2])
                    4'h0: rdata <= {30'd0, policy_sel, 1'b0};
                    4'h1: rdata <= {30'd0, fi_req, busy};
                    4'h2: rdata <= c_wr;
                    4'h3: rdata <= c_rd;
                    4'h4: rdata <= c_drop;
                    4'h5: rdata <= c_bst;
                    4'h6: rdata <= c_brd;
                    4'h7: rdata <= c_corr;
                    4'h8: rdata <= c_degr;
                    4'h9: rdata <= c_unc;
                    4'ha: rdata <= {{(32-AW){1'b0}}, fi_addr};
                    4'hb: rdata <= {10'd0, fi_mask};
                    4'hd: rdata <= 32'h504B5631;      // "PKV1"
                    default: rdata <= 32'd0;
                endcase
            end
            if (rvalid && rready) rvalid <= 1'b0;
        end
    end
endmodule
