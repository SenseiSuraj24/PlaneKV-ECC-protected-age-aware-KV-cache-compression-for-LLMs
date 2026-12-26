// PlaneKV top level: precision-elastic, ECC-protected KV-cache tile store.
module pk_top #(parameter NA = 4, parameter NB = 2, parameter AW = 7, parameter CNT_W = 32) (
    input  wire        clk,
    input  wire        rst_n,
    // tile write stream
    input  wire        s_valid, output wire s_ready, input wire [15:0] s_data, input wire [2:0] s_id,
    // read request
    input  wire        rq_valid, output wire rq_ready, input wire [2:0] rq_id, input wire [2:0] rq_age, input wire [1:0] rq_cmd,
    // response stream
    output wire        m_valid, input wire m_ready, output wire [15:0] m_data, output wire m_last, output wire [3:0] m_status,
    // AXI4-Lite
    input  wire [5:0]  awaddr, input wire awvalid, output wire awready,
    input  wire [31:0] wdata,  input wire wvalid,  output wire wready,
    output wire [1:0]  bresp,  output wire bvalid, input wire bready,
    input  wire [5:0]  araddr, input wire arvalid, output wire arready,
    output wire [31:0] rdata,  output wire [1:0] rresp, output wire rvalid, input wire rready,
    output wire        busy
);
    wire policy_sel, fi_req, fi_ack;
    wire [AW-1:0] fi_addr;
    wire [21:0]   fi_mask;
    wire ev_wr, ev_drop, ev_rd, ev_corr, ev_degr, ev_unc;
    wire [5:0] ev_wr_words, ev_rd_words;

    pk_core #(.NA(NA), .NB(NB), .AW(AW)) u_core (
        .clk(clk), .rst_n(rst_n),
        .s_valid(s_valid), .s_ready(s_ready), .s_data(s_data), .s_id(s_id),
        .rq_valid(rq_valid), .rq_ready(rq_ready), .rq_id(rq_id), .rq_age(rq_age), .rq_cmd(rq_cmd),
        .m_valid(m_valid), .m_ready(m_ready), .m_data(m_data), .m_last(m_last), .m_status(m_status),
        .policy_sel(policy_sel), .fi_req(fi_req), .fi_addr(fi_addr), .fi_mask(fi_mask), .fi_ack(fi_ack),
        .busy(busy), .ev_wr(ev_wr), .ev_wr_words(ev_wr_words), .ev_drop(ev_drop),
        .ev_rd(ev_rd), .ev_rd_words(ev_rd_words), .ev_corr(ev_corr), .ev_degr(ev_degr), .ev_unc(ev_unc));

    pk_csr #(.CNT_W(CNT_W), .AW(AW)) u_csr (
        .clk(clk), .rst_n(rst_n),
        .awaddr(awaddr), .awvalid(awvalid), .awready(awready), .wdata(wdata), .wvalid(wvalid), .wready(wready),
        .bresp(bresp), .bvalid(bvalid), .bready(bready),
        .araddr(araddr), .arvalid(arvalid), .arready(arready), .rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(rready),
        .policy_sel(policy_sel), .fi_req(fi_req), .fi_addr(fi_addr), .fi_mask(fi_mask), .fi_ack(fi_ack),
        .busy(busy), .ev_wr(ev_wr), .ev_wr_words(ev_wr_words), .ev_drop(ev_drop),
        .ev_rd(ev_rd), .ev_rd_words(ev_rd_words), .ev_corr(ev_corr), .ev_degr(ev_degr), .ev_unc(ev_unc));
endmodule
