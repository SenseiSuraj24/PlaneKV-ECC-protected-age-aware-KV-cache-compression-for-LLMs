`timescale 1ns/1ps
// Exhaustive SECDED check: all 65536 data words, with no error, every 1-bit and every 2-bit error.
module tb_ecc;
    reg  [15:0] d;
    wire [21:0] w;
    reg  [21:0] bad;
    wire [15:0] q;
    wire        c, u;
    pk_ecc_enc enc (.d(d), .w(w));
    pk_ecc_dec dec (.w(bad), .d(q), .corrected(c), .uncorr(u));
    integer v, i, j, e0 = 0, e1 = 0, e2 = 0, n0 = 0, n1 = 0, n2 = 0;
    initial begin
        for (v = 0; v < 65536; v = v + 1) begin
            d = v; #1;
            bad = w; #1; n0 = n0 + 1;
            if (q !== d || c !== 1'b0 || u !== 1'b0) e0 = e0 + 1;
            for (i = 0; i < 22; i = i + 1) begin
                bad = w ^ (22'd1 << i); #1; n1 = n1 + 1;
                if (q !== d || c !== 1'b1 || u !== 1'b0) e1 = e1 + 1;
                for (j = i + 1; j < 22; j = j + 1) begin
                    bad = w ^ (22'd1 << i) ^ (22'd1 << j); #1; n2 = n2 + 1;
                    if (c !== 1'b0 || u !== 1'b1) e2 = e2 + 1;
                end
            end
        end
        $display("no error : %0d cases, %0d failures", n0, e0);
        $display("1-bit    : %0d cases, %0d failures", n1, e1);
        $display("2-bit    : %0d cases, %0d failures", n2, e2);
        if (e0 + e1 + e2 == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
        $finish;
    end
endmodule
