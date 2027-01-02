// Simple models of the GW5A primitives used by boards/console138k, for tb_hello, tb_picture and tb_system138.
`timescale 1ns/1fs

// PLL, internal feedback, integer output dividers. All outputs come from one VCO clock, so they keep their phase.
// The VCO range of the 138K is checked. +noclocks: nothing toggles and LOCK stays low; +deadpll=M: the same for the
// PLLs whose MDIV_SEL is M.
module PLL #(
  parameter FCLKIN = "50", parameter CLKOUT0_EN = "TRUE", parameter CLKOUT1_EN = "FALSE", parameter CLKFB_SEL = "INTERNAL",
  parameter int IDIV_SEL = 1, FBDIV_SEL = 1, MDIV_SEL = 8, MDIV_FRAC_SEL = 0, ODIV0_SEL = 8, ODIV0_FRAC_SEL = 0, ODIV1_SEL = 8
) (
  input CLKIN, CLKFB, ENCLK0, ENCLK1, ENCLK2, ENCLK3, ENCLK4, ENCLK5, ENCLK6, RESET, PLLPWD, RESET_I, RESET_O,
  input PSDIR, PSPULSE, SSCPOL, SSCON,
  input [5:0] FBDSEL, IDSEL, ICPSEL, input [6:0] MDSEL, ODSEL0, ODSEL1, ODSEL2, ODSEL3, ODSEL4, ODSEL5, ODSEL6, SSCMDSEL,
  input [2:0] MDSEL_FRAC, ODSEL0_FRAC, PSSEL, LPFRES, SSCMDSEL_FRAC, input [3:0] DT0, DT1, DT2, DT3, input [1:0] LPFCAP,
  output reg CLKOUT0, CLKOUT1, output CLKOUT2, CLKOUT3, CLKOUT4, CLKOUT5, CLKOUT6, CLKFBOUT, output reg LOCK
);
  real vco, half;
  int n0 = 0, n1 = 0, step, rest;
  bit off = 0;                                     // set by a bench which has seen enough: the clocks stop
  int dead = -1;
  initial begin
    void'($value$plusargs("deadpll=%d", dead));
    CLKOUT0 = 0; CLKOUT1 = 0; LOCK = 0;
    if (FCLKIN != "50" || CLKFB_SEL != "INTERNAL" || ODIV0_FRAC_SEL != 0) $fatal(1, "PLL model: unsupported setting");
    vco = 50.0 / IDIV_SEL * FBDIV_SEL * (MDIV_SEL + MDIV_FRAC_SEL / 8.0);
    if (vco < 650.0 || vco > 1300.0) $fatal(1, "PLL: VCO %f MHz outside 650..1300", vco);
    half = 500.0 / vco;
    step = ODIV0_SEL;                              // VCO half periods between two events: the gcd of the dividers
    rest = CLKOUT1_EN == "TRUE" ? ODIV1_SEL : 0;
    while (rest != 0) begin
      int t;
      t = step % rest; step = rest; rest = t;
    end
    if (!$test$plusargs("noclocks") && dead != MDIV_SEL) begin
      fork
        begin #2000 LOCK = 1; end
        // a clock of VCO/n changes every n half periods of the VCO
        forever begin
          wait (!off);
          #(half * step);
          n0 += step; n1 += step;
          if (n0 == ODIV0_SEL) begin n0 = 0; CLKOUT0 = !CLKOUT0; end
          if (n1 == ODIV1_SEL) begin n1 = 0; if (CLKOUT1_EN == "TRUE") CLKOUT1 = !CLKOUT1; end
        end
      join
    end
  end
endmodule

// 10:1, both edges of FCLK, D0 first. The word is taken at PCLK; where it starts among the FCLK edges is fixed by the
// release of RESET (the bench aligns on the clock lane, so the latency does not matter).
module OSER10 (output reg Q, input D0, D1, D2, D3, D4, D5, D6, D7, D8, D9, PCLK, FCLK, RESET);
  reg [9:0] taken = 0, shift = 0;
  int n = 0;
  initial Q = 0;
  always @(posedge PCLK) taken <= {D9, D8, D7, D6, D5, D4, D3, D2, D1, D0};
  always @(posedge FCLK or negedge FCLK)
    if (RESET) begin n = 0; Q = 0; end
    else begin
      if (n == 0) shift = taken;
      Q = shift[n];
      n = n == 9 ? 0 : n + 1;
    end
endmodule

// Clock gate: CEN is taken at the falling edge, so no pulse is cut.
module DHCE (output CLKOUT, input CLKIN, CEN);
  reg [3:0] on = 0;
  always @(negedge CLKIN) on <= {on[2:0], !CEN};
  assign CLKOUT = CLKIN & on[3];
endmodule

module CLKDIV #(parameter DIV_MODE = "5") (output reg CLKOUT, input HCLKIN, CALIB, RESETN);
  int n = 0;
  initial begin
    CLKOUT = 0;
    if (DIV_MODE != "5") $fatal(1, "CLKDIV model: only 5");
  end
  // both edges of HCLKIN counted: five each level of the output
  always @(posedge HCLKIN or negedge HCLKIN or negedge RESETN)
    if (!RESETN) begin n = 0; CLKOUT <= 0; end
    else begin
      if (n == 0) CLKOUT <= 1;
      if (n == 5) CLKOUT <= 0;
      n = n == 9 ? 0 : n + 1;
    end
endmodule

module ELVDS_OBUF (output O, OB, input I);
  assign O = I;
  assign OB = !I;
endmodule
