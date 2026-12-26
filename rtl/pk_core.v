// PlaneKV core: bit-plane transpose, plane classify/pack, SECDED, slot allocator, metadata.
// One operation at a time (write tile | read request | fault inject).
module pk_core #(
    parameter NA = 4,           // slot-A pool size (10 words each: 2 header + up to 8 raw planes)
    parameter NB = 2,           // slot-B pool size (18 words each: 2 header + up to 16 raw planes)
    parameter AW = 7            // slot RAM address width, must cover NA*10 + NB*18 words
)(
    input  wire        clk,
    input  wire        rst_n,
    // tile write stream (16 beats of 16 bit; s_id sampled with the first beat)
    input  wire        s_valid,
    output wire        s_ready,
    input  wire [15:0] s_data,
    input  wire [2:0]  s_id,
    // read request
    input  wire        rq_valid,
    output wire        rq_ready,
    input  wire [2:0]  rq_id,
    input  wire [2:0]  rq_age,
    input  wire [1:0]  rq_cmd,      // 0 read, 1 read and free, 2 free only
    // response stream (16 beats)
    output wire        m_valid,
    input  wire        m_ready,
    output wire [15:0] m_data,
    output wire        m_last,
    output wire [3:0]  m_status,    // [0] corrected [1] degraded [2] uncorrectable [3] miss
    // configuration and fault injection
    input  wire        policy_sel,
    input  wire        fi_req,
    input  wire [AW-1:0] fi_addr,
    input  wire [21:0] fi_mask,
    output wire        fi_ack,
    // status and events (one-cycle pulses)
    output wire        busy,
    output reg         ev_wr,
    output reg  [5:0]  ev_wr_words,
    output reg         ev_drop,
    output reg         ev_rd,
    output reg  [5:0]  ev_rd_words,
    output reg         ev_corr,
    output reg         ev_degr,
    output reg         ev_unc
);
    localparam LOW_TH = 7;
    localparam SLOT_WORDS = NA*10 + NB*18;

    localparam [3:0] S_IDLE=0, S_WCOL=1, S_WCLS=2, S_WALLOC=3, S_WH0=4, S_WH1=5, S_WRAW=6, S_WFIN=7,
                     S_RLOOK=8, S_RH0=9, S_RH1=10, S_RSCAN=11, S_ROUT=12, S_RFIN=13;
    reg [3:0] state;

    reg [21:0] mem [0:SLOT_WORDS-1];
    reg [255:0] buf_r;
    reg [4:0]  cnt;
    reg [2:0]  cur_id;
    reg [2:0]  cur_age;
    reg [1:0]  cur_cmd;
    reg        hit;

    // metadata
    reg [7:0]  meta_v;
    reg        meta_isb  [0:7];
    reg [2:0]  meta_idx  [0:7];
    reg [AW-1:0] meta_base [0:7];

    // free-list bitmaps
    reg [NA-1:0] freeA;
    reg [NB-1:0] freeB;

    // write-path working registers
    reg [AW-1:0] wr_base;
    reg          wr_isb;
    reg [2:0]    wr_idx;
    reg [5:0]    widx;
    reg [3:0]    pi;

    // read-path working registers
    reg [AW-1:0] rd_base;
    reg [4:0]    pcnt;
    reg [4:0]    ptop;
    reg [5:0]    ridx;
    reg [5:0]    fetched;
    reg [15:0]   cmask_r, cval_r;
    reg [3:0]    status;

    // ---------------- plane view of the write buffer ----------------
    wire [255:0] planes;
    genvar gp, gt;
    generate
        for (gp = 0; gp < 16; gp = gp + 1) begin : g_p
            for (gt = 0; gt < 16; gt = gt + 1) begin : g_t
                assign planes[16*gp + gt] = buf_r[16*gt + gp];
            end
        end
    endgenerate

    reg [15:0] cmask, cval;
    reg [4:0]  nconst;
    integer    ip;
    always @* begin
        nconst = 5'd0;
        for (ip = 0; ip < 16; ip = ip + 1) begin
            cmask[ip] = (planes[16*ip +: 16] == 16'h0000) || (planes[16*ip +: 16] == 16'hFFFF);
            cval[ip]  = (planes[16*ip +: 16] == 16'hFFFF);
            nconst    = nconst + {4'd0, cmask[ip]};
        end
    end
    wire [4:0] nraw  = 5'd16 - nconst;
    wire       need_b = (nraw > 5'd8);

    wire [15:0] cur_plane = planes[16*pi +: 16];

    // ---------------- policy ROM: (table, age) -> planes kept ----------------
    function [4:0] policy(input sel, input [2:0] age);
        case ({sel, age})
            4'b0_000: policy = 16;  4'b0_001: policy = 16;  4'b0_010: policy = 16;  4'b0_011: policy = 14;
            4'b0_100: policy = 12;  4'b0_101: policy = 12;  4'b0_110: policy = 10;  4'b0_111: policy = 10;
            4'b1_000: policy = 16;  4'b1_001: policy = 14;  4'b1_010: policy = 12;  4'b1_011: policy = 10;
            4'b1_100: policy = 8;   4'b1_101: policy = 8;   4'b1_110: policy = 6;   default:   policy = 4;
        endcase
    endfunction

    // ---------------- slot RAM access ----------------
    reg  [AW-1:0] raddr;
    wire [21:0]   rword = mem[raddr];
    wire [15:0]   dec_d;
    wire          dec_c, dec_u;
    pk_ecc_dec u_dec (.w(rword), .d(dec_d), .corrected(dec_c), .uncorr(dec_u));

    reg  [15:0]   enc_in;
    wire [21:0]   enc_w;
    pk_ecc_enc u_enc (.d(enc_in), .w(enc_w));

    reg           we;
    reg  [AW-1:0] waddr;
    reg  [21:0]   wdata;

    assign fi_ack   = (state == S_IDLE) && fi_req;
    assign s_ready  = ((state == S_IDLE) && !fi_req) || (state == S_WCOL);
    assign rq_ready = (state == S_IDLE) && !fi_req && !s_valid;
    assign busy     = (state != S_IDLE);

    always @* begin
        raddr  = rd_base;
        enc_in = cmask;
        we     = 1'b0;
        waddr  = wr_base;
        wdata  = enc_w;
        case (state)
            S_IDLE:  begin raddr = fi_addr; we = fi_req; waddr = fi_addr; wdata = rword ^ fi_mask; end
            S_WH0:   begin enc_in = cmask; we = 1'b1; waddr = wr_base; end
            S_WH1:   begin enc_in = cval;  we = 1'b1; waddr = wr_base + 1; end
            S_WRAW:  begin enc_in = cur_plane; we = !cmask[pi]; waddr = wr_base + widx; end
            S_RH0:   raddr = rd_base;
            S_RH1:   raddr = rd_base + 1;
            S_RSCAN: raddr = rd_base + ridx;
            default: ;
        endcase
    end

    always @(posedge clk) if (we) mem[waddr] <= wdata;

    // ---------------- response stream ----------------
    assign m_valid  = (state == S_ROUT);
    assign m_last   = (cnt == 5'd15);
    assign m_status = status;
    genvar gb;
    generate
        for (gb = 0; gb < 16; gb = gb + 1) begin : g_o
            assign m_data[gb] = buf_r[16*gb + cnt[3:0]];
        end
    endgenerate

    // ---------------- allocator ----------------
    reg          a_found;
    reg [2:0]    a_idx;
    integer      ia;
    always @* begin
        a_found = 1'b0; a_idx = 3'd0;
        if (!wr_isb) begin
            for (ia = NA-1; ia >= 0; ia = ia - 1) if (freeA[ia]) begin a_found = 1'b1; a_idx = ia[2:0]; end
        end else begin
            for (ia = NB-1; ia >= 0; ia = ia - 1) if (freeB[ia]) begin a_found = 1'b1; a_idx = ia[2:0]; end
        end
    end
    wire [AW-1:0] a_base = wr_isb ? (NA*10 + a_idx*18) : (a_idx*10);

    // ---------------- main FSM ----------------
    integer ii;
    always @(posedge clk) begin
        ev_wr <= 1'b0; ev_drop <= 1'b0; ev_rd <= 1'b0;
        ev_corr <= 1'b0; ev_degr <= 1'b0; ev_unc <= 1'b0;
        if (!rst_n) begin
            state  <= S_IDLE;
            meta_v <= 8'd0;
            freeA  <= {NA{1'b1}};
            freeB  <= {NB{1'b1}};
            cnt    <= 5'd0;
        end else begin
            case (state)
            S_IDLE: begin
                if (fi_req) begin
                    // fault injection handled by the memory port logic
                end else if (s_valid) begin
                    cur_id <= s_id;
                    buf_r[15:0] <= s_data;
                    cnt    <= 5'd1;
                    state  <= S_WCOL;
                end else if (rq_valid) begin
                    cur_id  <= rq_id;
                    cur_age <= rq_age;
                    cur_cmd <= rq_cmd;
                    state   <= S_RLOOK;
                end
            end
            // ---------------- write path ----------------
            S_WCOL: if (s_valid) begin
                buf_r[16*cnt[3:0] +: 16] <= s_data;
                if (cnt == 5'd15) begin cnt <= 5'd0; state <= S_WCLS; end
                else cnt <= cnt + 5'd1;
            end
            S_WCLS: begin
                if (meta_v[cur_id]) begin
                    if (meta_isb[cur_id]) freeB[meta_idx[cur_id]] <= 1'b1;
                    else                  freeA[meta_idx[cur_id]] <= 1'b1;
                    meta_v[cur_id] <= 1'b0;
                end
                wr_isb <= need_b;
                state  <= S_WALLOC;
            end
            S_WALLOC: begin
                if (!a_found) begin
                    ev_drop <= 1'b1;
                    state   <= S_IDLE;
                end else begin
                    if (wr_isb) freeB[a_idx] <= 1'b0; else freeA[a_idx] <= 1'b0;
                    wr_idx  <= a_idx;
                    wr_base <= a_base;
                    state   <= S_WH0;
                end
            end
            S_WH0: state <= S_WH1;
            S_WH1: begin widx <= 6'd2; pi <= 4'd15; state <= S_WRAW; end
            S_WRAW: begin
                if (!cmask[pi]) widx <= widx + 6'd1;
                if (pi == 4'd0) state <= S_WFIN;
                else pi <= pi - 4'd1;
            end
            S_WFIN: begin
                meta_v[cur_id]    <= 1'b1;
                meta_isb[cur_id]  <= wr_isb;
                meta_idx[cur_id]  <= wr_idx;
                meta_base[cur_id] <= wr_base;
                ev_wr       <= 1'b1;
                ev_wr_words <= widx;
                state       <= S_IDLE;
            end
            // ---------------- read path ----------------
            S_RLOOK: begin
                buf_r   <= 256'd0;
                cnt     <= 5'd0;
                status  <= 4'd0;
                fetched <= 6'd0;
                hit     <= meta_v[cur_id];
                if (cur_cmd == 2'd2) begin
                    if (meta_v[cur_id]) begin
                        if (meta_isb[cur_id]) freeB[meta_idx[cur_id]] <= 1'b1;
                        else                  freeA[meta_idx[cur_id]] <= 1'b1;
                        meta_v[cur_id] <= 1'b0;
                    end
                    state <= S_IDLE;
                end else if (!meta_v[cur_id]) begin
                    status <= 4'b1000;
                    state  <= S_ROUT;
                end else begin
                    rd_base <= meta_base[cur_id];
                    ptop    <= policy(policy_sel, cur_age);
                    state   <= S_RH0;
                end
            end
            S_RH0: begin
                cmask_r <= dec_d;
                fetched <= 6'd1;
                if (dec_c) begin status[0] <= 1'b1; ev_corr <= 1'b1; end
                if (dec_u) begin status[2] <= 1'b1; ev_unc  <= 1'b1; end
                state <= S_RH1;
            end
            S_RH1: begin
                cval_r  <= dec_d;
                fetched <= 6'd2;
                pcnt    <= 5'd0;
                ridx    <= 6'd2;
                if (dec_c) begin status[0] <= 1'b1; ev_corr <= 1'b1; end
                if (dec_u) begin status[2] <= 1'b1; ev_unc  <= 1'b1; end
                state <= S_RSCAN;
            end
            S_RSCAN: begin
                if (pcnt == ptop) begin
                    state <= S_ROUT;
                end else begin
                    if (cmask_r[4'd15 - pcnt[3:0]]) begin
                        buf_r[16*(4'd15 - pcnt[3:0]) +: 16] <= cval_r[4'd15 - pcnt[3:0]] ? 16'hFFFF : 16'h0000;
                    end else begin
                        ridx    <= ridx + 6'd1;
                        fetched <= fetched + 6'd1;
                        if (dec_c) begin status[0] <= 1'b1; ev_corr <= 1'b1; end
                        if (dec_u && ((4'd15 - pcnt[3:0]) < LOW_TH)) begin
                            status[1] <= 1'b1; ev_degr <= 1'b1;
                            buf_r[16*(4'd15 - pcnt[3:0]) +: 16] <= 16'h0000;
                        end else begin
                            if (dec_u) begin status[2] <= 1'b1; ev_unc <= 1'b1; end
                            buf_r[16*(4'd15 - pcnt[3:0]) +: 16] <= dec_d;
                        end
                    end
                    pcnt <= pcnt + 5'd1;
                end
            end
            S_ROUT: if (m_ready) begin
                if (cnt == 5'd15) begin cnt <= 5'd0; state <= S_RFIN; end
                else cnt <= cnt + 5'd1;
            end
            S_RFIN: begin
                if (hit) begin
                    ev_rd       <= 1'b1;
                    ev_rd_words <= fetched;
                    if (cur_cmd == 2'd1) begin
                        if (meta_isb[cur_id]) freeB[meta_idx[cur_id]] <= 1'b1;
                        else                  freeA[meta_idx[cur_id]] <= 1'b1;
                        meta_v[cur_id] <= 1'b0;
                    end
                end
                state <= S_IDLE;
            end
            default: state <= S_IDLE;
            endcase
        end
    end
endmodule
