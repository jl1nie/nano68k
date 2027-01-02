// Pixel and serial clock and the DVI output, for T2 (picture) and T4 (system). Contract: docs/system/console138k.md
//
// Serial and pixel clock for the serialisers, as on the Nano (boards/nano20k/hdmi_clock.sv). The serialisers and the
// divider leave reset while their fast clock is stopped, so that all four start on the same edge of it and keep one
// phase to pix_clk: a reset released while it runs would have to arrive within 1.3 ns, which routing does not give.
module tc_video_clock (
  input logic clk, fast, lock,                // clk: any slow running clock
  output wire ser_clk, pix_clk,
  output logic ser_reset
);
  logic [4:0] step = '0;
  logic stop = 1'b1;
  initial ser_reset = 1'b1;
  always_ff @(posedge clk or negedge lock)
    if (!lock) begin step <= '0; stop <= 1'b1; ser_reset <= 1'b1; end
    else begin
      if (step != 5'd31) step <= step + 5'd1;
      if (step == 5'd15) ser_reset <= 1'b0;   // the clock has been stopped for long
      if (step == 5'd30) stop <= 1'b0;
    end
  DHCE gate(.CLKIN(fast), .CEN(stop), .CLKOUT(ser_clk));        // CEN high stops the clock
  CLKDIV #(.DIV_MODE("5")) pix_div(.HCLKIN(ser_clk), .RESETN(!ser_reset), .CALIB(1'b0), .CLKOUT(pix_clk));
endmodule

// DVI output: rtl/video/tmds_encoder.sv, 10:1 with OSER10, differential outputs. Bit 0 is sent first.
// Lane 0 is blue and carries the syncs; gray data makes red (2) the same as green (1). The clock lane is serialised
// like the data, so all four have one delay.
module tc_hdmi_tx (
  input logic pix_clk, ser_clk, ser_reset,      // from tc_video_clock
  input logic reset,
  input logic de, hsync, vsync, input logic [7:0] gray,
  output wire tmds_clk_p, tmds_clk_n,
  output wire [2:0] tmds_d_p, tmds_d_n
);
  wire [9:0] lane [0:3];
  wire [9:0] blue, green;
  tmds_encoder enc_blue (.clk(pix_clk), .reset, .de, .ctl({vsync, hsync}), .data(gray), .q(blue));
  tmds_encoder enc_green(.clk(pix_clk), .reset, .de, .ctl(2'b00), .data(gray), .q(green));
  assign lane[0] = blue;
  assign lane[1] = green;
  assign lane[2] = green;
  assign lane[3] = 10'b0000011111;

  wire [3:0] serial;
  for (genvar i = 0; i < 4; i++) begin : g_ser
    OSER10 ser(.Q(serial[i]), .D0(lane[i][0]), .D1(lane[i][1]), .D2(lane[i][2]), .D3(lane[i][3]), .D4(lane[i][4]),
      .D5(lane[i][5]), .D6(lane[i][6]), .D7(lane[i][7]), .D8(lane[i][8]), .D9(lane[i][9]),
      .PCLK(pix_clk), .FCLK(ser_clk), .RESET(ser_reset));
  end
  ELVDS_OBUF out_d0(.I(serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
  ELVDS_OBUF out_d1(.I(serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
  ELVDS_OBUF out_d2(.I(serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
  ELVDS_OBUF out_ck(.I(serial[3]), .O(tmds_clk_p), .OB(tmds_clk_n));
endmodule
