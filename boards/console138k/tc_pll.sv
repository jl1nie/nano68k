// PLLs of the test circuits T1 and T2 (docs/system/console138k.md), on the GW5A `PLL` primitive, from the 50 MHz input.
//   VCO = FCLKIN / IDIV_SEL * FBDIV_SEL * (MDIV_SEL + MDIV_FRAC_SEL / 8),  650 to 1300 MHz on the 138K (UG306)
//   CLKOUTn = VCO / ODIVn_SEL
// tc_pll_cpu:   VCO 50 * 16     = 800 MHz    CLKOUT0 = /32 = 25 MHz
// tc_pll_video: VCO 50 * 14 7/8 = 743.75 MHz CLKOUT0 = /2  = 371.875 MHz, CLKOUT1 = /10 = 74.375 MHz
// T1 measures all three; T2 uses the serial clock and divides it by five itself (picture.sv, tc_video_clock).
// The HDMI figures are 371.25 and 74.25 MHz: ours are 0.17% high (60.10 frames a second), within the 0.5% asked for.
// An exact 742.5 MHz is not reachable from 50 MHz with one PLL. 22 2/8 (1112.5 MHz, /3 and /15) would be 0.11% low,
// but odd output dividers for a clock used on both edges were not wanted.
// GOWIN EDA 1.9.11.03's timing analysis leaves MDIV_FRAC_SEL out: it derives 350 and 70 MHz for tc_pll_video and warns
// TA1123 against the constraints. The bitstream does carry the fraction (it differs from one built with 0), and Gowin's
// simulation model uses it. Only the board can tell (T1); without the fraction the picture would have 56.6 frames a second.
// Loop filter: ICP_SEL, LPF_RES and LPF_CAP stay at the primitive's defaults, so GOWIN EDA computes them from the
// dividers (UG306, ICP_SEL 6'bXXXXXX); Sipeed's HDMI example for this board does the same. Others report that the DDR3
// clock needed Gowin's PLL_INIT, which steps ICPSEL and LPFRES until lock; that is not copied here. T1 measures these
// clocks on the board; if a PLL does not lock or is off, this is the place to change.
module tc_pll_cpu (input logic clkin, output wire clk, output wire lock);
  PLL #(
    .FCLKIN("50"), .IDIV_SEL(1), .FBDIV_SEL(1), .MDIV_SEL(16), .MDIV_FRAC_SEL(0), .ODIV0_SEL(32), .ODIV0_FRAC_SEL(0),
    .CLKOUT0_EN("TRUE"), .CLKFB_SEL("INTERNAL")
  ) pll (
    .CLKIN(clkin), .CLKFB(1'b0), .CLKOUT0(clk), .CLKOUT1(), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(),
    .CLKFBOUT(), .LOCK(lock), .RESET(1'b0), .PLLPWD(1'b0), .RESET_I(1'b0), .RESET_O(1'b0),
    .ENCLK0(1'b1), .ENCLK1(1'b1), .ENCLK2(1'b1), .ENCLK3(1'b1), .ENCLK4(1'b1), .ENCLK5(1'b1), .ENCLK6(1'b1),
    .FBDSEL(6'd0), .IDSEL(6'd0), .MDSEL(7'd0), .MDSEL_FRAC(3'd0), .ODSEL0(7'd0), .ODSEL0_FRAC(3'd0),
    .ODSEL1(7'd0), .ODSEL2(7'd0), .ODSEL3(7'd0), .ODSEL4(7'd0), .ODSEL5(7'd0), .ODSEL6(7'd0),
    .DT0(4'd0), .DT1(4'd0), .DT2(4'd0), .DT3(4'd0), .ICPSEL(6'd0), .LPFRES(3'd0), .LPFCAP(2'd0),
    .PSSEL(3'd0), .PSDIR(1'b0), .PSPULSE(1'b0), .SSCPOL(1'b0), .SSCON(1'b0), .SSCMDSEL(7'd0), .SSCMDSEL_FRAC(3'd0)
  );
endmodule

module tc_pll_video (input logic clkin, output wire pix_clk, output wire ser_clk, output wire lock);
  PLL #(
    .FCLKIN("50"), .IDIV_SEL(1), .FBDIV_SEL(1), .MDIV_SEL(14), .MDIV_FRAC_SEL(7),
    .ODIV0_SEL(2), .ODIV0_FRAC_SEL(0), .ODIV1_SEL(10),
    .CLKOUT0_EN("TRUE"), .CLKOUT1_EN("TRUE"), .CLKFB_SEL("INTERNAL")
  ) pll (
    .CLKIN(clkin), .CLKFB(1'b0), .CLKOUT0(ser_clk), .CLKOUT1(pix_clk), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(),
    .CLKOUT6(), .CLKFBOUT(), .LOCK(lock), .RESET(1'b0), .PLLPWD(1'b0), .RESET_I(1'b0), .RESET_O(1'b0),
    .ENCLK0(1'b1), .ENCLK1(1'b1), .ENCLK2(1'b1), .ENCLK3(1'b1), .ENCLK4(1'b1), .ENCLK5(1'b1), .ENCLK6(1'b1),
    .FBDSEL(6'd0), .IDSEL(6'd0), .MDSEL(7'd0), .MDSEL_FRAC(3'd0), .ODSEL0(7'd0), .ODSEL0_FRAC(3'd0),
    .ODSEL1(7'd0), .ODSEL2(7'd0), .ODSEL3(7'd0), .ODSEL4(7'd0), .ODSEL5(7'd0), .ODSEL6(7'd0),
    .DT0(4'd0), .DT1(4'd0), .DT2(4'd0), .DT3(4'd0), .ICPSEL(6'd0), .LPFRES(3'd0), .LPFCAP(2'd0),
    .PSSEL(3'd0), .PSDIR(1'b0), .PSPULSE(1'b0), .SSCPOL(1'b0), .SSCON(1'b0), .SSCMDSEL(7'd0), .SSCMDSEL_FRAC(3'd0)
  );
endmodule
