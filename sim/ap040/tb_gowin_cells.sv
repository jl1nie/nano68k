// Our cell models (gowin_cells.v, here with the prefix mine_) against the vendor's simulation library, with random
// inputs. Icarus Verilog: iverilog -g2012 tb_gowin_cells.sv prim_sim.v of GOWIN EDA's simlib/gw5a.
`define GW(name) mine_``name
`include "gowin_cells.v"
`timescale 1ns/1ps

module bench_comb;
  logic [31:0] i; int n = 0, bad = 0;
  `define SAME(a, b, what) begin n++; if ((a) !== (b)) begin if (bad < 10) $display("FAIL %s i=%h", what, i); bad++; end end
  wire f1, g1, f2, g2, f3, g3, f4, g4, o5, p5, o6, p6, v, w;
  LUT1 #(.INIT(2'h2)) a1(f1, i[0]); mine_LUT1 #(.INIT(2'h2)) b1(g1, i[0]);
  LUT2 #(.INIT(4'h7)) a2(f2, i[0], i[1]); mine_LUT2 #(.INIT(4'h7)) b2(g2, i[0], i[1]);
  LUT3 #(.INIT(8'h4F)) a3(f3, i[0], i[1], i[2]); mine_LUT3 #(.INIT(8'h4F)) b3(g3, i[0], i[1], i[2]);
  LUT4 #(.INIT(16'h9AC3)) a4(f4, i[0], i[1], i[2], i[3]); mine_LUT4 #(.INIT(16'h9AC3)) b4(g4, i[0], i[1], i[2], i[3]);
  MUX2_LUT5 a5(o5, i[0], i[1], i[2]); mine_MUX2_LUT5 b5(p5, i[0], i[1], i[2]);
  MUX2_LUT8 a6(o6, i[0], i[1], i[2]); mine_MUX2_LUT8 b6(p6, i[0], i[1], i[2]);
  INV a7(v, i[0]); mine_INV b7(w, i[0]);
  wire [8:0] s, t, c, d;
  for (genvar m = 0; m < 9; m++) begin : g_alu
    ALU #(.ALU_MODE(m)) a(s[m], c[m], i[0], i[1], i[3], i[2]);
    mine_ALU #(.ALU_MODE(m)) b(t[m], d[m], i[0], i[1], i[3], i[2]);
  end
  initial begin
    for (int k = 0; k < 4000; k++) begin
      i = $urandom; #1;
      `SAME(f1, g1, "LUT1") `SAME(f2, g2, "LUT2") `SAME(f3, g3, "LUT3") `SAME(f4, g4, "LUT4")
      `SAME(o5, p5, "MUX2_LUT5") `SAME(o6, p6, "MUX2_LUT8") `SAME(v, w, "INV") `SAME(s, t, "ALU sum") `SAME(c, d, "ALU carry")
    end
  end
endmodule

module bench_seq;
  logic clk = 0, d, ce, sr; logic [3:0] wad, rad, di; logic wre; int n = 0, bad = 0;
  wire [1:0] q, p;
  DFFSE a0(q[0], d, clk, ce, sr); mine_DFFSE b0(p[0], d, clk, ce, sr);
  DFFRE a1(q[1], d, clk, ce, sr); mine_DFFRE b1(p[1], d, clk, ce, sr);
`define RAMS(P) \
  P``RAM16SDP4 #(.INIT_0(16'h1234), .INIT_1(16'hBEEF), .INIT_2(16'h0F5A), .INIT_3(16'h8001)) r4(P``o4, di, wad, rad, wre, clk); \
  P``RAM16SDP2 #(.INIT_0(16'h1234), .INIT_1(16'hBEEF)) r2(P``o2, di[1:0], wad, rad, wre, clk); \
  P``RAM16SDP1 #(.INIT_0(16'hBEEF)) r1(P``o1, di[0], wad, rad, wre, clk); \
  P``RAM16S4 #(.INIT_0(16'h1234), .INIT_1(16'hBEEF), .INIT_2(16'h0F5A), .INIT_3(16'h8001)) s4(P``t4, di, wad, wre, clk); \
  P``RAM16S2 #(.INIT_0(16'h1234), .INIT_1(16'hBEEF)) s2(P``t2, di[1:0], wad, wre, clk); \
  P``RAM16S1 #(.INIT_0(16'hBEEF)) s1(P``t1, di[0], wad, wre, clk);
  wire [3:0] o4, mine_o4, t4, mine_t4; wire [1:0] o2, mine_o2, t2, mine_t2; wire o1, mine_o1, t1, mine_t1;
  `RAMS()
  if (1) begin : g_mine `RAMS(mine_) end
  initial begin
    for (int k = 0; k < 4000; k++) begin
      {d, ce, sr, wad, rad, di, wre} = $urandom; if (k % 3) sr = 0; #2;
      n++;
      if (q !== p || {o4, o2, o1, t4, t2, t1} !== {mine_o4, mine_o2, mine_o1, mine_t4, mine_t2, mine_t1}) begin
        if (bad < 10) $display("FAIL flip-flop or RAM16 at %0d: %b %b", k, q, p); bad++; end
      clk = 1; #2; clk = 0;
    end
  end
endmodule

module bench_bram #(parameter W0 = 32, W1 = 32, PIPE = 0) ();
  logic clk = 0, cea, ceb, oce, reset, wrea, wreb; logic [13:0] ada, adb; logic [31:0] di, dib; int n = 0, bad = 0;
  wire [31:0] do_s, mine_s, do_r, mine_r; wire [15:0] do_a, do_b, mine_a, mine_b;
  localparam D0 = W0 > 16 ? 16 : W0, D1 = W1 > 16 ? 16 : W1;
  localparam [255:0] I0 = 256'h0123456789ABCDEF_FEDCBA9876543210_DEADBEEFCAFEF00D_5A5AA5A513579BDF;
`define BRAMS(P, S, R, A, B) \
  P``SDPB #(.BIT_WIDTH_0(W0), .BIT_WIDTH_1(W1), .READ_MODE(PIPE), .INIT_RAM_00(I0), .INIT_RAM_3F(~I0)) s( \
    .DO(S), .DI(di), .BLKSELA(3'b000), .BLKSELB(3'b000), .ADA(ada), .ADB(adb), .CLKA(clk), .CLKB(clk), .CEA(cea), \
    .CEB(ceb), .OCE(oce), .RESET(reset)); \
  P``pROM #(.BIT_WIDTH(W1), .READ_MODE(PIPE), .INIT_RAM_00(I0), .INIT_RAM_3F(~I0)) r( \
    .DO(R), .AD(adb), .CLK(clk), .CE(ceb), .OCE(oce), .RESET(reset)); \
  P``DPB #(.BIT_WIDTH_0(D0), .BIT_WIDTH_1(D1), .READ_MODE0(PIPE), .READ_MODE1(PIPE), .WRITE_MODE0(2'b01), \
    .WRITE_MODE1(2'b00), .INIT_RAM_00(I0), .INIT_RAM_3F(~I0)) t( \
    .DOA(A), .DOB(B), .DIA(di[15:0]), .DIB(dib[15:0]), .BLKSELA(3'b000), .BLKSELB(3'b000), .ADA(ada), .ADB(adb), \
    .WREA(wrea), .WREB(wreb), .CLKA(clk), .CLKB(clk), .CEA(cea), .CEB(ceb), .OCEA(oce), .OCEB(oce), \
    .RESETA(reset), .RESETB(reset));
  if (1) begin : g_v `BRAMS(, do_s, do_r, do_a, do_b) end
  if (1) begin : g_m `BRAMS(mine_, mine_s, mine_r, mine_a, mine_b) end
  initial begin
    for (int k = 0; k < 6000; k++) begin
      {cea, ceb, oce, wrea, wreb} = $urandom; reset = ($urandom % 16) == 0; di = $urandom; dib = $urandom;
      // few words, both ends, so that reads meet writes
      ada = $urandom & 14'h007F; adb = $urandom & 14'h007F;
      if (k[8]) begin ada |= 14'h3F80; adb |= 14'h3F80; end
      if (wreb && wrea && ada[13:4] == adb[13:4]) wreb = 0;           // two writes of one word: undefined
      #2; clk = 1; #2; clk = 0; #1;
      n++;
      if ({do_s, do_r, do_a, do_b} !== {mine_s, mine_r, mine_a, mine_b}) begin
        if (bad < 5) $display("FAIL BRAM %0d/%0d pipe %0d at %0d: %h %h %h %h, mine %h %h %h %h", W0, W1, PIPE, k,
          do_s, do_r, do_a, do_b, mine_s, mine_r, mine_a, mine_b);
        bad++; end
    end
  end
endmodule

module bench_x9;
  logic clk = 0, ce, oce, reset; logic [13:0] ad; int n = 0, bad = 0; wire [35:0] q, p;
  localparam [287:0] I0 = {32'h89ABCDEF, 256'h0123456789ABCDEF_FEDCBA9876543210_DEADBEEFCAFEF00D_5A5AA5A513579BDF};
  pROMX9 #(.BIT_WIDTH(18), .INIT_RAM_00(I0), .INIT_RAM_3F(~I0)) a(.DO(q), .AD(ad), .CLK(clk), .CE(ce), .OCE(oce), .RESET(reset));
  mine_pROMX9 #(.BIT_WIDTH(18), .INIT_RAM_00(I0), .INIT_RAM_3F(~I0)) b(.DO(p), .AD(ad), .CLK(clk), .CE(ce), .OCE(oce), .RESET(reset));
  initial for (int k = 0; k < 4000; k++) begin
    {ce, oce} = $urandom; reset = ($urandom % 16) == 0; ad = $urandom & 14'h00FF; if (k[8]) ad |= 14'h3F00;
    #2; clk = 1; #2; clk = 0; #1; n++;
    if (q[17:0] !== p[17:0]) begin if (bad < 5) $display("FAIL pROMX9 at %0d: %h %h", k, q, p); bad++; end
  end
endmodule

// The multipliers with the register settings of the netlist: none, inputs, output.
module bench_mult #(parameter REG_IN = "BYPASS", REG_OUT = "BYPASS") ();
  logic [1:0] clk = 0, ce, reset; logic [63:0] a, b; int n = 0, bad = 0;
  wire [23:0] s, t; wire [62:0] l, m;
  MULT12X12 #(.AREG_CLK(REG_IN), .BREG_CLK(REG_IN), .OREG_CLK(REG_OUT)) u0(s, a[11:0], b[11:0], clk, ce, reset);
  mine_MULT12X12 #(.AREG_CLK(REG_IN), .BREG_CLK(REG_IN), .OREG_CLK(REG_OUT)) u1(t, a[11:0], b[11:0], clk, ce, reset);
  MULT27X36 #(.AREG_CLK(REG_IN), .BREG_CLK(REG_IN), .OREG_CLK(REG_OUT), .BREG_CE("CE1"), .OREG_RESET("RESET1")) v0(
    .DOUT(l), .A(a[26:0]), .B(b[35:0]), .D(26'd0), .PSEL(1'b0), .PADDSUB(1'b0), .CLK(clk), .CE(ce), .RESET(reset));
  mine_MULT27X36 #(.AREG_CLK(REG_IN), .BREG_CLK(REG_IN), .OREG_CLK(REG_OUT), .BREG_CE("CE1"), .OREG_RESET("RESET1")) v1(
    .DOUT(m), .A(a[26:0]), .B(b[35:0]), .D(26'd0), .PSEL(1'b0), .PADDSUB(1'b0), .CLK(clk), .CE(ce), .RESET(reset));
  initial for (int k = 0; k < 3000; k++) begin
    a = {$urandom, $urandom}; b = {$urandom, $urandom}; ce = $urandom; reset = ($urandom % 16) == 0 ? $urandom : 0;
    #2; clk[0] = 1; #2; clk[0] = 0; #1; n++;
    // the vendor's registers are unknown until their first load
    if ((!$isunknown(s) && s !== t) || (!$isunknown(l) && l !== m)) begin if (bad < 5) $display("FAIL MULT %s/%s at %0d: %h %h, %h %h", REG_IN, REG_OUT, k, s, t, l, m); bad++; end
  end
endmodule

module tb_gowin_cells;
  bench_x9 x9();
  bench_mult #("BYPASS", "BYPASS") m0();
  bench_mult #("CLK0", "BYPASS") m1();
  bench_mult #("BYPASS", "CLK0") m2();
  GSR GSR(.GSRI(1'b1));
  bench_comb comb();
  bench_seq seq();
`define B(NAME, W0, W1, PIPE) bench_bram #(W0, W1, PIPE) NAME();
  `B(b0, 32, 32, 0) `B(b1, 16, 16, 1) `B(b2, 8, 32, 0) `B(b3, 32, 8, 1) `B(b4, 1, 1, 0) `B(b5, 2, 4, 0)
  `B(b6, 4, 2, 1) `B(b7, 8, 16, 0) `B(b8, 16, 8, 0)
  int bad, n;
  initial begin
    #100000;
    bad = comb.bad + seq.bad + b0.bad + b1.bad + b2.bad + b3.bad + b4.bad + b5.bad + b6.bad + b7.bad + b8.bad + x9.bad + m0.bad + m1.bad + m2.bad;
    n = comb.n + seq.n + b0.n + b1.n + b2.n + b3.n + b4.n + b5.n + b6.n + b7.n + b8.n + x9.n + m0.n + m1.n + m2.n;
    $display("%s: %0d comparisons, %0d differ", bad || n < 60000 ? "FAIL" : "PASS", n, bad);
    $finish;
  end
endmodule
