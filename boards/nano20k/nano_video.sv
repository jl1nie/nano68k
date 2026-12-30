// Fit prototype: the M0 CPU and MMU probe beside SDRAM, scanout and HDMI. A memory
// exerciser stands in for the CPU bus adapter, so the CPU cannot draw yet.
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

  wire passed, failed; wire [3:0] status_n;
  m0_probe probe(.clk(cpu_clk), .reset_n(cpu_rst[3]), .external_data(16'h4e71),
                 .trace(), .passed(passed), .failed(failed));
  nano_status status(.clk(cpu_clk), .reset_n(cpu_rst[3]), .passed(passed),
                     .failed(failed), .status_n(status_n));

  // A mode change disables scanout, waits for it to drain, redraws, then enables.
  logic [1:0] mode_s, depth_s; logic [8:0] quiet; logic mode, depth2, enable, redraw;
  wire drawn, mem_failed, soaked, ready;
  always_ff @(posedge mem_clk) begin
    mode_s <= {mode_s[0], key_mode}; depth_s <= {depth_s[0], !key_depth};
    redraw <= !(&quiet);
    enable <= (&quiet) && !redraw && drawn;
    if (!mem_rst[3] || (enable && (mode != mode_s[1] || depth2 != depth_s[1]))) quiet <= 0;
    else if (!(&quiet)) quiet <= quiet + 1'b1;
    if (quiet == 9'd255) begin mode <= mode_s[1]; depth2 <= depth_s[1]; end
  end

  wire c_req, c_we, c_gnt, c_rvalid; wire [20:0] c_addr; wire [3:0] c_be; wire [31:0] c_wdata, c_rdata;
  mem_test exerciser(.clk(mem_clk), .reset(!mem_rst[3]), .ready, .redraw,
    .words(mode ? (depth2 ? 7'd70 : 7'd35) : (depth2 ? 7'd80 : 7'd40)), .lines(mode ? 10'd832 : 10'd720),
    .drawn, .failed(mem_failed), .soaked, .req(c_req), .we(c_we), .addr(c_addr), .be(c_be),
    .wdata(c_wdata), .gnt(c_gnt), .rvalid(c_rvalid), .rdata(c_rdata));

  wire req, gnt, rvalid, underrun, de, hsync, vsync; wire [20:0] addr; wire [3:0] len;
  wire [31:0] rdata, dq_o, dq_oe; wire [7:0] gray;
  sdram_ctl #(.CLK_KHZ(nano_speed::FAST ? 81000 : 64800)) sdram(.clk(mem_clk), .reset(!mem_rst[3]), .ready,
    .c_req, .c_we, .c_addr, .c_be, .c_wdata, .c_gnt, .c_rvalid, .c_rdata,
    .v_req(req), .v_addr(addr), .v_len(len), .v_gnt(gnt), .v_rvalid(rvalid), .v_rdata(rdata),
    .cke(O_sdram_cke), .cs_n(O_sdram_cs_n), .ras_n(O_sdram_ras_n), .cas_n(O_sdram_cas_n), .we_n(O_sdram_wen_n),
    .dqm(O_sdram_dqm), .ba(O_sdram_ba), .a(O_sdram_addr), .dq_i(IO_sdram_dq), .dq_o, .dq_oe);
  for (genvar i = 0; i < 32; i++) begin : g_dq
    assign IO_sdram_dq[i] = dq_oe[i] ? dq_o[i] : 1'bz;
  end
  scanout video(.pix_clk, .pix_reset(!pix_rst[3]), .mem_clk, .mem_reset(!mem_rst[3]),
                .enable, .mode, .depth2, .base(21'd0), .palette(32'hff_aa_55_00), .underrun,
                .req, .gnt, .addr, .len, .rvalid, .rdata, .de, .hsync, .vsync, .gray);
  hdmi_out hdmi(.pix_clk, .ser_clk, .reset(!pix_rst[3]), .de, .hsync, .vsync, .gray,
                .tmds_clk_p, .tmds_clk_n, .tmds_d_p, .tmds_d_n);
  // LED on: memory failure or underrun, then memory verified. LEDs 2-5 show the CPU.
  assign led_n = {status_n, !soaked, !(mem_failed || underrun)};
endmodule
