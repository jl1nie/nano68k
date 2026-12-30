// Nano 20K top: clocks, resets, SDRAM pins and HDMI around nano_system, whose boot
// program tests memory and the MMU, draws a picture and keeps testing memory.
// nano_speed::FAST selects 81/20.25 MHz instead of 64.8/16.2 MHz (probe.tcl writes it).
module nano_video(
  input logic clk, key_mode, key_depth,          // 27 MHz; keys are active high
  output logic [5:0] led_n,
  output wire tmds_clk_p, tmds_clk_n, output wire [2:0] tmds_d_p, tmds_d_n,
  // These names bind to the SDRAM inside the GW2AR package.
  output wire O_sdram_clk, O_sdram_cke, O_sdram_cs_n, O_sdram_ras_n, O_sdram_cas_n, O_sdram_wen_n,
  output wire [3:0] O_sdram_dqm, output wire [1:0] O_sdram_ba, output wire [10:0] O_sdram_addr,
  inout wire [31:0] IO_sdram_dq
);
  wire ser_clk, pix_clk, cpu_clk, mem_clk, vid_lock, cpu_lock;
  // 27 MHz x 55 / 4, then / 5 = 74.25 MHz.
  rPLL #(.FCLKIN("27"), .DEVICE("GW2AR-18C"), .IDIV_SEL(3), .FBDIV_SEL(54), .ODIV_SEL(2),
         .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
         .PSDA_SEL("0000"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
         .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false")) vid_pll(
    .CLKIN(clk), .CLKOUT(ser_clk), .LOCK(vid_lock), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
    .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0), .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0),
    .CLKOUTP(), .CLKOUTD(), .CLKOUTD3());
  CLKDIV #(.DIV_MODE("5")) pix_div(.HCLKIN(ser_clk), .RESETN(vid_lock), .CALIB(1'b0), .CLKOUT(pix_clk));
  // 27 MHz x 12 / 5 = 64.8 MHz, or x 3 = 81 MHz. CLKOUTD is a quarter of that.
  // CLKOUTP lags by 247.5 or 225 degrees; see docs/memory/sdram.md.
  rPLL #(.FCLKIN("27"), .DEVICE("GW2AR-18C"), .IDIV_SEL(nano_speed::FAST ? 0 : 4),
         .FBDIV_SEL(nano_speed::FAST ? 2 : 11), .ODIV_SEL(8), .DYN_SDIV_SEL(4),
         .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
         .PSDA_SEL(nano_speed::FAST ? "1010" : "1011"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
         .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false")) cpu_pll(
    .CLKIN(clk), .CLKOUT(mem_clk), .LOCK(cpu_lock), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
    .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0), .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0),
    .CLKOUTP(O_sdram_clk), .CLKOUTD(cpu_clk), .CLKOUTD3());

  // Reset: asserted asynchronously by loss of lock, released on each clock.
  logic [3:0] cpu_rst = 0, pix_rst = 0, mem_rst = 0;
  always_ff @(posedge cpu_clk or negedge cpu_lock)
    if (!cpu_lock) cpu_rst <= 0; else cpu_rst <= {cpu_rst[2:0], 1'b1};
  always_ff @(posedge pix_clk or negedge vid_lock)
    if (!vid_lock) pix_rst <= 0; else pix_rst <= {pix_rst[2:0], 1'b1};
  always_ff @(posedge mem_clk or negedge cpu_lock)
    if (!cpu_lock) mem_rst <= 0; else mem_rst <= {mem_rst[2:0], 1'b1};

  wire underrun, halted, de, hsync, vsync; wire [7:0] gray, progress; wire [31:0] dq_o, dq_oe;
  nano_system #(.CLK_KHZ(nano_speed::FAST ? 81000 : 64800)) system(
    .cpu_clk, .mem_clk, .pix_clk, .cpu_reset(!cpu_rst[3]), .mem_reset(!mem_rst[3]), .pix_reset(!pix_rst[3]),
    .key_mode, .key_depth2(!key_depth), .short_run(1'b0), .progress, .underrun, .halted,
    .cke(O_sdram_cke), .cs_n(O_sdram_cs_n), .ras_n(O_sdram_ras_n), .cas_n(O_sdram_cas_n), .we_n(O_sdram_wen_n),
    .dqm(O_sdram_dqm), .ba(O_sdram_ba), .a(O_sdram_addr), .dq_i(IO_sdram_dq), .dq_o, .dq_oe,
    .de, .hsync, .vsync, .gray);
  for (genvar i = 0; i < 32; i++) begin : g_dq
    assign IO_sdram_dq[i] = dq_oe[i] ? dq_o[i] : 1'bz;
  end
  hdmi_out hdmi(.pix_clk, .ser_clk, .reset(!pix_rst[3]), .de, .hsync, .vsync, .gray,
                .tmds_clk_p, .tmds_clk_n, .tmds_d_p, .tmds_d_n);
  // LED 0 on: failure, underrun or halted CPU. LED 1 on: every test passed. LEDs 2-5: step number.
  assign led_n = ~{progress[3:0], progress[7], progress[6] || underrun || halted};
endmodule
