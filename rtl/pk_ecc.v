// SECDED (22,16): Hamming(21,16) + overall parity.  Bit-exact with model/planekv_model.py
module pk_ecc_enc (input [15:0] d, output [21:0] w);
    reg [21:1] cw;
    reg        par;
    integer    k, q;
    always @* begin
        cw = 21'd0;
        cw[3]=d[0];   cw[5]=d[1];   cw[6]=d[2];   cw[7]=d[3];
        cw[9]=d[4];   cw[10]=d[5];  cw[11]=d[6];  cw[12]=d[7];
        cw[13]=d[8];  cw[14]=d[9];  cw[15]=d[10]; cw[17]=d[11];
        cw[18]=d[12]; cw[19]=d[13]; cw[20]=d[14]; cw[21]=d[15];
        for (k = 0; k < 5; k = k + 1) begin
            par = 1'b0;
            for (q = 1; q < 22; q = q + 1)
                if (((q >> k) & 1) && (q != (1 << k))) par = par ^ cw[q];
            cw[1 << k] = par;
        end
    end
    assign w = {^cw, cw};
endmodule

module pk_ecc_dec (input [21:0] w, output [15:0] d, output corrected, output uncorr);
    reg [4:0] syn;
    reg       par;
    integer   k, q;
    reg [15:0] dd;
    function [4:0] dpos(input integer i);
        case (i)
            0: dpos=3;   1: dpos=5;   2: dpos=6;   3: dpos=7;
            4: dpos=9;   5: dpos=10;  6: dpos=11;  7: dpos=12;
            8: dpos=13;  9: dpos=14;  10: dpos=15; 11: dpos=17;
            12: dpos=18; 13: dpos=19; 14: dpos=20; default: dpos=21;
        endcase
    endfunction
    always @* begin
        syn = 5'd0;
        for (k = 0; k < 5; k = k + 1)
            for (q = 1; q < 22; q = q + 1)
                if ((q >> k) & 1) syn[k] = syn[k] ^ w[q-1];
        par = ^w;
        for (k = 0; k < 16; k = k + 1)
            dd[k] = w[dpos(k)-1] ^ (par && (syn == dpos(k)));
    end
    assign d         = dd;
    assign corrected = par && (syn <= 5'd21);
    assign uncorr    = (par && (syn > 5'd21)) || (!par && (syn != 5'd0));
endmodule
