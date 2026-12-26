// Arty A7 demo wrapper for PlaneKV.
//   BTN0 write a test tile (pattern = SW[1:0])    BTN1 reset
//   BTN2 read it back (age bucket = {SW[3:2],0})  BTN3 flip one stored bit (single-bit fault)
//   LD4 corrected   LD5 degraded   LD6 uncorrectable   LD7 readback matches expected (masked to kept planes)
module fpga_top #(parameter DEBOUNCE = 2_000_000) (
    input  wire       CLK100MHZ,
    input  wire [3:0] btn,
    input  wire [3:0] sw,
    output wire [3:0] led
);
    // ---------- debounced controls ----------
    wire b_wr, b_rd, b_fault, b_rst_lvl, b_dummy0, b_dummy1, b_dummy2;
    pk_btn #(.COUNT_MAX(DEBOUNCE)) u_b0 (.clk(CLK100MHZ), .raw(btn[0]), .level(b_dummy0), .pressed(b_wr));
    pk_btn #(.COUNT_MAX(DEBOUNCE)) u_b1 (.clk(CLK100MHZ), .raw(btn[1]), .level(b_rst_lvl), .pressed(b_dummy1));
    pk_btn #(.COUNT_MAX(DEBOUNCE)) u_b2 (.clk(CLK100MHZ), .raw(btn[2]), .level(b_dummy2), .pressed(b_rd));
    wire b_dummy3;
    pk_btn #(.COUNT_MAX(DEBOUNCE)) u_b3 (.clk(CLK100MHZ), .raw(btn[3]), .level(b_dummy3), .pressed(b_fault));

    (* ASYNC_REG = "TRUE" *) reg [3:0] sw_m, sw_s;
    always @(posedge CLK100MHZ) begin sw_m <= sw; sw_s <= sw_m; end

    // reset: held while BTN1 is pressed, plus a power-on pulse
    reg [3:0] por = 4'd0;
    always @(posedge CLK100MHZ) if (por != 4'hF) por <= por + 4'd1;
    wire rst_n = (por == 4'hF) && !b_rst_lvl;

    // ---------- device under test ----------
    reg         s_valid; wire s_ready; reg [15:0] s_data;
    reg         rq_valid; wire rq_ready;
    reg  [2:0]  rq_age;
    wire        m_valid; reg m_ready; wire [15:0] m_data; wire m_last; wire [3:0] m_status;
    wire        busy;
    reg  [5:0]  awaddr; reg awvalid; wire awready; reg [31:0] wdata; reg wvalid; wire wready;
    wire [1:0]  bresp; wire bvalid; wire [5:0] araddr = 6'd0; wire arvalid = 1'b0; wire arready;
    wire [31:0] rdata; wire [1:0] rresp; wire rvalid;

    pk_top dut (.clk(CLK100MHZ), .rst_n(rst_n),
        .s_valid(s_valid), .s_ready(s_ready), .s_data(s_data), .s_id(3'd0),
        .rq_valid(rq_valid), .rq_ready(rq_ready), .rq_id(3'd0), .rq_age(rq_age), .rq_cmd(2'd0),
        .m_valid(m_valid), .m_ready(m_ready), .m_data(m_data), .m_last(m_last), .m_status(m_status),
        .awaddr(awaddr), .awvalid(awvalid), .awready(awready), .wdata(wdata), .wvalid(wvalid), .wready(wready),
        .bresp(bresp), .bvalid(bvalid), .bready(1'b1),
        .araddr(araddr), .arvalid(arvalid), .arready(arready), .rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(1'b1),
        .busy(busy));

    // ---------- test tile generator (word t of pattern p) ----------
    reg [1:0] pat;
    function [15:0] gen_word(input [1:0] p, input [3:0] t);
        reg [15:0] x;
        begin
            case (p)
                2'd0: gen_word = 16'h4040 ^ ({12'd0, t} * 16'd5);          // key-like: sign+exponent constant
                2'd1: gen_word = 16'h3F80;                                // all words equal
                2'd2: begin x = {t, t ^ 4'hA, ~t, t + 4'd3}; gen_word = x * 16'd40503; end   // spread bits, incompressible
                default: gen_word = 16'h0000;
            endcase
        end
    endfunction
    function [4:0] keep_planes(input [2:0] age);            // table 0 of the policy ROM
        case (age)
            3'd3: keep_planes = 14; 3'd4: keep_planes = 12; 3'd5: keep_planes = 12;
            3'd6: keep_planes = 10; 3'd7: keep_planes = 10; default: keep_planes = 16;
        endcase
    endfunction

    // ---------- control FSM ----------
    localparam [3:0] F_IDLE=0, F_WR=1, F_WAIT=2, F_RQ=3, F_RD=4, F_RDWAIT=5, F_F1=6, F_F2=7, F_F3=8, F_FWAIT=9;
    reg [3:0] fs;
    reg [4:0] beat;
    reg [3:0] st_seen;     // corrected, degraded, uncorrectable
    reg       match, bad;
    reg [15:0] mask;
    integer k;

    always @(posedge CLK100MHZ) begin
        if (!rst_n) begin
            fs <= F_IDLE; s_valid <= 0; rq_valid <= 0; m_ready <= 0; awvalid <= 0; wvalid <= 0;
            beat <= 0; st_seen <= 0; match <= 0; bad <= 0; pat <= 0; rq_age <= 0; mask <= 16'hFFFF;
            awaddr <= 0; wdata <= 0; s_data <= 0;
        end else begin
            case (fs)
            F_IDLE: begin
                if (b_wr) begin pat <= sw_s[1:0]; beat <= 0; fs <= F_WR; end
                else if (b_rd) begin rq_age <= {sw_s[3:2], 1'b0}; fs <= F_RQ; end
                else if (b_fault) begin fs <= F_F1; end
            end
            // ---- write one tile ----
            F_WR: begin
                s_valid <= 1; s_data <= gen_word(pat, beat[3:0]);
                if (s_valid && s_ready) begin
                    if (beat == 5'd15) begin s_valid <= 0; fs <= F_WAIT; end
                    else begin beat <= beat + 5'd1; s_data <= gen_word(pat, beat[3:0] + 4'd1); end
                end
            end
            F_WAIT: if (!busy && !s_valid) fs <= F_IDLE;
            // ---- read it back ----
            F_RQ: begin
                rq_valid <= 1;
                if (rq_valid && rq_ready) begin
                    rq_valid <= 0; beat <= 0; bad <= 0; st_seen <= 0; match <= 0;
                    mask <= 16'hFFFF << (5'd16 - keep_planes(rq_age));
                    fs <= F_RD;
                end
            end
            F_RD: begin
                m_ready <= 1;
                if (m_valid && m_ready) begin
                    if ((m_data & mask) !== (gen_word(pat, beat[3:0]) & mask)) bad <= 1;
                    st_seen <= st_seen | m_status[2:0];
                    if (m_last) begin m_ready <= 0; fs <= F_RDWAIT; end
                    beat <= beat + 5'd1;
                end
            end
            F_RDWAIT: begin match <= !bad && !m_status[3]; if (!busy) fs <= F_IDLE; end
            // ---- inject a one-bit fault into stored word 3 via AXI4-Lite ----
            F_F1: begin awaddr <= 6'h28; wdata <= 32'd3;      awvalid <= 1; wvalid <= 1; fs <= F_F2; end
            F_F2: if (bvalid) begin awvalid <= 0; wvalid <= 0; fs <= F_F3; end
            F_F3: begin awaddr <= 6'h2C; wdata <= 32'h20; awvalid <= 1; wvalid <= 1; fs <= F_FWAIT; end
            F_FWAIT: if (bvalid) begin
                awvalid <= 0; wvalid <= 0;
                // third write (FI_GO) after the mask write retires
                awaddr <= 6'h30; wdata <= 32'd1; fs <= 4'd10;
            end
            4'd10: begin awvalid <= 1; wvalid <= 1; fs <= 4'd11; end
            4'd11: if (bvalid) begin awvalid <= 0; wvalid <= 0; fs <= F_IDLE; end
            default: fs <= F_IDLE;
            endcase
        end
    end

    assign led = {match, st_seen[2], st_seen[1], st_seen[0]};
endmodule

module pk_btn #(parameter COUNT_MAX = 2_000_000) (input wire clk, input wire raw, output wire level, output wire pressed);
    (* ASYNC_REG = "TRUE" *) reg f1 = 0, f2 = 0;
    always @(posedge clk) begin f1 <= raw; f2 <= f1; end
    reg [$clog2(COUNT_MAX+2)-1:0] cnt = 0;
    reg stable = 0, stable_d = 0;
    always @(posedge clk) begin
        stable_d <= stable;
        if (f2 != stable) begin
            if (cnt >= COUNT_MAX) begin stable <= f2; cnt <= 0; end
            else cnt <= cnt + 1;
        end else cnt <= 0;
    end
    assign level   = stable;
    assign pressed = stable & ~stable_d;
endmodule
