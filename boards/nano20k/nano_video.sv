// Fit prototype: the M0 CPU and MMU probe beside the scanout and HDMI output.
// A pattern generator answers the memory port. There is no SDRAM controller,
// so the CPU cannot draw. Both PLLs are in use: 371.25 MHz and 20.25 MHz.
module nano_video(
  input logic clk, key_mode, key_depth,          // 27 MHz; keys are active high
  output logic [5:0] led_n,
  output wire tmds_clk_p, tmds_clk_n, output wire [2:0] tmds_d_p, tmds_d_n
);
  wire ser_clk, pix_clk, cpu_clk, vid_lock, cpu_lock;
  // 27 MHz x 55 / 4, then / 5 = 74.25 MHz.
  rPLL #(.FCLKIN("27"), .DEVICE("GW2AR-18C"), .IDIV_SEL(3), .FBDIV_SEL(54), .ODIV_SEL(2),
         .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
         .PSDA_SEL("0000"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
         .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false")) vid_pll(
    .CLKIN(clk), .CLKOUT(ser_clk), .LOCK(vid_lock), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
    .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0), .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0),
    .CLKOUTP(), .CLKOUTD(), .CLKOUTD3());
  CLKDIV #(.DIV_MODE("5")) pix_div(.HCLKIN(ser_clk), .RESETN(vid_lock), .CALIB(1'b0), .CLKOUT(pix_clk));
  // 27 MHz x 3 / 4 = 20.25 MHz.
  rPLL #(.FCLKIN("27"), .DEVICE("GW2AR-18C"), .IDIV_SEL(3), .FBDIV_SEL(2), .ODIV_SEL(32),
         .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
         .PSDA_SEL("0000"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
         .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false")) cpu_pll(
    .CLKIN(clk), .CLKOUT(cpu_clk), .LOCK(cpu_lock), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
    .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0), .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0),
    .CLKOUTP(), .CLKOUTD(), .CLKOUTD3());

  // Reset: asserted asynchronously by loss of lock, released on each clock.
  logic [3:0] cpu_rst = 0, pix_rst = 0, mem_rst = 0;
  always_ff @(posedge cpu_clk or negedge cpu_lock)
    if (!cpu_lock) cpu_rst <= 0; else cpu_rst <= {cpu_rst[2:0], 1'b1};
  always_ff @(posedge pix_clk or negedge vid_lock)
    if (!vid_lock) pix_rst <= 0; else pix_rst <= {pix_rst[2:0], 1'b1};
  always_ff @(posedge clk or negedge vid_lock)
    if (!vid_lock) mem_rst <= 0; else mem_rst <= {mem_rst[2:0], 1'b1};

  wire passed, failed; wire [3:0] status_n;
  m0_probe probe(.clk(cpu_clk), .reset_n(cpu_rst[3]), .external_data(16'h4e71),
                 .trace(), .passed(passed), .failed(failed));
  nano_status status(.clk(cpu_clk), .reset_n(cpu_rst[3]), .passed(passed),
                     .failed(failed), .status_n(status_n));

  // Disable scanout for 512 clocks around every mode change.
  logic [1:0] mode_s, depth_s; logic [8:0] quiet; logic mode, depth2, enable;
  always_ff @(posedge clk) begin
    mode_s <= {mode_s[0], key_mode}; depth_s <= {depth_s[0], !key_depth};
    enable <= &quiet;
    if (!mem_rst[3] || (enable && (mode != mode_s[1] || depth2 != depth_s[1]))) quiet <= 0;
    else if (!(&quiet)) quiet <= quiet + 1'b1;
    if (quiet == 9'd255) begin mode <= mode_s[1]; depth2 <= depth_s[1]; end
  end

  wire req, underrun, de, hsync, vsync; wire [20:0] addr; wire [3:0] len; wire [7:0] gray;
  logic gnt, rvalid; logic [31:0] rdata; logic [20:0] at; logic [3:0] left;
  assign gnt = req && left == 0;
  always_ff @(posedge clk) begin
    rvalid <= left != 0;
    rdata <= {addr_pattern(at), ~addr_pattern(at)};
    if (gnt) begin at <= addr; left <= len; end
    else if (left != 0) begin at <= at + 1'b1; left <= left - 1'b1; end
    if (!mem_rst[3]) begin left <= 0; rvalid <= 0; end
  end
  function automatic logic [15:0] addr_pattern(input logic [20:0] a);
    addr_pattern = a[15:0] ^ {a[4:0], a[20:10]};
  endfunction
  scanout video(.pix_clk, .pix_reset(!pix_rst[3]), .mem_clk(clk), .mem_reset(!mem_rst[3]),
                .enable, .mode, .depth2, .base(21'd0), .palette(32'hff_aa_55_00), .underrun,
                .req, .gnt, .addr, .len, .rvalid, .rdata, .de, .hsync, .vsync, .gray);
  hdmi_out hdmi(.pix_clk, .ser_clk, .reset(!pix_rst[3]), .de, .hsync, .vsync, .gray,
                .tmds_clk_p, .tmds_clk_n, .tmds_d_p, .tmds_d_n);
  assign led_n = {status_n, !underrun, !enable};
endmodule
